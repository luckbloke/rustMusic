import 'dart:ui' as ui;

/// 与 `ui.Path` 同构的最小路径：只记录构造指令，既能转回 `ui.Path` 供屏幕
/// 绘制，也能直接序列化成 PDF 路径指令。
///
/// 谱面里的谱号、符头等曲线都由本项目自己构造，所以用这个类就能保证
/// 屏幕与 PDF 用的是同一条曲线，不会出现「矢量版看起来不一样」。
class VPath {
  VPath();

  /// 指令列表：('M'|'L'|'C'|'Q'|'Z', [参数...])
  final List<VPathOp> ops = [];

  bool get isEmpty => ops.isEmpty;

  VPath moveTo(double x, double y) {
    ops.add(VPathOp('M', [x, y]));
    return this;
  }

  VPath lineTo(double x, double y) {
    ops.add(VPathOp('L', [x, y]));
    return this;
  }

  VPath cubicTo(double x1, double y1, double x2, double y2, double x3, double y3) {
    ops.add(VPathOp('C', [x1, y1, x2, y2, x3, y3]));
    return this;
  }

  VPath quadTo(double x1, double y1, double x2, double y2) {
    ops.add(VPathOp('Q', [x1, y1, x2, y2]));
    return this;
  }

  VPath close() {
    ops.add(const VPathOp('Z', []));
    return this;
  }

  /// 追加一个圆（四段三次贝塞尔，误差 < 0.03% 半径）。
  VPath addOval(double left, double top, double width, double height) {
    final rx = width / 2;
    final ry = height / 2;
    final cx = left + rx;
    final cy = top + ry;
    const k = 0.5522847498;
    final ox = rx * k;
    final oy = ry * k;
    moveTo(cx, cy - ry);
    cubicTo(cx + ox, cy - ry, cx + rx, cy - oy, cx + rx, cy);
    cubicTo(cx + rx, cy + oy, cx + ox, cy + ry, cx, cy + ry);
    cubicTo(cx - ox, cy + ry, cx - rx, cy + oy, cx - rx, cy);
    cubicTo(cx - rx, cy - oy, cx - ox, cy - ry, cx, cy - ry);
    close();
    return this;
  }

  VPath addRect(double left, double top, double width, double height) {
    moveTo(left, top);
    lineTo(left + width, top);
    lineTo(left + width, top + height);
    lineTo(left, top + height);
    close();
    return this;
  }

  ui.Path toUiPath() {
    final p = ui.Path();
    for (final op in ops) {
      final a = op.args;
      switch (op.verb) {
        case 'M':
          p.moveTo(a[0], a[1]);
          break;
        case 'L':
          p.lineTo(a[0], a[1]);
          break;
        case 'C':
          p.cubicTo(a[0], a[1], a[2], a[3], a[4], a[5]);
          break;
        case 'Q':
          p.quadraticBezierTo(a[0], a[1], a[2], a[3]);
          break;
        case 'Z':
          p.close();
          break;
      }
    }
    return p;
  }
}

class VPathOp {
  const VPathOp(this.verb, this.args);
  final String verb;
  final List<double> args;
}

/// 「能直接吃 [VPath] 的 Canvas」。
///
/// 谱面绘制代码只依赖这个接口判断走屏幕还是走 PDF，因此 widget 层不必
/// 依赖整个 PDF 实现。
abstract class VectorPathSink {
  void vectorPath(VPath path, ui.Paint paint);
}

/// 「能把文本写进矢量输出」的 Canvas。
abstract class VectorTextSink {
  /// [x] 左边界，[baselineY] 基线 y，[fontSize] 字号（逻辑像素 = PDF 点）。
  void text(String text, double x, double baselineY, double fontSize, ui.Color color);
}
