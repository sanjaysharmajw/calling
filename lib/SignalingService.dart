import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:socket_io_client/socket_io_client.dart' as IO;
import 'package:firebase_messaging/firebase_messaging.dart';

class SignalingService extends ChangeNotifier {
  IO.Socket? socket;
  RTCPeerConnection? peerConnection;
  MediaStream? localStream;
  MediaStream? remoteStream;

  String? currentUserId;
  String? remoteUserId;
  bool isCallActive = false;
  bool isAudioEnabled = true;
  bool isVideoEnabled = true;
  bool isFrontCamera = true;
  String callType = 'audio'; // 'audio' or 'video'
  Map<String, dynamic>? pendingOffer;

  final Map<String, dynamic> configuration = {
    'iceServers': [
      {
        'urls': [
          'stun:stun.l.google.com:19302',
          'stun:stun1.l.google.com:19302',
          'stun:stun2.l.google.com:19302',
        ]
      },
    ],
    'sdpSemantics': 'unified-plan',
  };

  final Map<String, dynamic> mediaConstraints = {
    'audio': true,
    'video': {
      'mandatory': {
        'minWidth': '640',
        'minHeight': '480',
        'minFrameRate': '30',
      },
      'facingMode': 'user',
      'optional': [],
    }
  };

  final Map<String, dynamic> offerSdpConstraints = {
    'mandatory': {
      'OfferToReceiveAudio': true,
      'OfferToReceiveVideo': true,
    },
    'optional': [],
  };

  // Connect to signaling server
  Future<void> connect(String userId, String serverUrl) async {
    currentUserId = userId;

    socket = IO.io(serverUrl,
        IO.OptionBuilder()
            .setTransports(['websocket'])
            .disableAutoConnect()
            .build()
    );

    socket!.connect();

    socket!.on('connect', (_) {
      print('✅ Connected to signaling server');
      _registerUser();
    });

    socket!.on('incoming-call', (data) async {
      print('📞 Incoming call from ${data['from']}');
      await _handleIncomingCall(data);
    });

    socket!.on('call-answered', (data) async {
      print('✅ Call answered');
      await _handleCallAnswered(data);
    });

    socket!.on('ice-candidate', (data) async {
      print('🧊 ICE candidate received');
      await _handleIceCandidate(data);
    });

    socket!.on('call-ended', (data) {
      print('📴 Call ended');
      endCall();
    });

    socket!.on('call-rejected', (data) {
      print('❌ Call rejected');
      endCall();
    });

    socket!.on('media-toggled', (data) {
      print('🔄 Media toggled: ${data['type']} - ${data['enabled']}');
      notifyListeners();
    });

    socket!.on('disconnect', (_) {
      print('❌ Disconnected from signaling server');
    });

    socket!.on('connect_error', (error) {
      print('❌ Connection error: $error');
    });
  }

  void _registerUser() async {
    try {
      String? fcmToken = await FirebaseMessaging.instance.getToken();
      socket!.emit('register', {
        'userId': currentUserId,
        'fcmToken': fcmToken ?? '',
      });
      print('✅ User registered: $currentUserId');
    } catch (e) {
      print('❌ Error registering user: $e');
      socket!.emit('register', {
        'userId': currentUserId,
        'fcmToken': '',
      });
    }
  }

  // Initialize local media stream
  Future<void> initializeLocalStream({bool video = false}) async {
    try {
      print('🎥 Initializing local stream - Video: $video');

      final Map<String, dynamic> constraints = {
        'audio': {
          'echoCancellation': true,
          'noiseSuppression': true,
          'autoGainControl': true,
        },
        'video': video ? {
          'mandatory': {
            'minWidth': '640',
            'minHeight': '480',
            'minFrameRate': '30',
          },
          'facingMode': 'user',
          'optional': [],
        } : false,
      };

      localStream = await navigator.mediaDevices.getUserMedia(constraints);

      isVideoEnabled = video;
      isAudioEnabled = true;

      print('✅ Local stream initialized');
      print('Audio tracks: ${localStream!.getAudioTracks().length}');
      print('Video tracks: ${localStream!.getVideoTracks().length}');

      notifyListeners();
    } catch (e) {
      print('❌ Error getting user media: $e');
      rethrow;
    }
  }

