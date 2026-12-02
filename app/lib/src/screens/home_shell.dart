import 'package:material_ui/material_ui.dart';

import '../models/song.dart';
import '../services/library_service.dart';
import '../services/native_engine.dart';
import '../services/player_service.dart';
import '../services/settings_service.dart';
import '../state/studio_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/mini_player.dart';
import 'create_screen.dart';
import 'library_screen.dart';
import 'player_screen.dart';
import 'settings_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.studio,
    required this.library,
    required this.player,
    required this.settings,
    required this.engine,
  });

  final StudioController studio;
  final LibraryService library;
  final PlayerService player;
  final SettingsService settings;
  final NativeEngine engine;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  void _openSong(Song song) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (BuildContext context) => PlayerScreen(
          song: song,
          player: widget.player,
          library: widget.library,
          studio: widget.studio,
        ),
      ),
    );
  }

  void _openCurrent() {
    final song = widget.player.song;
    if (song != null) _openSong(song);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: IndexedStack(
        index: _index,
        children: <Widget>[
          CreateScreen(
            studio: widget.studio,
            onOpenSong: _openSong,
          ),
          LibraryScreen(
            library: widget.library,
            player: widget.player,
            studio: widget.studio,
            onOpenSong: _openSong,
            onGoCreate: () => setState(() => _index = 0),
          ),
          SettingsScreen(
            settings: widget.settings,
            engine: widget.engine,
            library: widget.library,
          ),
        ],
      ),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          MiniPlayer(player: widget.player, onOpen: _openCurrent),
          Container(
            decoration: const BoxDecoration(
              color: Color(0xF20A0C18),
              border: Border(
                top: BorderSide(color: Color(0x14FFFFFF), width: 1),
              ),
            ),
            child: SafeArea(
              top: false,
              child: NavigationBar(
                backgroundColor: Colors.transparent,
                elevation: 0,
                height: 62,
                selectedIndex: _index,
                indicatorColor: AppColors.violet.withValues(alpha: 0.22),
                onDestinationSelected: (int value) =>
                    setState(() => _index = value),
                destinations: const <NavigationDestination>[
                  NavigationDestination(
                    icon: Icon(Icons.auto_awesome_outlined),
                    selectedIcon: Icon(Icons.auto_awesome, color: AppColors.violet),
                    label: '创作',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.library_music_outlined),
                    selectedIcon: Icon(Icons.library_music, color: AppColors.violet),
                    label: '曲库',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.tune_outlined),
                    selectedIcon: Icon(Icons.tune, color: AppColors.violet),
                    label: '设置',
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
