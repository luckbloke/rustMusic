import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// 全屏深色渐变背景，带两团柔光，所有页面共用。
class AppBackground extends StatelessWidget {
  const AppBackground({
    super.key,
    required this.child,
    this.accent,
    this.bottomGlow = true,
  });

  final Widget child;
  final Color? accent;
  final bool bottomGlow;

  @override
  Widget build(BuildContext context) {
    final accentColor = accent ?? AppColors.violet;
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Color(0xFF0B0D1C), AppColors.bg],
          stops: <double>[0, 0.55],
        ),
      ),
      child: Stack(
        children: <Widget>[
          Positioned(
            top: -160,
            right: -120,
            child: IgnorePointer(
              child: _Glow(color: accentColor, size: 360, opacity: 0.34),
            ),
          ),
          if (bottomGlow)
            Positioned(
              bottom: -180,
              left: -140,
              child: IgnorePointer(
                child: _Glow(
                  color: AppColors.cyan,
                  size: 380,
                  opacity: 0.18,
                ),
              ),
            ),
          Positioned(
            top: 220,
            left: -160,
            child: IgnorePointer(
              child: _Glow(
                color: AppColors.pink,
                size: 300,
                opacity: 0.10,
              ),
            ),
          ),
          child,
        ],
      ),
    );
  }
}

class _Glow extends StatelessWidget {
  const _Glow({
    required this.color,
    required this.size,
    required this.opacity,
  });

  final Color color;
  final double size;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: <Color>[
            color.withValues(alpha: opacity),
            color.withValues(alpha: 0),
          ],
        ),
      ),
    );
  }
}