  // Create peer connection
  Future<void> _createPeerConnection() async {
    try {
      print('🔗 Creating peer connection');

      peerConnection = await createPeerConnection(configuration);

      // Add local stream tracks
      if (localStream != null) {
        localStream!.getTracks().forEach((track) {
          print('➕ Adding track: ${track.kind}');
          peerConnection!.addTrack(track, localStream!);
        });
      }

      // Handle ICE candidates
      peerConnection!.onIceCandidate = (RTCIceCandidate candidate) {
        print('🧊 New ICE candidate');
        if (candidate.candidate != null) {
          socket!.emit('ice-candidate', {
            'to': remoteUserId,
            'candidate': {
              'candidate': candidate.candidate,
              'sdpMid': candidate.sdpMid,
              'sdpMLineIndex': candidate.sdpMLineIndex,
            }
          });
        }
      };

      // Handle incoming tracks
      peerConnection!.onTrack = (RTCTrackEvent event) {
        print('📥 Track received: ${event.track.kind}');
        if (event.streams.isNotEmpty) {
          remoteStream = event.streams[0];
          print('✅ Remote stream set');
          notifyListeners();
        }
      };

      // Handle connection state changes
      peerConnection!.onConnectionState = (RTCPeerConnectionState state) {
        print('🔌 Connection state: $state');
        if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          print('✅ Peer connection established!');
        } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected ||
            state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
          print('❌ Connection failed or disconnected');
          endCall();
        }
      };

      // Handle ICE connection state
      peerConnection!.onIceConnectionState = (RTCIceConnectionState state) {
        print('🧊 ICE connection state: $state');
      };

      // Handle ICE gathering state
      peerConnection!.onIceGatheringState = (RTCIceGatheringState state) {
        print('🧊 ICE gathering state: $state');
      };

