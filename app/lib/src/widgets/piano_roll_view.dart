import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../models/song.dart';
import '../theme/app_theme.dart';

/// 迷你钢琴卷帘：展示主旋律音高走向与和弦时间轴。
class PianoRollView extends StatelessWidget {
  const PianoRollView({
    super.key,
    required this.notes,
    required this.chords,
    required this.duration,
    required this.progress,
    this.onSeek,
    this.height = 190,
  });

  final List<NoteEvent> notes;
  final List<ChordEvent> chords;
  final double duration;
  final double progress;
  final ValueChanged<double>? onSeek;
  final double height;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final width = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (TapDownDetails details) {
            if (onSeek == null || width <= 0) return;
            onSeek!(details.localPosition.dx / width);
          },
          onHorizontalDragUpdate: (DragUpdateDetails details) {
            if (onSeek == null || width <= 0) return;
            onSeek!(details.localPosition.dx / width);
          },
          child: CustomPaint(
            size: Size(width, height),
            painter: _PianoRollPainter(
              notes: notes,
              chords: chords,
              duration: duration,
              progress: progress.clamp(0.0, 1.0),
            ),
          ),
        );
      },
    );
  }
}

class _PianoRollPainter extends CustomPainter {
  _PianoRollPainter({
    required this.notes,
    required this.chords,
    required this.duration,
    required this.progress,
  });

  final List<NoteEvent> notes;
  final List<ChordEvent> chords;
  final double duration;
  final double progress;

  static const double _chordBand = 20;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= _chordBand + 8) return;
    final total = duration <= 0 ? 1.0 : duration;
    final bodyTop = _chordBand + 6;
    final bodyHeight = size.height - bodyTop - 4;

    final background = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, 0, size.width, size.height),
      const Radius.circular(16),
    );
    canvas.drawRRect(background, Paint()..color = const Color(0x0DFFFFFF));
    canvas.drawRRect(
      background,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = const Color(0x1AFFFFFF),
    );

    // 半音网格
    final gridPaint = Paint()
      ..color = const Color(0x0FFFFFFF)
      ..strokeWidth = 1;
    for (var y = bodyTop; y < size.height; y += 14) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    // 和弦时间轴
    for (final chord in chords) {
      final x = (chord.start / total).clamp(0.0, 1.0) * size.width;
      final right = (chord.end / total).clamp(0.0, 1.0) * size.width;
      final width = math.max(2.0, right - x - 1.5);
      final color = _sectionColor(chord.section).withValues(alpha: 0.42);
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x + 1, 4, width, _chordBand - 6),
        const Radius.circular(4),
      );
      canvas.drawRRect(rect, Paint()..color = color);
      if (width > 26) {
        final text = TextPainter(
          text: TextSpan(
            text: chord.name,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.82),
              fontSize: 9,
              fontWeight: FontWeight.w600,
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          ellipsis: '…',
        )..layout(maxWidth: width - 6);
        text.paint(canvas, Offset(x + 3, 6));
      }
    }

    if (notes.isEmpty) {
      _drawEmpty(canvas, size, bodyTop);
      return;
    }

    var minMidi = 127;
    var maxMidi = 0;
    for (final note in notes) {
      minMidi = math.min(minMidi, note.midi);
      maxMidi = math.max(maxMidi, note.midi);
    }
    minMidi -= 2;
    maxMidi += 2;
    final span = math.max(6, maxMidi - minMidi);
    final rowHeight = bodyHeight / span;

    final currentSeconds = progress * total;
    for (final note in notes) {
      final x = (note.start / total).clamp(0.0, 1.0) * size.width;
      final right = (note.end / total).clamp(0.0, 1.0) * size.width;
      final width = math.max(2.4, right - x - 0.8);
      final y = bodyTop + (maxMidi - note.midi) * rowHeight;
      final height = math.max(2.6, rowHeight - 1.4);
      final color = _sectionColor(note.section);
      final active = currentSeconds >= note.start && currentSeconds <= note.end;
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, y, width, height),
        Radius.circular(math.min(3, height / 2)),
      );
      if (active) {
        canvas.drawRRect(
          rect.inflate(1.6),
          Paint()
            ..color = Colors.white.withValues(alpha: 0.35)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
        );
      }
      canvas.drawRRect(
        rect,
        Paint()..color = active ? Colors.white : color.withValues(alpha: 0.9),
      );
    }

    if (progress > 0) {
      final x = progress * size.width;
      canvas.drawLine(
        Offset(x, _chordBand + 2),
        Offset(x, size.height - 2),
        Paint()
          ..color = Colors.white.withValues(alpha: 0.7)
          ..strokeWidth = 1.2,
      );
    }
  }

  void _drawEmpty(Canvas canvas, Size size, double bodyTop) {
    final text = TextPainter(
      text: TextSpan(
        text: '暂无旋律数据',
        style: TextStyle(
          color: AppColors.faint.withValues(alpha: 0.9),
          fontSize: 12,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    text.paint(
      canvas,
      Offset(
        (size.width - text.width) / 2,
        bodyTop + (size.height - bodyTop - text.height) / 2,
      ),
    );
  }

  Color _sectionColor(String section) {
    if (section.contains('副歌')) return AppColors.pink;
    if (section.contains('预副歌')) return AppColors.amber;
    if (section.contains('桥')) return AppColors.cyan;
    if (section.contains('前奏') || section.contains('尾声')) {
      return AppColors.mint;
    }
    return AppColors.violet;
  }

  @override
  bool shouldRepaint(covariant _PianoRollPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.notes != notes ||
        oldDelegate.chords != chords ||
        oldDelegate.duration != duration;
  }
}
