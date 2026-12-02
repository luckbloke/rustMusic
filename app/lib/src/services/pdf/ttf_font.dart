import 'dart:typed_data';

/// 最小 TrueType 解析器：只取 PDF 嵌入所需的表（cmap / hmtx / head / hhea /
/// maxp / OS-2 / post），不解析轮廓。
///
/// 只支持 glyf 轮廓的 TrueType（`0x00010000` 或 `true`）。CFF/OTF（`OTTO`）
/// 会被 [TtfFont.isSupported] 判为不支持——这类字体无法作为 FontFile2 嵌入。
class TtfFont {
  TtfFont._(this._bytes, this._tables, this.sfntVersion);

  final ByteData _bytes;
  final Map<String, _TableRecord> _tables;
  final int sfntVersion;

  /// 字符 → 字形 id（从 cmap 子表构建，只收 BMP + 增补平面）。
  final Map<int, int> _cmap = {};

  late final int unitsPerEm;
  late final int ascender;
  late final int descender;
  late final int numGlyphs;
  late final int numberOfHMetrics;
  late final int bboxXMin;
  late final int bboxYMin;
  late final int bboxXMax;
  late final int bboxYMax;
  late final double italicAngle;
  late final int weightClass;
  late final String postScriptName;
  late final int fsType;

  /// 解析结果是否可用（PDF 嵌入需要 glyf + cmap + hmtx + head + hhea + maxp）。
  bool get isSupported => _supported;
  bool _supported = false;

  bool get isTrueTypeGlyf => sfntVersion == 0x00010000 || sfntVersion == 0x74727565;

  static TtfFont parse(Uint8List data) {
    final bytes = ByteData.sublistView(data);
    final version = bytes.getUint32(0);
    final numTables = bytes.getUint16(4);
    final tables = <String, _TableRecord>{};
    for (var i = 0; i < numTables; i++) {
      final rec = 12 + i * 16;
      final tag = String.fromCharCodes([
        bytes.getUint8(rec),
        bytes.getUint8(rec + 1),
        bytes.getUint8(rec + 2),
        bytes.getUint8(rec + 3),
      ]);
      tables[tag] = _TableRecord(bytes.getUint32(rec + 8), bytes.getUint32(rec + 12));
    }
    final font = TtfFont._(bytes, tables, version);
    font._readBasics();
    return font;
  }

  void _readBasics() {
    final head = _tables['head'];
    final hhea = _tables['hhea'];
    final maxp = _tables['maxp'];
    final hmtx = _tables['hmtx'];
    final cmap = _tables['cmap'];
    final usable = head != null &&
        hhea != null &&
        maxp != null &&
        hmtx != null &&
        cmap != null &&
        isTrueTypeGlyf;

    unitsPerEm = usable ? _bytes.getUint16(head.offset + 18) : 1000;
    numGlyphs = usable ? _bytes.getUint16(maxp.offset + 4) : 0;
    numberOfHMetrics = usable ? _bytes.getUint16(hhea.offset + 34) : 0;
    ascender = usable ? _bytes.getInt16(hhea.offset + 4) : 800;
    descender = usable ? _bytes.getInt16(hhea.offset + 6) : -200;
    bboxXMin = usable ? _bytes.getInt16(head.offset + 36) : 0;
    bboxYMin = usable ? _bytes.getInt16(head.offset + 38) : -200;
    bboxXMax = usable ? _bytes.getInt16(head.offset + 40) : 1000;
    bboxYMax = usable ? _bytes.getInt16(head.offset + 42) : 800;

    if (!usable) {
      italicAngle = 0;
      weightClass = 400;
      fsType = 0;
      postScriptName = 'Unknown';
      _supported = false;
      return;
    }

    final post = _tables['post'];
    italicAngle = post == null ? 0 : _bytes.getInt32(post.offset + 4) / 65536.0;
    final os2 = _tables['OS/2'];
    weightClass = os2 == null ? 400 : _bytes.getUint16(os2.offset + 4);
    fsType = os2 == null ? 0 : _bytes.getUint16(os2.offset + 8);
    postScriptName = _readPostScriptName() ?? 'EmbeddedFont';

    _readCmap(cmap);
    _supported = _cmap.isNotEmpty && numGlyphs > 0 && numberOfHMetrics > 0;
  }

