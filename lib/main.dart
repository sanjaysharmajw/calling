import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:calling/CallScreen.dart';
import 'package:calling/HomeScreen.dart';
import 'package:calling/NotificationService.dart';
import 'package:calling/SignalingService.dart';


void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize Firebase
 // await Firebase.initializeApp();

  // Initialize Notification Service
 // await NotificationService.initialize();

  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => SignalingService()),
      ],
      child: MaterialApp(
        title: 'WebRTC Calling',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          primarySwatch: Colors.blue,
          scaffoldBackgroundColor: const Color(0xFF0F0F0F),
          brightness: Brightness.dark,
          fontFamily: 'SF Pro',
        ),
        home: const HomeScreen(),
        routes: {
          '/call': (context) => const CallScreen(),
        },
      ),
    );
  }
}