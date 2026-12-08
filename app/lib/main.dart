import 'package:flutter/material.dart';
import 'screens/home_screen.dart';
import 'theme.dart';

void main() {
  runApp(const KinoraApp());
}

class KinoraApp extends StatelessWidget {
  const KinoraApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Kinora',
      debugShowCheckedModeBanner: false,
      theme: kinoraTheme(Brightness.light),
      darkTheme: kinoraTheme(Brightness.dark),
      home: const HomeScreen(),
    );
  }
}
