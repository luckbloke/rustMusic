import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'src/screens/home_shell.dart';
import 'src/services/audio_handler.dart';
import 'src/services/library_service.dart';
import 'src/services/llm_service.dart';
import 'src/services/native_engine.dart';
import 'src/services/player_service.dart';
import 'src/services/settings_service.dart';
import 'src/services/system_tts_service.dart';
import 'src/services/tts_service.dart';
import 'src/state/studio_controller.dart';
import 'src/theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: AppColors.bg,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );

  final settings = SettingsService();
  final library = LibraryService();
  final player = PlayerService();
  try {
    await Future.wait(<Future<void>>[
      settings.init(),
      library.init(),
    ]);
  } catch (_) {
    // 即使偏好设置或目录初始化失败，也保证应用可以打开。
  }

  // 后台播放：通知栏 / 锁屏 / 耳机按键。
  try {
    final handler = await AudioService.init<ShenglanAudioHandler>(
      builder: () => ShenglanAudioHandler(player),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.shenglan.shenglan_music.audio',
        androidNotificationChannelName: '声澜音乐播放',
        androidNotificationOngoing: true,
        androidStopForegroundOnPause: true,
      ),
    );
    player.attachHandler(handler);
    final session = await AudioSession.instance;
    await session.configure(AudioSessionConfiguration.music());
  } catch (_) {
    // 桌面调试环境没有 audio_service 插件，忽略即可。
  }

  final engine = NativeEngine();
  final studio = StudioController(
    engine: engine,
    library: library,
    settings: settings,
    llm: LlmService(),
    tts: TtsService(),
    systemTts: SystemTtsService(),
    player: player,
  );

  runApp(
    ShenglanApp(
      settings: settings,
      library: library,
      player: player,
      studio: studio,
      engine: engine,
    ),
  );
}

class ShenglanApp extends StatelessWidget {
  const ShenglanApp({
    super.key,
    required this.settings,
    required this.library,
    required this.player,
    required this.studio,
    required this.engine,
  });

  final SettingsService settings;
  final LibraryService library;
  final PlayerService player;
  final StudioController studio;
  final NativeEngine engine;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '声澜音乐',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      locale: const Locale('zh', 'CN'),
      supportedLocales: const <Locale>[
        Locale('zh', 'CN'),
        Locale('en', 'US'),
      ],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: HomeShell(
        studio: studio,
        library: library,
        player: player,
        settings: settings,
        engine: engine,
      ),
    );
  }
}
