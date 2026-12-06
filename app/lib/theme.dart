import 'package:flutter/material.dart';

const kBg = Color(0xFF121212);
const kSurface = Color(0xFF1E1E1E);
const kAccent = Color(0xFFFFB300); // жёлтый, как фонарь на районе
const kMyBubble = Color(0xFF2E7D32);
const kBotBubble = Color(0xFF262626);

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: kAccent,
    brightness: Brightness.dark,
    primary: kAccent,
    surface: kSurface,
  );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: kBg,
    appBarTheme: const AppBarTheme(backgroundColor: kSurface, elevation: 0),
    useMaterial3: true,
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: kSurface,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
    ),
  );
}
