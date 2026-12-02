import 'dart:convert';
import 'dart:io' show ZLibCodec;
import 'dart:typed_data';

import 'ttf_font.dart';

/// 极简 PDF 1.4 写入器：对象表 + Flate 流 + xref + trailer。
///
/// 只覆盖本项目需要的功能：路径填充/描边、裁剪、透明度、CID 字体文本。
/// 不追求通用性，因此没有对象流、交叉引用流、增量更新等 PDF 1.5 特性，
/// 目标是任何阅读器（含 Android 内置 PDFium）都能打开。
class PdfDoc {
  PdfDoc() {
    _objects[1] = _latin1('<< /Type /Catalog /Pages 2 0 R >>');
    _objects[2] = _latin1('<< /Type /Pages /Kids [] /Count 0 >>');
    _next = 3;
  }

  final Map<int, Uint8List> _objects = {};
  int _next = 3;
  final List<int> _pageRefs = [];
  int? _infoRef;

  /// 文档信息字典（/Title /Producer …）的对象号。
  void setInfoRef(int ref) => _infoRef = ref;

  /// 尾部字节（未压缩），用于在生成 PDF 前做断言/单测。
  static const String header = '%PDF-1.4\n';

  int reserve() => _next++;

  void setObject(int num, String body) => _objects[num] = _latin1(body);

  void setBytes(int num, Uint8List body) => _objects[num] = body;

  /// 添加一个流对象，返回对象号。[dict] 是除 /Length 外的字典内容（如
  /// `/Type /XObject /Subtype /Image ...`）。
  int addStream(List<int> data, {required String dict, bool compress = true}) {
    final payload = compress
        ? Uint8List.fromList(ZLibCodec(level: 9).encode(data))
        : Uint8List.fromList(data);
    final num = reserve();
    final head = _latin1(
      '<< $dict${compress ? ' /Filter /FlateDecode' : ''} /Length ${payload.length} >>\nstream\n',
    );
    const tail = '\nendstream';
    final body = BytesBuilder(copy: false)
      ..add(head)
      ..add(payload)
      ..add(_latin1(tail));
    _objects[num] = body.takeBytes();
    return num;
  }

  /// 用 Flate 压缩原始字节（供 FontFile2 等需要外部压缩的场景）。
  Uint8List deflate(List<int> data) => Uint8List.fromList(ZLibCodec(level: 9).encode(data));

