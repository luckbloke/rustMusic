import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'pdf_doc.dart';
import 'vpath.dart';

/// 把 Canvas 绘制调用录制成 PDF 内容流。
///
/// 页面坐标系在建页时已经翻转过（`1 0 0 -1 0 H cm`），所以这里所有坐标都
/// 直接沿用 Flutter 的「y 向下」逻辑坐标，谱面代码无需改动。文本用
/// `1 0 0 -1 x y Tm` 抵消翻转，字形因此是正的。
class VectorCanvas implements ui.Canvas, VectorPathSink, VectorTextSink {
  VectorCanvas({
    required this.doc,
    required this.font,
    required this.pageHeight,
  });

  final PdfDoc doc;
  final PdfEmbeddedFont font;
  final double pageHeight;

  final StringBuffer _out = StringBuffer();

  /// alpha → (资源名, ExtGState 对象号)
  final Map<int, (String, int)> _alphaStates = {};

  int _depth = 0;

  double _pageW = 595;

  String get content => _out.toString();

  /// 页面 /Resources 字典（字体 + 透明度状态）。
  String get resources {
    final gs = _alphaStates.values.map((v) => '/${v.$1} ${v.$2} 0 R').join(' ');
    return '<< /Font << /${font.resourceName} ${font.objectRef} 0 R >>'
        '${gs.isEmpty ? '' : ' /ExtGState << $gs >>'} >>';
  }

  /// 写页面开头：翻转坐标系 + 白底。
  void beginPage({required double width, required double height}) {
    _pageW = width;
    _out.write('q 1 0 0 -1 0 ${_n(height)} cm\n');
    _out.write('1 1 1 rg 0 0 ${_n(width)} ${_n(height)} re f\n');
  }

  /// 收回所有未配对的 `q`，并结束页面翻转。
  void endPage() {
    while (_depth > 0) {
      _out.write('Q\n');
      _depth--;
    }
    _out.write('Q\n');
  }

  // -- 结构 ---------------------------------------------------------------

  @override
  void save() {
    _out.write('q\n');
    _depth++;
  }

  @override
  void saveLayer(ui.Rect? bounds, ui.Paint paint) => save();

  @override
  void restore() {
    if (_depth == 0) return;
    _out.write('Q\n');
    _depth--;
  }

  @override
  void translate(double dx, double dy) => _out.write('1 0 0 1 ${_n(dx)} ${_n(dy)} cm\n');

  @override
  void scale(double sx, [double? sy]) => _out.write('${_n(sx)} 0 0 ${_n(sy ?? sx)} 0 0 cm\n');

  @override
  void rotate(double radians) {
    final c = math.cos(radians);
    final s = math.sin(radians);
    _out.write('${_n(c)} ${_n(s)} ${_n(-s)} ${_n(c)} 0 0 cm\n');
  }

  @override
  void skew(double sx, double sy) => _out.write('1 ${_n(sy)} ${_n(sx)} 1 0 0 cm\n');

  @override
  void transform(Float64List matrix4) {
    // 只取 2D 仿射部分（Column-major 4x4）。
    final a = matrix4[0], b = matrix4[1], c = matrix4[4];
    final d = matrix4[5], e = matrix4[12], f = matrix4[13];
    _out.write('${_n(a)} ${_n(b)} ${_n(c)} ${_n(d)} ${_n(e)} ${_n(f)} cm\n');
  }

  // -- 裁剪 ---------------------------------------------------------------

  @override
  void clipRect(ui.Rect rect, {ui.ClipOp clipOp = ui.ClipOp.intersect, bool doAntiAlias = true}) {
    _out.write('${_n(rect.left)} ${_n(rect.top)} ${_n(rect.width)} ${_n(rect.height)} re W n\n');
  }

  @override
  void clipRRect(ui.RRect rrect, {bool doAntiAlias = true}) {
    _appendRRect(rrect);
    _out.write('W n\n');
  }

  @override
  void clipPath(ui.Path path, {bool doAntiAlias = true}) {
    // 谱面没有用 ui.Path 裁剪；一旦调用说明有新的绘制路径，需要改用 VPath。
    throw UnsupportedError('VectorCanvas.clipPath 未实现（请改用 VPath）');
  }

  // -- 基本图元 -----------------------------------------------------------

  @override
  void drawColor(ui.Color color, ui.BlendMode blendMode) {
    final rgb = _rgb(color);
    _out.write('q $rgb rg 0 0 ${_n(_pageW)} ${_n(pageHeight)} re f Q\n');
  }

  @override
  void drawPaint(ui.Paint paint) {
    final rgb = _rgb(paint.color);
    _out.write('q $rgb rg 0 0 ${_n(_pageW)} ${_n(pageHeight)} re f Q\n');
  }

