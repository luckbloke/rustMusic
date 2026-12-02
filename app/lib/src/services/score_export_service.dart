import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Color, Offset, Paint;

import 'package:flutter/services.dart' show rootBundle;

import '../models/song.dart';
import '../widgets/score_view.dart';
import 'pdf/pdf_doc.dart';
import 'pdf/ttf_font.dart';
import 'pdf/vector_canvas.dart';

/// 乐谱导出：MusicXML（可被 MuseScore / Sibelius 打开）与矢量 PDF。
///
/// 两者都不引入第三方依赖：
/// - MusicXML 按 3.1 partwise 结构手写，`divisions = 8`（每四分音符 8 份）；
/// - PDF 把谱面绘制指令直接写成 PDF 内容流（路径 + 嵌入子集字体），
///   没有位图，缩放不失真，文字可选中/可检索。
class ScoreExportService {
  /// 每个四分音符的等分数量。
  static const int divisions = 8;

  /// 子集字体（LxgwWenKai Lite → GB2312 一级字，OFL 1.1）。
  static const String scoreFontAsset = 'assets/fonts/ShenglanScore.ttf';
  static TtfFont? _fontCache;

  static Future<TtfFont> loadScoreFont() async {
    final cached = _fontCache;
    if (cached != null) return cached;
    final data = await rootBundle.load(scoreFontAsset);
    final font = TtfFont.parse(data.buffer.asUint8List());
    _fontCache = font;
    return font;
  }

  /// 生成 MusicXML 字符串。
  static String musicXml(Song song) {
    final bpm = song.bpm <= 0 ? 96 : song.bpm;
    final spb = 60.0 / bpm;
    final key = _KeySig.parse(song.key);

    // 时间轴：以小节为单位铺开，覆盖旋律、和声与和弦的并集。
    final totalSecs = <double>[
      song.durationSecs,
      for (final n in song.melody) n.end,
      for (final n in song.harmony) n.end,
      for (final c in song.chords) c.end,
    ].reduce((a, b) => a > b ? a : b);
    final barDur = spb * 4;
    final bars = (totalSecs / barDur).ceil().clamp(1, 512);

    final buffer = StringBuffer();
    buffer.writeln('<?xml version="1.0" encoding="UTF-8"?>');
    buffer.writeln(
      '<!DOCTYPE score-partwise PUBLIC "-//Recordare//DTD MusicXML 3.1 Partwise//EN" '
      '"http://www.musicxml.org/dtds/partwise.dtd">',
    );
    buffer.writeln('<score-partwise version="3.1">');
    buffer.writeln('  <work><work-title>${_esc(song.title)}</work-title></work>');
    buffer.writeln('  <identification>');
    buffer.writeln('    <creator type="composer">声澜音乐</creator>');
    buffer.writeln('    <encoding><software>声澜音乐 v1.3</software>'
        '<encoding-date>${DateTime.now().toIso8601String().substring(0, 10)}</encoding-date>'
        '</encoding>');
    buffer.writeln('  </identification>');
    final hasHarmony = song.harmony.isNotEmpty;
    buffer.write('  <part-list><score-part id="P1">'
        '<part-name>Voice</part-name></score-part>');
    if (hasHarmony) {
      buffer.write('<score-part id="P2"><part-name>Harmony</part-name>'
          '</score-part>');
    }
    buffer.writeln('</part-list>');

    _writePart(
      buffer,
      song,
      id: 'P1',
      notes: song.melody,
      withChords: true,
      key: key,
      bpm: bpm,
      spb: spb,
      barDur: barDur,
      bars: bars,
    );
    if (hasHarmony) {
      _writePart(
        buffer,
        song,
        id: 'P2',
        notes: song.harmony,
        withChords: false,
        key: key,
        bpm: bpm,
        spb: spb,
        barDur: barDur,
        bars: bars,
      );
    }
    buffer.writeln('</score-partwise>');
    return buffer.toString();
  }

