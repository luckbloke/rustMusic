import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// 根据歌名/曲风生成确定性的渐变封面。
class SongCover extends StatelessWidget {
  const SongCover({
    super.key,
    required this.seed,
    this.size = 56,
    this.radius,
    this.style = '',
    this.playing = false,
  });

  final String seed;
  final double size;
  final double? radius;
  final String style;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final colors = coverGradient('$seed$style');
    final r = radius ?? size * 0.28;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(r),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: colors.first.withValues(alpha: 0.35),
            blurRadius: size * 0.35,
            offset: Offset(0, size * 0.12),
          ),
        ],
      ),
      child: Stack(
        alignment: Alignment.center,
        children: <Widget>[
          Positioned(
            top: -size * 0.18,
            right: -size * 0.12,
            child: Container(
              width: size * 0.62,
              height: size * 0.62,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.18),
              ),
            ),
          ),
          Text(
            styleIcon(style),
            style: TextStyle(fontSize: size * 0.42),
          ),
          if (playing)
            Positioned(
              bottom: size * 0.1,
              right: size * 0.1,
              child: Container(
                padding: EdgeInsets.all(size * 0.04),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.35),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.graphic_eq,
                  size: size * 0.18,
                  color: Colors.white,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