  @override
  void drawLine(ui.Offset p1, ui.Offset p2, ui.Paint paint) {
    _applyPaint(paint, fill: false);
    _out.write('${_n(p1.dx)} ${_n(p1.dy)} m ${_n(p2.dx)} ${_n(p2.dy)} l S\n');
    _endPaint();
  }

  @override
  void drawRect(ui.Rect rect, ui.Paint paint) {
    final fill = paint.style == ui.PaintingStyle.fill;
    _applyPaint(paint, fill: fill);
    _out.write('${_n(rect.left)} ${_n(rect.top)} ${_n(rect.width)} ${_n(rect.height)} re ');
    _out.write(fill ? 'f\n' : 'S\n');
    _endPaint();
  }

  @override
  void drawRRect(ui.RRect rrect, ui.Paint paint) {
    final fill = paint.style == ui.PaintingStyle.fill;
    _applyPaint(paint, fill: fill);
    _appendRRect(rrect);
    _out.write(fill ? 'f\n' : 'S\n');
    _endPaint();
  }

  @override
  void drawDRRect(ui.RRect outer, ui.RRect inner, ui.Paint paint) {
    // 谱面未使用；只画外圈即可满足视觉。
    drawRRect(outer, paint);
  }

  @override
  void drawOval(ui.Rect rect, ui.Paint paint) {
    final fill = paint.style == ui.PaintingStyle.fill;
    _applyPaint(paint, fill: fill);
    _appendPath(VPath().addOval(rect.left, rect.top, rect.width, rect.height));
    _out.write(fill ? 'f\n' : 'S\n');
    _endPaint();
  }

  @override
  void drawCircle(ui.Offset c, double radius, ui.Paint paint) =>
      drawOval(ui.Rect.fromCircle(center: c, radius: radius), paint);

  @override
  void drawArc(ui.Rect rect, double startAngle, double sweepAngle, bool useCenter, ui.Paint paint) {
    final cx = rect.center.dx;
    final cy = rect.center.dy;
    final rx = rect.width / 2;
    final ry = rect.height / 2;
    final path = VPath();
    if (useCenter) {
      path.moveTo(cx, cy);
      path.lineTo(cx + rx * math.cos(startAngle), cy + ry * math.sin(startAngle));
    } else {
      path.moveTo(cx + rx * math.cos(startAngle), cy + ry * math.sin(startAngle));
    }
    // 每 90° 一段三次贝塞尔。
    final steps = (sweepAngle.abs() / (math.pi / 2)).ceil().clamp(1, 8);
    final step = sweepAngle / steps;
    for (var i = 0; i < steps; i++) {
      final a0 = startAngle + step * i;
      final a1 = a0 + step;
      final k = 4 / 3 * math.tan(step / 4);
      final x0 = cx + rx * math.cos(a0), y0 = cy + ry * math.sin(a0);
      final x1 = cx + rx * math.cos(a1), y1 = cy + ry * math.sin(a1);
      path.cubicTo(
        x0 - k * rx * math.sin(a0),
        y0 + k * ry * math.cos(a0),
        x1 + k * rx * math.sin(a1),
        y1 - k * ry * math.cos(a1),
        x1,
        y1,
      );
    }
    if (useCenter) path.close();
    final fill = paint.style == ui.PaintingStyle.fill;
    _applyPaint(paint, fill: fill);
    _appendPath(path);
    _out.write(fill ? 'f\n' : 'S\n');
    _endPaint();
  }

  @override
  void drawPath(ui.Path path, ui.Paint paint) {
    // 走 ui.Path 拿不到曲线指令，说明谱面里还有未迁移的路径。
    throw UnsupportedError('VectorCanvas.drawPath 未实现（请改用 vectorPath）');
  }

  /// 绘制自绘路径（与屏幕共用同一份 [VPath]）。
  @override
  void vectorPath(VPath path, ui.Paint paint) {
    if (path.isEmpty) return;
    final fill = paint.style == ui.PaintingStyle.fill;
    _applyPaint(paint, fill: fill);
    _appendPath(path);
    _out.write(fill ? 'f\n' : 'S\n');
    _endPaint();
  }

  /// 文本：屏幕用 `TextPainter` 绘制，这里用嵌入字体 + Identity-H 编码。
  ///
  /// [x] 是左边界，[baselineY] 是基线位置的 y（逻辑坐标）。
  @override
  void text(String s, double x, double baselineY, double fontSize, ui.Color color) {
    if (s.isEmpty) return;
    final closed = _useAlpha(_alphaOf(color));
    _out.write('BT /${font.resourceName} ${_n(fontSize)} Tf ${_rgb(color)} rg '
        '1 0 0 -1 ${_n(x)} ${_n(baselineY)} Tm <${font.encodeHex(s)}> Tj ET\n');
    if (closed) _out.write('Q\n');
  }

  // -- 内部 ---------------------------------------------------------------

