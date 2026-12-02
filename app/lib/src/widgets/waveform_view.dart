import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// 可点击 / 拖动定位的波形条。
class WaveformView extends StatelessWidget {
  const WaveformView({
    super.key,
    required this.samples,
    required this.progress,
    this.onSeek,
    this.height = 68,
    this.activeColor = AppColors.violet,
    this.activeColorEnd = AppColors.cyan,
    this.inactiveColor = const Color(0x33FFFFFF),
  });

  final List<double> samples;
  final double progress;
  final ValueChanged<double>? onSeek;
  final double height;
  final Color activeColor;
  final Color activeColorEnd;
  final Color inactiveColor;

  void _seek(Offset local, double width) {
    if (onSeek == null || width <= 0) return;
    onSeek!(local.dx / width);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final width = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (TapDownDetails details) =>
              _seek(details.localPosition, width),
          onHorizontalDragStart: (DragStartDetails details) =>
              _seek(details.localPosition, width),
          onHorizontalDragUpdate: (DragUpdateDetails details) =>
              _seek(details.localPosition, width),
          child: CustomPaint(
            size: Size(width, height),
            painter: _WaveformPainter(
              samples: samples,
              progress: progress.clamp(0.0, 1.0),
              activeColor: activeColor,
              activeColorEnd: activeColorEnd,
              inactiveColor: inactiveColor,
            ),
          ),
        );
      },
    );
  }
}

class _WaveformPainter extends CustomPainter {
  _WaveformPainter({
    required this.samples,
    required this.progress,
    required this.activeColor,
    required this.activeColorEnd,
    required this.inactiveColor,
  });

  final List<double> samples;
  final double progress;
  final Color activeColor;
  final Color activeColorEnd;
  final Color inactiveColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    const barWidth = 3.0;
    const gap = 2.4;
    final count = math.max(1, (size.width / (barWidth + gap)).floor());
    final step = size.width / count;
    final centerY = size.height / 2;
    final maxAmplitude = size.height * 0.46;
    final activeX = size.width * progress;

    final activePaint = Paint()
      ..shader = LinearGradient(
        colors: <Color>[activeColor, activeColorEnd],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    final inactivePaint = Paint()..color = inactiveColor;
    final playheadPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.9)
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;

    for (var i = 0; i < count; i++) {
      final value = _valueAt(i, count);
      final amplitude = math.max(1.5, value * maxAmplitude);
      final x = i * step + (step - barWidth) / 2;
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, centerY - amplitude, barWidth, amplitude * 2),
        const Radius.circular(2),
      );
      final isActive = x + barWidth * 0.5 <= activeX;
      canvas.drawRRect(rect, isActive ? activePaint : inactivePaint);
    }

    if (progress > 0) {
      canvas.drawLine(
        Offset(activeX, 2),
        Offset(activeX, size.height - 2),
        playheadPaint,
      );
      canvas.drawCircle(
        Offset(activeX, centerY),
        2.6,
        Paint()..color = Colors.white,
      );
    }
  }

  double _valueAt(int index, int count) {
    if (samples.isEmpty) {
      return 0.28 + 0.62 * (0.5 + 0.5 * math.sin(index * 0.71));
    }
    final mapped = (index / count * samples.length).floor();
    final value = samples[mapped.clamp(0, samples.length - 1)];
    return value.isFinite ? value.clamp(0.0, 1.0) : 0.2;
  }

  @override
  bool shouldRepaint(covariant _WaveformPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.samples != samples ||
        oldDelegate.activeColor != activeColor ||
        oldDelegate.activeColorEnd != activeColorEnd;
  }
}
