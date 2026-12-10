import 'package:flutter/material.dart';

ThemeData buildQuestTheme(Brightness brightness) => ThemeData(
  useMaterial3: true,
  colorScheme: ColorScheme.fromSeed(
    seedColor: const Color(0xff653196),
    brightness: brightness,
  ),
);