  /// 写一个声部（主旋律 P1 / 和声 P2）。
  static void _writePart(
    StringBuffer buffer,
    Song song, {
    required String id,
    required List<NoteEvent> notes,
    required bool withChords,
    required _KeySig key,
    required int bpm,
    required double spb,
    required double barDur,
    required int bars,
  }) {
    buffer.writeln('  <part id="$id">');
    for (var bar = 0; bar < bars; bar++) {
      final barStart = bar * barDur;
      final barEnd = barStart + barDur;
      buffer.writeln('    <measure number="${bar + 1}">');
      if (bar == 0) {
        buffer.writeln('      <attributes>');
        buffer.writeln('        <divisions>$divisions</divisions>');
        buffer.writeln('        <key><fifths>${key.fifths}</fifths></key>');
        buffer.writeln('        <time><beats>4</beats><beat-type>4</beat-type></time>');
        buffer.writeln('        <clef><sign>G</sign><line>2</line></clef>');
        buffer.writeln('      </attributes>');
        if (bpm > 0) {
          buffer.writeln('      <direction placement="above"><direction-type>'
              '<metronome><beat-unit>quarter</beat-unit>'
              '<per-minute>$bpm</per-minute></metronome></direction-type>'
              '</direction>');
        }
      }

      // 本小节内的和弦（可能因为拍内覆盖而出现多个）；和弦标记只写一遍。
      if (withChords) {
        for (final chord in song.chords) {
          if (chord.start < barStart - 1e-6 || chord.start >= barEnd - 1e-6) {
            continue;
          }
          final offset = ((chord.start - barStart) / spb * divisions).round();
          buffer.writeln('      <harmony>');
          if (offset > 0) {
            buffer.writeln('        <offset>$offset</offset>');
          }
          buffer.write(_harmonyBody(chord.name));
          buffer.writeln('      </harmony>');
        }
      }

      // 本小节的音符，按时间排序并补休止符。
      final inBar = <NoteEvent>[
        for (final n in notes)
          if (n.start >= barStart - 1e-6 && n.start < barEnd - 1e-6) n,
      ]..sort((a, b) => a.start.compareTo(b.start));

      var cursor = barStart;
      for (final note in inBar) {
        final gap = note.start - cursor;
        if (gap > spb / divisions) {
          _writeRest(buffer, _units(gap, spb), 0);
        }
        final units = _units(note.end - note.start, spb);
        _writeNote(
          buffer,
          midi: note.midi,
          units: units,
          key: key,
          syllable: note.syllable,
        );
        cursor = note.start + _unitsToSeconds(units, spb);
      }
      if (barEnd - cursor > spb / divisions) {
        _writeRest(buffer, _units(barEnd - cursor, spb), 0);
      } else if (inBar.isEmpty) {
        _writeRest(buffer, divisions * 4, 0);
      }
      buffer.writeln('    </measure>');
    }
    buffer.writeln('  </part>');
  }

  /// 把一段秒数换算成 divisions 单位（1 份 = 1/8 四分音符），按 32 分音符量化。
  static int _units(double seconds, double spb) {
    final beats = seconds / spb;
    final raw = beats * divisions;
    final q = (raw / 1).round(); // divisions 已是最小粒度
    return q.clamp(1, divisions * 4 * 8);
  }

  static double _unitsToSeconds(int units, double spb) =>
      units / divisions * spb;

  static int _dots(int units) {
    // 判断能否用附点表示：3/2 或 7/4 的整数倍。
    if (units % 12 == 0 && units ~/ 12 >= 1) return 0;
    if (units % 12 == 6) return 1;
    if (units % 12 == 9) return 2;
    return 0;
  }

  static (String, int) _typeOf(int units) {
    // units 以 1/8 四分音符为单位；一个四分音符 = 8。
    const table = <int, String>{
      32: 'whole',
      24: 'half',
      16: 'half',
      12: 'quarter',
      8: 'quarter',
      6: 'eighth',
      4: 'eighth',
      3: '16th',
      2: '16th',
      1: '32nd',
    };
    final type = table[units] ?? 'quarter';
    return (type, _dots(units));
  }

