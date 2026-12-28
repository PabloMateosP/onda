import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'features/player/onda_audio_handler.dart';
import 'features/player/player_providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final audioHandler = await AudioService.init(
    builder: OndaAudioHandler.new,
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.pablo.onda.channel.audio',
      androidNotificationChannelName: 'Reproducción de Onda',
      androidNotificationChannelDescription: 'Controles de reproducción de Onda',
      androidNotificationIcon: 'drawable/ic_stat_onda',
      androidNotificationOngoing: true,
      androidStopForegroundOnPause: true,
      androidNotificationClickStartsActivity: true,
      androidResumeOnClick: true,
      notificationColor: Color(0xFF1DB954),
    ),
  );

  runApp(
    ProviderScope(
      overrides: [
        audioHandlerProvider.overrideWithValue(audioHandler),
      ],
      child: const OndaApp(),
    ),
  );
}
