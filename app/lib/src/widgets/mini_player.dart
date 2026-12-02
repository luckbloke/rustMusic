import 'package:material_ui/material_ui.dart';

import '../services/player_service.dart';
import '../theme/app_theme.dart';
import 'song_cover.dart';

class MiniPlayer extends StatelessWidget {
  const MiniPlayer({
    super.key,
    required this.player,
    required this.onOpen,
  });

  final PlayerService player;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: player,
      builder: (BuildContext context, Widget? child) {
        final song = player.song;
        if (song == null) return const SizedBox.shrink();
        final duration = player.duration.inMilliseconds > 0
            ? player.duration.inSeconds.toDouble()
            : song.durationSecs;
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onOpen,
              borderRadius: BorderRadius.circular(20),
              child: Ink(
                decoration: glassDecoration(
                  radius: 20,
                  color: const Color(0x1AFFFFFF),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: Stack(
                    children: <Widget>[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(10, 9, 6, 10),
                        child: Row(
                          children: <Widget>[
                            SongCover(
                              seed: song.title,
                              style: song.style,
                              size: 42,
                              playing: player.playing,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Text(
                                    song.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${formatClock(player.position.inMilliseconds / 1000)} / '
                                    '${formatClock(duration)} · ${song.style}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: AppColors.muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              onPressed: player.toggle,
                              visualDensity: VisualDensity.compact,
                              iconSize: 30,
                              icon: Icon(
                                player.playing
                                    ? Icons.pause_circle_filled_rounded
                                    : Icons.play_circle_fill_rounded,
                                color: AppColors.violet,
                              ),
                            ),
                            IconButton(
                              onPressed: player.next,
                              visualDensity: VisualDensity.compact,
                              iconSize: 22,
                              icon: const Icon(Icons.skip_next_rounded),
                              color: AppColors.muted,
                            ),
                          ],
                        ),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: LinearProgressIndicator(
                          value: player.progress,
                          minHeight: 2.4,
                          backgroundColor: Colors.white.withValues(alpha: 0.06),
                          valueColor: const AlwaysStoppedAnimation<Color>(
                            AppColors.violet,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