  static void _writeRest(StringBuffer buffer, int units, int staff) {
    var remaining = units;
    var first = true;
    while (remaining > 0) {
      final chunk = remaining > 32 ? 32 : remaining;
      remaining -= chunk;
      final (type, dots) = _typeOf(chunk);
      buffer.writeln('      <note>');
      if (!first) buffer.writeln('        <chord/>');
      buffer.writeln('        <rest/>');
      buffer.writeln('        <duration>$chunk</duration>');
      buffer.writeln('        <voice>1</voice>');
      buffer.writeln('        <type>$type</type>');
      for (var i = 0; i < dots; i++) {
        buffer.writeln('        <dot/>');
      }
      buffer.writeln('      </note>');
      first = false;
      if (chunk >= units) break;
    }
  }

  static void _writeNote(
    StringBuffer buffer, {
    required int midi,
    required int units,
    required _KeySig key,
    required String syllable,
  }) {
    var remaining = units;
    var tieStart = false;
    while (remaining > 0) {
      // 超过全音符就拆成多个用连线连接的全音符。
      final chunk = remaining > 32 ? 32 : remaining;
      remaining -= chunk;
      final (type, dots) = _typeOf(chunk);
      final pitch = key.spell(midi);
      buffer.writeln('      <note>');
      buffer.writeln('        <pitch>');
      buffer.writeln('          <step>${pitch.step}</step>');
      if (pitch.alter != 0) {
        buffer.writeln('          <alter>${pitch.alter}</alter>');
      }
      buffer.writeln('          <octave>${pitch.octave}</octave>');
      buffer.writeln('        </pitch>');
      buffer.writeln('        <duration>$chunk</duration>');
      if (tieStart) {
        buffer.writeln('        <tie type="stop"/><tie type="start"/>');
      } else if (remaining > 0) {
        buffer.writeln('        <tie type="start"/>');
      }
      buffer.writeln('        <voice>1</voice>');
      buffer.writeln('        <type>$type</type>');
      for (var i = 0; i < dots; i++) {
        buffer.writeln('        <dot/>');
      }
      if (tieStart || remaining > 0) {
        buffer.writeln('        <notations>');
        if (tieStart) buffer.writeln('          <tied type="stop"/>');
        if (remaining > 0) buffer.writeln('          <tied type="start"/>');
        buffer.writeln('        </notations>');
      }
      if (!tieStart && syllable.trim().isNotEmpty) {
        buffer.writeln('        <lyric number="1">');
        buffer.writeln('          <syllabic>single</syllabic>');
        buffer.writeln('          <text>${_esc(syllable.trim())}</text>');
        buffer.writeln('        </lyric>');
      }
      buffer.writeln('      </note>');
      tieStart = true;
    }
  }

  static String _harmonyBody(String name) {
    final parsed = _parseChord(name);
    if (parsed == null) return '        <kind>major</kind>\n';
    final (step, alter, kind) = parsed;
    final sb = StringBuffer();
    sb.writeln('        <root>');
    sb.writeln('          <root-step>$step</root-step>');
    if (alter != 0) sb.writeln('          <root-alter>$alter</root-alter>');
    sb.writeln('        </root>');
    sb.writeln('        <kind>$kind</kind>');
    return sb.toString();
  }

  static (String, int, String)? _parseChord(String raw) {
    final name = raw.trim();
    if (name.isEmpty) return null;
    final match = RegExp(r'^([A-G])([#b]?)(.*)$').firstMatch(name);
    if (match == null) return null;
    final step = match.group(1)!;
    final accidental = match.group(2) ?? '';
    var suffix = match.group(3) ?? '';
    // 去掉转位（G/B 里的 /B）
    final slash = suffix.indexOf('/');
    if (slash >= 0) suffix = suffix.substring(0, slash);
    var kind = 'major';
    if (suffix.startsWith('m') && !suffix.startsWith('maj')) {
      kind = 'minor';
    }
    if (suffix.contains('maj7')) {
      kind = 'major-seventh';
    } else if (suffix.contains('m7') || suffix.startsWith('m7')) {
      kind = 'minor-seventh';
    } else if (suffix.contains('7')) {
      kind = 'dominant';
    } else if (suffix.contains('sus4')) {
      kind = 'suspended-fourth';
    } else if (suffix.contains('sus2')) {
      kind = 'suspended-second';
    } else if (suffix.contains('dim')) {
      kind = 'diminished';
    } else if (suffix.contains('aug')) {
      kind = 'augmented';
    } else if (suffix.contains('6')) {
      kind = kind == 'minor' ? 'minor-sixth' : 'major-sixth';
    } else if (suffix.contains('9')) {
      kind = 'dominant-ninth';
    }
    final alter = accidental == '#' ? 1 : (accidental == 'b' ? -1 : 0);
    return (step, alter, kind);
  }