  /// 写入一页。[width]/[height] 单位是 PDF 点（1/72 英寸）。
  void addPage({
    required int pageObj,
    required int contentObj,
    required double width,
    required double height,
    required String resources,
  }) {
    setObject(
      pageObj,
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${_num(width)} ${_num(height)}] '
      '/Resources $resources /Contents $contentObj 0 R >>',
    );
    _pageRefs.add(pageObj);
  }

  void setPages({String extra = ''}) {
    final kids = _pageRefs.map((n) => '$n 0 R').join(' ');
    setObject(2, '<< /Type /Pages /Kids [$kids] /Count ${_pageRefs.length}$extra >>');
  }

  Uint8List build() {
    final out = BytesBuilder(copy: false);
    out.add(_latin1('%PDF-1.4\n'));
    // 二进制标记，提示工具这是二进制文件。
    out.add([0x25, 0xE2, 0xE3, 0xCF, 0xD3, 0x0A]);

    final offsets = <int, int>{};
    var position = out.length;
    final maxObj = _next - 1;
    for (var num = 1; num <= maxObj; num++) {
      final body = _objects[num];
      if (body == null) continue;
      offsets[num] = position;
      final header = _latin1('$num 0 obj\n');
      out.add(header);
      out.add(body);
      out.add(_latin1('\nendobj\n'));
      position = out.length;
    }

    final xrefPos = position;
    final sb = StringBuffer('xref\n0 ${maxObj + 1}\n');
    sb.write('0000000000 65535 f \n');
    for (var num = 1; num <= maxObj; num++) {
      final off = offsets[num];
      if (off == null) {
        sb.write('0000000000 65535 f \n');
      } else {
        sb.write('${off.toString().padLeft(10, '0')} 00000 n \n');
      }
    }
    sb.write('trailer\n<< /Size ${maxObj + 1} /Root 1 0 R'
        '${_infoRef == null ? '' : ' /Info $_infoRef 0 R'} >>\n'
        'startxref\n$xrefPos\n%%EOF\n');
    out.add(_latin1(sb.toString()));
    return out.takeBytes();
  }

  static Uint8List _latin1(String s) => Uint8List.fromList(latin1.encode(s));

  /// PDF 文本串：中文必须用 UTF-16BE + BOM，否则 Info 字典会编码失败。
  /// 返回 `<FEFF....>` 形式的十六进制串，可直接塞进字典。
  static String textString(String s) {
    final sb = StringBuffer('<FEFF');
    for (final rune in s.runes) {
      if (rune <= 0xFFFF) {
        sb.write(rune.toRadixString(16).padLeft(4, '0').toUpperCase());
      } else {
        final v = rune - 0x10000;
        sb.write((0xD800 + (v >> 10)).toRadixString(16).padLeft(4, '0').toUpperCase());
        sb.write((0xDC00 + (v & 0x3FF)).toRadixString(16).padLeft(4, '0').toUpperCase());
      }
    }
    sb.write('>');
    return sb.toString();
  }

  static String _num(double v) {
    if (v.isNaN || v.isInfinite) return '0';
    // 保留 3 位小数，去掉多余的 0。
    final s = v.toStringAsFixed(3);
    if (!s.contains('.')) return s;
    var end = s.length;
    while (end > 0 && s[end - 1] == '0') {
      end--;
    }
    if (end > 0 && s[end - 1] == '.') end--;
    return s.substring(0, end);
  }
}

/// 嵌入的 CID 字体：把子集 TrueType 作为 FontFile2 嵌入，用 Identity-H
/// 编码（2 字节字形 id），因此不依赖阅读器预装任何中文字体。
class PdfEmbeddedFont {
  PdfEmbeddedFont(this.ttf);

  final TtfFont ttf;
  final Map<int, int> _usedGlyphs = {}; // gid -> 首个码位（用于 ToUnicode）

  /// 资源名（页面 /Resources /Font 字典里的键）。
  String resourceName = 'F1';

  int? _type0Ref;

  /// 先占号，便于在内容流里引用字体（资源字典需要对象号），
  /// 真正写入 [write] 时再补齐宽度表与 ToUnicode（那时才知道用了哪些字形）。
  int reserveRef(PdfDoc doc) => _type0Ref ??= doc.reserve();

  /// Type0 字体对象号（必须先调用 [reserveRef] 或 [write]）。
  int get objectRef {
    final ref = _type0Ref;
    if (ref == null) throw StateError('PdfEmbeddedFont.write() 尚未调用');
    return ref;
  }

  TtfFont get font => ttf;

  /// 文本是否需要嵌入（缺字时仍会写 .notdef，但调用方可以据此降级）。
  bool covers(String text) => text.runes.every(ttf.hasGlyph);

  String encodeHex(String text) {
    final sb = StringBuffer();
    for (final rune in text.runes) {
      final gid = ttf.glyphId(rune);
      _usedGlyphs.putIfAbsent(gid, () => rune);
      sb.write(gid.toRadixString(16).padLeft(4, '0'));
    }
    return sb.toString();
  }

  double measureEm(String text) => ttf.measureEm(text);

