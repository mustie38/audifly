import 'package:flutter/material.dart';

class AudiflyTheme {
  final String key;
  final String label;
  final Color bg;
  final Color surface;
  final Color accent;
  final Color accentLight;
  final Color gradientTop;

  const AudiflyTheme({
    required this.key,
    required this.label,
    required this.bg,
    required this.surface,
    required this.accent,
    required this.accentLight,
    required this.gradientTop,
  });

  static const List<AudiflyTheme> all = [
    AudiflyTheme(
      key: 'audifly',
      label: '💜 Audifly Neon',
      bg: Color(0xFF0A0A14),
      surface: Color(0xFF161622),
      accent: Color(0xFF7C6CF6),
      accentLight: Color(0xFFA78BFA),
      gradientTop: Color(0xFF211A48),
    ),
    AudiflyTheme(
      key: 'space_orange',
      label: '🪐 Uzay Turuncu',
      bg: Color(0xFF0A0910),
      surface: Color(0xFF16141F),
      accent: Color(0xFFFF7A3D),
      accentLight: Color(0xFFFFA070),
      gradientTop: Color(0xFF3A1E14),
    ),
    AudiflyTheme(
      key: 'classic_green',
      label: '🎧 Klasik Yeşil',
      bg: Color(0xFF0A0A0A),
      surface: Color(0xFF181818),
      accent: Color(0xFF1DB954),
      accentLight: Color(0xFF4ADE80),
      gradientTop: Color(0xFF10331D),
    ),
    AudiflyTheme(
      key: 'midnight_blue',
      label: '🌊 Gece Mavisi',
      bg: Color(0xFF0A0E17),
      surface: Color(0xFF161D2B),
      accent: Color(0xFF4FA8FF),
      accentLight: Color(0xFF7CC4FF),
      gradientTop: Color(0xFF132944),
    ),
    AudiflyTheme(
      key: 'crimson',
      label: '🔥 Kızıl',
      bg: Color(0xFF120808),
      surface: Color(0xFF241313),
      accent: Color(0xFFFF4D4D),
      accentLight: Color(0xFFFF8080),
      gradientTop: Color(0xFF3D1414),
    ),
  ];

  static AudiflyTheme byKey(String key) {
    for (final t in all) {
      if (t.key == key) return t;
    }
    return all.first;
  }
}