  static String _esc(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  /// 生成矢量 PDF（A4 纵向，自动分页）。
  ///
  /// 谱面绘制与屏幕完全共用 [ScorePrintLayout]，因此不存在「两套排版」的
  /// 漂移；输出的是路径与文字，不是位图。
  static Future<ScorePdfResult> vectorPdf(Song song, {String? title}) async {
    const pageW = 595.0; // A4 @72dpi
    const pageH = 842.0;
    const margin = 40.0;
    const headerH = 62.0;
    const footerH = 24.0;

    final layout = ScorePrintLayout.build(song, pageW - margin * 2);
    final ttf = await loadScoreFont();

    final doc = PdfDoc();
    final font = PdfEmbeddedFont(ttf)..resourceName = 'F1';
    font.reserveRef(doc);

    // 分页：首页要给标题让位。
    final firstCap = math.max(
      1,
      ((pageH - margin * 2 - headerH - footerH) / layout.rowStep).floor(),
    );
    final restCap = math.max(
      1,
      ((pageH - margin * 2 - footerH) / layout.rowStep).floor(),
    );
    final pages = <List<int>>[];
    var row = 0;
    while (row < layout.systems) {
      final cap = pages.isEmpty ? firstCap : restCap;
      final take = math.min(cap, layout.systems - row);
      pages.add(<int>[for (var i = 0; i < take; i++) row + i]);
      row += take;
    }
    if (pages.isEmpty) pages.add(const <int>[]);

    var missing = 0;
    final headTitle = (title ?? song.title).trim().isEmpty ? '未命名作品' : (title ?? song.title).trim();

    for (var p = 0; p < pages.length; p++) {
      final canvas = VectorCanvas(doc: doc, font: font, pageHeight: pageH);
      canvas.beginPage(width: pageW, height: pageH);

      var y = margin;
      if (p == 0) {
        missing += _misses(font, headTitle);
        canvas.text(headTitle, margin, margin + 18, 18, const Color(0xFF141720));
        final sub = '${song.key} · ${song.bpm} BPM · ${_mmss(song.durationSecs)}';
        missing += _misses(font, sub);
        canvas.text(sub, margin, margin + 36, 9.5, const Color(0xFF565C6B));
        final stamp = DateTime.now().toIso8601String().substring(0, 10);
        missing += _misses(font, stamp);
        canvas.text(stamp, pageW - margin - font.measureEm(stamp) * 9.5, margin + 36, 9.5, const Color(0xFF565C6B));
        final rule = Paint()
          ..color = const Color(0xFF9AA0AE)
          ..strokeWidth = 0.8;
        canvas.drawLine(Offset(margin, margin + 46), Offset(pageW - margin, margin + 46), rule);
        y += headerH;
      }

      for (final index in pages[p]) {
        canvas.save();
        canvas.translate(margin, y);
        layout.paintSystem(canvas, index);
        canvas.restore();
        y += layout.rowStep;
      }

      final footer = '声澜音乐 · 第 ${p + 1} / ${pages.length} 页';
      final footerY = pageH - margin + 6;
      missing += _misses(font, footer);
      canvas.text(footer, margin, footerY, 8, const Color(0xFF6B7280));
      canvas.text(
        '${song.key} · ${song.bpm} BPM',
        pageW - margin - font.measureEm('${song.key} · ${song.bpm} BPM') * 8,
        footerY,
        8,
        const Color(0xFF6B7280),
      );

      canvas.endPage();

      final content = doc.addStream(utf8.encode(canvas.content), dict: '');
      final pageObj = doc.reserve();
      doc.addPage(
        pageObj: pageObj,
        contentObj: content,
        width: pageW,
        height: pageH,
        resources: canvas.resources,
      );
    }

    font.write(doc);
    doc.setPages();

    final info = doc.reserve();
    doc.setObject(
      info,
      '<< /Title ${PdfDoc.textString(headTitle)} '
      '/Producer ${PdfDoc.textString('声澜音乐')} '
      '/Creator ${PdfDoc.textString('声澜音乐 v1.5')} '
      '/CreationDate (D:${_pdfDate()}) >>',
    );
    doc.setInfoRef(info);

    return ScorePdfResult(bytes: doc.build(), missingGlyphs: missing, pages: pages.length);
  }

  static int _misses(PdfEmbeddedFont font, String text) {
    var n = 0;
    for (final rune in text.runes) {
      if (!font.font.hasGlyph(rune)) n++;
    }
    return n;
  }

  static String _mmss(double seconds) {
    final total = seconds.round().clamp(0, 359999);
    final m = total ~/ 60;
    final s = total % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  static String _pdfDate() {
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${now.year}${two(now.month)}${two(now.day)}${two(now.hour)}${two(now.minute)}${two(now.second)}';
  }


}

class _Spelling {
  const _Spelling(this.step, this.alter, this.octave);

  final String step;
  final int alter;
  final int octave;
}

class _KeySig {
  _KeySig(this.fifths);

  final int fifths;

  static const List<String> _sharpNames = <String>[
    'C', 'C#', 'D', 'D#', 'E', 'F', 'F#', 'G', 'G#', 'A', 'A#', 'B',
  ];
  static const List<String> _flatNames = <String>[
    'C', 'Db', 'D', 'Eb', 'E', 'F', 'Gb', 'G', 'Ab', 'A', 'Bb', 'B',
  ];

  static const Map<String, int> _major = <String, int>{
    'C': 0, 'G': 1, 'D': 2, 'A': 3, 'E': 4, 'B': 5, 'F#': 6, 'C#': 7,
    'F': -1, 'Bb': -2, 'Eb': -3, 'Ab': -4, 'Db': -5, 'Gb': -6,
  };

  static const Map<String, int> _minor = <String, int>{
    'A': 0, 'E': 1, 'B': 2, 'F#': 3, 'C#': 4, 'G#': 5, 'D#': 6,
    'D': -1, 'G': -2, 'C': -3, 'F': -4, 'Bb': -5, 'Eb': -6,
  };

  factory _KeySig.parse(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return _KeySig(0);
    final minor = text.contains('小调') ||
        text.contains('minor') ||
        RegExp(r'^[A-G][#b]?m$').hasMatch(text.split(' ').first);
    final token = text.split(RegExp(r'[\s·]+')).first;
    final root = token.replaceAll(RegExp(r'[0-9]'), '').replaceAll('m', '');
    final table = minor ? _minor : _major;
    return _KeySig(table[root] ?? 0);
  }

  bool get usesSharps => fifths >= 0;

  /// 把 MIDI 音高写成五线谱需要的 step / alter / octave。
  _Spelling spell(int midi) {
    final pc = ((midi % 12) + 12) % 12;
    final name = usesSharps ? _sharpNames[pc] : _flatNames[pc];
    final step = name[0];
    final alter = name.length > 1 ? (name[1] == '#' ? 1 : -1) : 0;
    // 计算 octave：B#/Cb 这类极端写法不出现，直接按 C 起算。
    var octave = midi ~/ 12 - 1;
    if (pc == 11 && !usesSharps && name == 'Cb') octave += 1;
    if (pc == 0 && usesSharps && name == 'B#') octave -= 1;
    return _Spelling(step, alter, octave);
  }
}

/// 矢量 PDF 的产物：字节、分页数、字体未收录的字数。
class ScorePdfResult {
  const ScorePdfResult({
    required this.bytes,
    required this.pages,
    required this.missingGlyphs,
  });

  final Uint8List bytes;
  final int pages;

  /// 子集字体里没有的字形数量（>0 时 PDF 中会显示为占位方框）。
  final int missingGlyphs;
}