  /// 把字体对象写进文档，返回 Type0 字体对象号。
  int write(PdfDoc doc) {
    if (_written) return _type0Ref!;

    final scale = ttf.unitsPerEm == 0 ? 1.0 : 1000.0 / ttf.unitsPerEm;
    final bbox = [
      (ttf.bboxXMin * scale).round(),
      (ttf.bboxYMin * scale).round(),
      (ttf.bboxXMax * scale).round(),
      (ttf.bboxYMax * scale).round(),
    ].join(' ');
    final ascent = (ttf.ascender * scale).round();
    final descent = (ttf.descender * scale).round();
    final capHeight = (ascent * 0.72).round();

    final fontFile = doc.reserve();
    final raw = ttf.rawBytes();
    final compressed = doc.deflate(raw);
    final fontBytes = BytesBuilder(copy: false)
      ..add(_ascii('<< /Length ${compressed.length} /Length1 ${raw.length} /Filter /FlateDecode >>\nstream\n'))
      ..add(compressed)
      ..add(_ascii('\nendstream'));
    doc.setBytes(fontFile, fontBytes.takeBytes());

    final descriptor = doc.reserve();
    doc.setObject(
      descriptor,
      '<< /Type /FontDescriptor /FontName /${ttf.postScriptName} /Flags 4 '
      '/FontBBox [$bbox] /ItalicAngle ${ttf.italicAngle.toStringAsFixed(1)} '
      '/Ascent $ascent /Descent $descent /CapHeight $capHeight /StemV 80 '
      '/FontFile2 $fontFile 0 R >>',
    );

    // /W：每字形一条 "gid gid width" 三元组，紧凑且无需排序分组。
    final gids = _usedGlyphs.keys.toList()..sort();
    final widths = StringBuffer();
    for (final gid in gids) {
      widths.write('$gid $gid ${ttf.advanceInMilliEm(gid)} ');
    }

    final toUnicode = _writeToUnicodeCMap(doc);

    final cidFont = doc.reserve();
    doc.setObject(
      cidFont,
      '<< /Type /Font /Subtype /CIDFontType2 /BaseFont /${ttf.postScriptName} '
      '/CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> '
      '/FontDescriptor $descriptor 0 R /DW 1000 /W [${widths.toString().trim()}] '
      '/CIDToGIDMap /Identity >>',
    );

    final type0 = reserveRef(doc);
    doc.setObject(
      type0,
      '<< /Type /Font /Subtype /Type0 /BaseFont /${ttf.postScriptName} '
      '/Encoding /Identity-H /DescendantFonts [$cidFont 0 R] '
      '/ToUnicode $toUnicode 0 R >>',
    );
    _written = true;
    return type0;
  }

  bool _written = false;

  int _writeToUnicodeCMap(PdfDoc doc) {
    final entries = _usedGlyphs.entries.toList()..sort((a, b) => a.key.compareTo(b.key));
    final sb = StringBuffer()
      ..write('/CIDInit /ProcSet findresource begin\n')
      ..write('12 dict begin\nbegincmap\n')
      ..write('/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n')
      ..write('/CMapName /Adobe-Identity-UCS def\n/CMapType 2 def\n')
      ..write('1 begincodespacerange\n<0000> <FFFF>\nendcodespacerange\n');
    for (var i = 0; i < entries.length; i += 100) {
      final chunk = entries.skip(i).take(100).toList();
      sb.write('${chunk.length} beginbfchar\n');
      for (final e in chunk) {
        final gid = e.key.toRadixString(16).padLeft(4, '0');
        final cp = e.value;
        final utf16 = _utf16BE(cp);
        sb.write('<$gid> <$utf16>\n');
      }
      sb.write('endbfchar\n');
    }
    sb.write('endcmap\nCMapName currentdict /CMap defineresource pop\nend\nend\n');
    return doc.addStream(utf8.encode(sb.toString()), dict: '');
  }

  static String _utf16BE(int codePoint) {
    if (codePoint <= 0xFFFF) return codePoint.toRadixString(16).padLeft(4, '0');
    final v = codePoint - 0x10000;
    final hi = 0xD800 + (v >> 10);
    final lo = 0xDC00 + (v & 0x3FF);
    return hi.toRadixString(16).padLeft(4, '0') + lo.toRadixString(16).padLeft(4, '0');
  }

  static Uint8List _ascii(String s) => Uint8List.fromList(latin1.encode(s));
}
