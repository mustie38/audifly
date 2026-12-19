import 'package:flutter/material.dart';
import 'package:just_audio_background/just_audio_background.dart';

import 'screens/home_screen.dart';
import 'services/audio_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await JustAudioBackground.init(
    androidNotificationChannelId: 'com.mustiefly.audifly.audio',
    androidNotificationChannelName: 'Audifly Müzik Oynatma',
    androidNotificationOngoing: true,
  );

  final controller = AudioController();
  await controller.init();

  runApp(AudiflyMobileApp(controller: controller));
}

class AudiflyMobileApp extends StatelessWidget {
  final AudioController controller;

  const AudiflyMobileApp({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Audifly',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF0A0A14),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF7C6CF6),
          secondary: Color(0xFF8B5CF6),
          surface: Color(0xFF161622),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF0A0A14),
          elevation: 0,
        ),
      ),
      home: HomeScreen(controller: controller),
    );
  }
}