      print('✅ Peer connection created');
    } catch (e) {
      print('❌ Error creating peer connection: $e');
      rethrow;
    }
  }

  // Make a call
  Future<void> makeCall(String toUserId, String type) async {
    try {
      print('📞 Making $type call to $toUserId');

      remoteUserId = toUserId;
      callType = type;
      isCallActive = true;

      await initializeLocalStream(video: type == 'video');
      await _createPeerConnection();

      print('📝 Creating offer');
      RTCSessionDescription offer = await peerConnection!.createOffer(offerSdpConstraints);
      await peerConnection!.setLocalDescription(offer);

      print('📤 Sending offer');
      socket!.emit('call-user', {
        'to': toUserId,
        'from': currentUserId,
        'offer': {
          'sdp': offer.sdp,
          'type': offer.type,
        },
        'callType': type,
        'callerName': currentUserId,
      });

      notifyListeners();
      print('✅ Call initiated');
    } catch (e) {
      print('❌ Error making call: $e');
      _cleanup();
      rethrow;
    }
  }

  // Handle incoming call
  Future<void> _handleIncomingCall(Map<String, dynamic> data) async {
    remoteUserId = data['from'];
    callType = data['callType'];
    pendingOffer = data['offer'];

    print('📞 Incoming $callType call from $remoteUserId');
    notifyListeners();
  }

  // Answer call
  Future<void> answerCall() async {
    try {
      if (pendingOffer == null) {
        print('❌ No pending offer');
        return;
      }

      print('✅ Answering call');
      isCallActive = true;

      await initializeLocalStream(video: callType == 'video');
      await _createPeerConnection();

      print('📝 Setting remote description');
      await peerConnection!.setRemoteDescription(
        RTCSessionDescription(pendingOffer!['sdp'], pendingOffer!['type']),
      );

      print('📝 Creating answer');
      RTCSessionDescription answer = await peerConnection!.createAnswer();
      await peerConnection!.setLocalDescription(answer);

      print('📤 Sending answer');
      socket!.emit('answer-call', {
        'to': remoteUserId,
        'from': currentUserId,
        'answer': {
          'sdp': answer.sdp,
          'type': answer.type,
        },
      });

      pendingOffer = null;
      notifyListeners();
      print('✅ Call answered');
    } catch (e) {
      print('❌ Error answering call: $e');
      _cleanup();
      rethrow;
    }
  }

  // Handle call answered
  Future<void> _handleCallAnswered(Map<String, dynamic> data) async {
    try {
      print('📝 Setting remote description from answer');
      await peerConnection!.setRemoteDescription(
        RTCSessionDescription(data['answer']['sdp'], data['answer']['type']),
      );
      print('✅ Remote description set');
    } catch (e) {
      print('❌ Error handling call answered: $e');
    }
  }

  // Handle ICE candidate
  Future<void> _handleIceCandidate(Map<String, dynamic> data) async {
    try {
      if (peerConnection != null) {
        RTCIceCandidate candidate = RTCIceCandidate(
          data['candidate']['candidate'],
          data['candidate']['sdpMid'],
          data['candidate']['sdpMLineIndex'],
        );
        await peerConnection!.addCandidate(candidate);
        print('✅ ICE candidate added');
      }
    } catch (e) {
      print('❌ Error adding ICE candidate: $e');
    }
  }

  // Toggle audio
  void toggleAudio() {
    if (localStream != null) {
      final audioTracks = localStream!.getAudioTracks();
      if (audioTracks.isNotEmpty) {
        isAudioEnabled = !isAudioEnabled;
        audioTracks[0].enabled = isAudioEnabled;

        socket!.emit('toggle-media', {
          'to': remoteUserId,
          'type': 'audio',
          'enabled': isAudioEnabled,
        });

        print('🎤 Audio ${isAudioEnabled ? "enabled" : "disabled"}');
        notifyListeners();
      }
    }
  }

  // Toggle video
  void toggleVideo() {
    if (localStream != null && callType == 'video') {
      final videoTracks = localStream!.getVideoTracks();
      if (videoTracks.isNotEmpty) {
        isVideoEnabled = !isVideoEnabled;
        videoTracks[0].enabled = isVideoEnabled;

        socket!.emit('toggle-media', {
          'to': remoteUserId,
          'type': 'video',
          'enabled': isVideoEnabled,
        });

        print('📹 Video ${isVideoEnabled ? "enabled" : "disabled"}');
        notifyListeners();
      }
    }
  }

  // Switch camera
  Future<void> switchCamera() async {
    if (localStream != null && callType == 'video') {
      final videoTracks = localStream!.getVideoTracks();
      if (videoTracks.isNotEmpty) {
        await Helper.switchCamera(videoTracks[0]);
        isFrontCamera = !isFrontCamera;
        print('📷 Camera switched to ${isFrontCamera ? "front" : "back"}');
        notifyListeners();
      }
    }
  }

  // Reject call
  void rejectCall() {
    if (remoteUserId != null) {
      socket!.emit('reject-call', {
        'to': remoteUserId,
        'from': currentUserId,
      });
      print('❌ Call rejected');
    }
    pendingOffer = null;
    _cleanup();
  }

  // End call
  void endCall() {
    if (remoteUserId != null) {
      socket!.emit('end-call', {
        'to': remoteUserId,
      });
      print('📴 Call ended');
    }
    _cleanup();
  }

  // Cleanup
  void _cleanup() {
    print('🧹 Cleaning up');

    peerConnection?.close();
    peerConnection = null;

    localStream?.getTracks().forEach((track) {
      track.stop();
    });
    localStream?.dispose();
    localStream = null;

    remoteStream?.dispose();
    remoteStream = null;

    remoteUserId = null;
    isCallActive = false;
    isAudioEnabled = true;
    isVideoEnabled = true;
    isFrontCamera = true;
    pendingOffer = null;

    notifyListeners();
    print('✅ Cleanup complete');
  }

  // Disconnect
  void disconnect() {
    endCall();
    socket?.disconnect();
    socket?.dispose();
  }

  @override
  void dispose() {
    disconnect();
    super.dispose();
  }
}