  static int _alphaOf(ui.Color color) => (color.toARGB32() >> 24) & 0xFF;

  bool _alphaOpen = false;

  /// 需要透明度时返回 true（调用方在绘制结束后补 `Q`）。
  bool _useAlpha(int alpha) {
    if (alpha >= 255) return false;
    final entry = _alphaStates.putIfAbsent(alpha, () {
      final objNum = doc.reserve();
      final a = alpha / 255.0;
      doc.setObject(objNum, '<< /Type /ExtGState /ca ${_n(a)} /CA ${_n(a)} >>');
      return ('GS${_alphaStates.length}', objNum);
    });
    _out.write('q /${entry.$1} gs\n');
    return true;
  }

  void _applyPaint(ui.Paint paint, {required bool fill}) {
    _alphaOpen = _useAlpha(_alphaOf(paint.color));
    _out.write('${_rgb(paint.color)} ${fill ? 'rg' : 'RG'}\n');
    if (!fill) {
      _out.write('${_n(paint.strokeWidth)} w\n');
      _out.write('${_capCode(paint.strokeCap)} J ${_joinCode(paint.strokeJoin)} j\n');
    }
  }

  void _endPaint() {
    if (_alphaOpen) {
      _out.write('Q\n');
      _alphaOpen = false;
    }
  }

  void _appendPath(VPath path) {
    for (final op in path.ops) {
      final a = op.args;
      switch (op.verb) {
        case 'M':
          _out.write('${_n(a[0])} ${_n(a[1])} m\n');
          break;
        case 'L':
          _out.write('${_n(a[0])} ${_n(a[1])} l\n');
          break;
        case 'C':
          _out.write('${_n(a[0])} ${_n(a[1])} ${_n(a[2])} ${_n(a[3])} ${_n(a[4])} ${_n(a[5])} c\n');
          break;
        case 'Q':
          // 二次贝塞尔升阶为三次。
          _out.write('${_n(a[0])} ${_n(a[1])} ${_n(a[2])} ${_n(a[3])} ${_n(a[2])} ${_n(a[3])} c\n');
          break;
        case 'Z':
          _out.write('h\n');
          break;
      }
    }
  }

  void _appendRRect(ui.RRect r) {
    final rect = r.outerRect;
    final rx = r.tlRadiusX;
    final ry = r.tlRadiusY;
    final path = VPath();
    if (rx <= 0 || ry <= 0) {
      path.addRect(rect.left, rect.top, rect.width, rect.height);
    } else {
      const k = 0.5522847498;
      final ox = rx * k;
      final oy = ry * k;
      path
        ..moveTo(rect.left + rx, rect.top)
        ..lineTo(rect.right - rx, rect.top)
        ..cubicTo(rect.right - rx + ox, rect.top, rect.right, rect.top + ry - oy, rect.right, rect.top + ry)
        ..lineTo(rect.right, rect.bottom - ry)
        ..cubicTo(rect.right, rect.bottom - ry + oy, rect.right - rx + ox, rect.bottom, rect.right - rx, rect.bottom)
        ..lineTo(rect.left + rx, rect.bottom)
        ..cubicTo(rect.left + rx - ox, rect.bottom, rect.left, rect.bottom - ry + oy, rect.left, rect.bottom - ry)
        ..lineTo(rect.left, rect.top + ry)
        ..cubicTo(rect.left, rect.top + ry - oy, rect.left + rx - ox, rect.top, rect.left + rx, rect.top)
        ..close();
    }
    _appendPath(path);
  }

  static int _capCode(ui.StrokeCap cap) => switch (cap) {
        ui.StrokeCap.butt => 0,
        ui.StrokeCap.round => 1,
        ui.StrokeCap.square => 2,
      };

  static int _joinCode(ui.StrokeJoin join) => switch (join) {
        ui.StrokeJoin.miter => 0,
        ui.StrokeJoin.round => 1,
        ui.StrokeJoin.bevel => 2,
      };

  /// `r g b` 三元组（PDF 颜色不含 alpha，透明度走 ExtGState）。
  static String _rgb(ui.Color color) {
    final argb = color.toARGB32();
    final r = ((argb >> 16) & 0xFF) / 255.0;
    final g = ((argb >> 8) & 0xFF) / 255.0;
    final b = (argb & 0xFF) / 255.0;
    return '${_n(r)} ${_n(g)} ${_n(b)}';
  }

  static String _n(double v) {
    if (v.isNaN || v.isInfinite) return '0';
    final s = v.toStringAsFixed(3);
    if (!s.contains('.')) return s;
    var end = s.length;
    while (end > 0 && s[end - 1] == '0') {
      end--;
    }
    if (end > 0 && s[end - 1] == '.') end--;
    return s.substring(0, end);
  }

  /// 未实现的 Canvas 成员（图像、顶点、阴影等谱面用不到）。
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