  String? _readPostScriptName() {
    final name = _tables['name'];
    if (name == null) return null;
    try {
      final count = _bytes.getUint16(name.offset + 2);
      final stringOffset = name.offset + _bytes.getUint16(name.offset + 4);
      for (var i = 0; i < count; i++) {
        final rec = name.offset + 6 + i * 12;
        final platformId = _bytes.getUint16(rec);
        final nameId = _bytes.getUint16(rec + 6);
        final length = _bytes.getUint16(rec + 8);
        final offset = stringOffset + _bytes.getUint16(rec + 10);
        if (nameId != 6) continue;
        if (platformId == 3) {
          final chars = <int>[];
          for (var j = 0; j + 1 < length; j += 2) {
            chars.add(_bytes.getUint16(offset + j));
          }
          return String.fromCharCodes(chars).replaceAll('\u0000', '');
        }
        if (platformId == 1) {
          return String.fromCharCodes([
            for (var j = 0; j < length; j++) _bytes.getUint8(offset + j),
          ]);
        }
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  void _readCmap(_TableRecord cmap) {
    final count = _bytes.getUint16(cmap.offset + 2);
    _SubtableRef? best;
    for (var i = 0; i < count; i++) {
      final rec = cmap.offset + 4 + i * 8;
      final platformId = _bytes.getUint16(rec);
      final encodingId = _bytes.getUint16(rec + 2);
      final subOffset = cmap.offset + _bytes.getUint32(rec + 4);
      final format = _bytes.getUint16(subOffset);
      final score = _subtableScore(platformId, encodingId, format);
      if (score > 0 && (best == null || score > best.score)) {
        best = _SubtableRef(subOffset, format, score);
      }
    }
    final sub = best;
    if (sub == null) return;
    if (sub.format == 4) {
      _readCmapFormat4(sub.offset);
    } else if (sub.format == 12) {
      _readCmapFormat12(sub.offset);
    } else if (sub.format == 6) {
      _readCmapFormat6(sub.offset);
    }
  }

  static int _subtableScore(int platformId, int encodingId, int format) {
    if (platformId == 3 && encodingId == 10 && format == 12) return 100;
    if (platformId == 0 && format == 12) return 90;
    if (platformId == 3 && encodingId == 1 && format == 4) return 80;
    if (platformId == 0 && format == 4) return 70;
    if (platformId == 3 && encodingId == 0 && format == 4) return 60;
    if (format == 6) return 30;
    return 0;
  }

  void _readCmapFormat4(int offset) {
    final segCountX2 = _bytes.getUint16(offset + 6);
    final segCount = segCountX2 ~/ 2;
    final endBase = offset + 14;
    final startBase = endBase + segCountX2 + 2;
    final deltaBase = startBase + segCountX2;
    final rangeBase = deltaBase + segCountX2;
    for (var i = 0; i < segCount; i++) {
      final end = _bytes.getUint16(endBase + i * 2);
      final start = _bytes.getUint16(startBase + i * 2);
      final delta = _bytes.getInt16(deltaBase + i * 2);
      final rangeOffset = _bytes.getUint16(rangeBase + i * 2);
      if (start == 0xFFFF) continue;
      for (var c = start; c <= end && c != 0xFFFF; c++) {
        int gid;
        if (rangeOffset == 0) {
          gid = (c + delta) & 0xFFFF;
        } else {
          final addr = rangeBase + i * 2 + rangeOffset + (c - start) * 2;
          if (addr + 1 >= _bytes.lengthInBytes) continue;
          gid = _bytes.getUint16(addr);
          if (gid != 0) gid = (gid + delta) & 0xFFFF;
        }
        if (gid != 0 && gid < numGlyphs) _cmap[c] = gid;
      }
    }
  }

  void _readCmapFormat12(int offset) {
    final nGroups = _bytes.getUint32(offset + 12);
    var p = offset + 16;
    for (var i = 0; i < nGroups; i++) {
      final startChar = _bytes.getUint32(p);
      final endChar = _bytes.getUint32(p + 4);
      final startGid = _bytes.getUint32(p + 8);
      if (endChar - startChar > 0x30000) {
        p += 12;
        continue;
      }
      for (var c = startChar; c <= endChar; c++) {
        final gid = startGid + (c - startChar);
        if (gid != 0 && gid < numGlyphs) _cmap[c] = gid;
      }
      p += 12;
    }
  }

  void _readCmapFormat6(int offset) {
    final first = _bytes.getUint16(offset + 6);
    final count = _bytes.getUint16(offset + 8);
    for (var i = 0; i < count; i++) {
      final gid = _bytes.getUint16(offset + 10 + i * 2);
      if (gid != 0 && gid < numGlyphs) _cmap[first + i] = gid;
    }
  }

  /// 码位 → 字形 id；缺字返回 0（.notdef）。
  int glyphId(int codePoint) => _cmap[codePoint] ?? 0;

  /// 字形宽度（字体单位，1 em = [unitsPerEm]）。
  int advanceWidth(int glyphId) {
    final hmtx = _tables['hmtx'];
    if (hmtx == null) return unitsPerEm ~/ 2;
    final index = glyphId < numberOfHMetrics ? glyphId : numberOfHMetrics - 1;
    if (index < 0) return unitsPerEm ~/ 2;
    return _bytes.getUint16(hmtx.offset + index * 4);
  }

  /// 宽度换算成 1000 单位 em（PDF 的 `/W` 与 `/DW` 用它）。
  int advanceInMilliEm(int glyphId) {
    if (unitsPerEm == 0) return 500;
    return (advanceWidth(glyphId) * 1000 / unitsPerEm).round();
  }

  /// 文本宽度（em 单位；1.0 = 字号大小）。
  double measureEm(String text) {
    var total = 0;
    for (final rune in text.runes) {
      total += advanceInMilliEm(glyphId(rune));
    }
    return total / 1000.0;
  }

  /// 字体原始字节（用于 FontFile2 嵌入；调用方负责 Flate 压缩）。
  Uint8List rawBytes() => _bytes.buffer.asUint8List(_bytes.offsetInBytes, _bytes.lengthInBytes);

  bool hasGlyph(int codePoint) => _cmap.containsKey(codePoint);
}

class _TableRecord {
  _TableRecord(this.offset, this.length);
  final int offset;
  final int length;
}

class _SubtableRef {
  _SubtableRef(this.offset, this.format, this.score);
  final int offset;
  final int format;
  final int score;
}
