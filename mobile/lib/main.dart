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
    return AnimatedBuilder(
      animation: controller,
      builder: (_, _) {
        final t = controller.theme;
        return MaterialApp(
          title: 'Audifly',
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            useMaterial3: true,
            brightness: Brightness.dark,
            scaffoldBackgroundColor: t.bg,
            colorScheme: ColorScheme.dark(
              primary: t.accent,
              secondary: t.accentLight,
              surface: t.surface,
            ),
            appBarTheme: AppBarTheme(
              backgroundColor: t.bg,
              elevation: 0,
            ),
          ),
          home: HomeScreen(controller: controller),
        );
      },
    );
  }
}
