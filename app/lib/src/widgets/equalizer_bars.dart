import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// 生成中 / 播放中的律动条。
class EqualizerBars extends StatefulWidget {
  const EqualizerBars({
    super.key,
    this.barCount = 5,
    this.height = 26,
    this.color = AppColors.cyan,
    this.animate = true,
  });

  final int barCount;
  final double height;
  final Color color;
  final bool animate;

  @override
  State<EqualizerBars> createState() => _EqualizerBarsState();
}

class _EqualizerBarsState extends State<EqualizerBars>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void initState() {
    super.initState();
    if (widget.animate) _controller.repeat();
  }

  @override
  void didUpdateWidget(covariant EqualizerBars oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animate && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.animate && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (BuildContext context, Widget? child) {
        return CustomPaint(
          size: Size(widget.barCount * 7.0, widget.height),
          painter: _EqualizerPainter(
            phase: _controller.value,
            barCount: widget.barCount,
            color: widget.color,
          ),
        );
      },
    );
  }
}

class _EqualizerPainter extends CustomPainter {
  _EqualizerPainter({
    required this.phase,
    required this.barCount,
    required this.color,
  });

  final double phase;
  final int barCount;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    const barWidth = 3.6;
    final step = size.width / barCount;
    final paint = Paint()
      ..color = color
      ..strokeCap = StrokeCap.round
      ..strokeWidth = barWidth;
    for (var i = 0; i < barCount; i++) {
      final wave = 0.5 + 0.5 * math.sin(phase * math.pi * 2 + i * 0.95);
      final height = 4 + (size.height - 4) * (0.22 + 0.78 * wave);
      final x = step * i + step / 2;
      canvas.drawLine(
        Offset(x, (size.height - height) / 2),
        Offset(x, (size.height + height) / 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _EqualizerPainter oldDelegate) {
    return oldDelegate.phase != phase ||
        oldDelegate.color != color ||
        oldDelegate.barCount != barCount;
  }
}
