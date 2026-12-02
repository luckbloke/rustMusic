import 'package:flutter_test/flutter_test.dart';
import 'package:shenglan_music/src/models/harmony_settings.dart';
import 'package:shenglan_music/src/models/mix_settings.dart';
import 'package:shenglan_music/src/models/project.dart';
import 'package:shenglan_music/src/models/song.dart';
import 'package:shenglan_music/src/models/tts_prosody.dart';

import 'package:shenglan_music/src/services/score_export_service.dart';
import 'package:shenglan_music/src/theme/app_theme.dart';
import 'package:shenglan_music/src/widgets/score_view.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Song.fromNative 能解析原生引擎返回的数据', () {
    final song = Song.fromNative(<String, dynamic>{
      'path': r'C:\songs\夏夜入梦_1.mp3',
      'file_name': '夏夜入梦_1.mp3',
      'title': '夏夜入梦',
      'style': '流行',
      'mood': '温柔',
      'key': 'C',
      'bpm': 92,
      'seed': 20261130,
      'duration_secs': 186.88,
      'sample_rate': 44100,
      'bitrate_kbps': 192,
      'size_bytes': 4478549,
      'lyrics': '[主歌]\n晚风吹过天台',
      'engine': 'shenglan-rust-dsp-v1',
      'chords': <Map<String, dynamic>>[
        <String, dynamic>{
          'name': 'C',
          'degree': 'I',
          'start': 0.0,
          'end': 2.6,
          'bar': 0,
          'section': '主歌',
        },
      ],
      'sections': <Map<String, dynamic>>[
        <String, dynamic>{
          'name': '主歌',
          'kind': 'verse',
          'start': 0.0,
          'end': 26.0,
          'bars': 8,
        },
      ],
      'melody': <Map<String, dynamic>>[
        <String, dynamic>{
          'midi': 64,
          'start': 1.0,
          'end': 1.5,
          'syllable': '晚',
          'section': '主歌',
          'velocity': 0.8,
        },
      ],
      'timeline': <Map<String, dynamic>>[
        <String, dynamic>{
          'text': '晚风吹过天台',
          'start': 1.0,
          'end': 5.0,
          'section': '主歌',
        },
      ],
      'waveform': <double>[0.2, 0.6, 0.9],
    });

    expect(song.title, '夏夜入梦');
    expect(song.bpm, 92);
    expect(song.durationLabel, '3:07');
    expect(song.chords.single.name, 'C');
    expect(song.sections.single.bars, 8);
    expect(song.melody.single.midi, 64);
    expect(song.timeline.single.text, '晚风吹过天台');
    expect(song.waveform.length, 3);
    expect(song.lineIndexAt(2.0), 0);
    expect(song.lineIndexAt(30.0), isNull);
  });

  test('歌词结构与 JSON 往返保持稳定', () {
    final lyric = LyricResult.fromNative(<String, dynamic>{
      'title': '夏夜入梦',
      'sections': <Map<String, dynamic>>[
        <String, dynamic>{
          'name': '副歌',
          'kind': 'chorus',
          'lines': <String>['星光落在你眼里'],
        },
      ],
      'full_text': '[副歌]\n星光落在你眼里',
      'rhyme': 'i',
      'seed': 7,
      'engine': 'local',
    });
    expect(lyric.sections.single.kind, 'chorus');
    expect(lyric.fullText.contains('星光'), isTrue);
  });

  test('工程混音与和弦编辑参数往返', () {
    expect(const MixSettings().isNeutral, isTrue);
    final song = Song.fromNative(<String, dynamic>{
      'path': '/tmp/a.mp3',
      'title': '夏夜入梦',
      'style': '流行',
      'mood': '温柔',
      'key': 'C',
      'bpm': 92,
      'seed': 7,
      'engine': 'shenglan-rust-dsp-v4',
      'mix': <String, dynamic>{
        'drums': 0.9,
        'bass': 1.0,
        'chords': 1.1,
        'lead': 0.95,
        'vocal': 1.2,
        'reverb_send': 1.3,
        'delay_send': 0.8,
        'master_gain': 0.98,
        'width': 1.15,
      },
      'chord_edits': <Map<String, dynamic>>[
        <String, dynamic>{'bar': 4, 'name': 'Am7'},
      ],
      'voice_model': '暖色女声',
    });
    expect(song.mix.reverbSend, 1.3);
    expect(song.mix.delaySend, 0.8);
    expect(song.chordEdits.single.bar, 4);
    expect(song.voiceModel, '暖色女声');

    final request = song.toComposeRequest(outputDir: '/tmp');
    final project = ProjectFile.fromJson('/tmp/p.json', <String, dynamic>{
      'title': song.title,
      'request': request,
    });
    expect(project.mix.vocal, 1.2);
    expect(project.mix.width, 1.15);
    expect(project.chordEdits.single.name, 'Am7');
    expect(project.voiceModel, '暖色女声');
    expect(project.encode(app: '声澜音乐').contains('"version": 2'), isTrue);
  });

  test('乐谱导出 MusicXML 与矢量 PDF 结构正确', () async {
    final song = Song(
      id: 's1',
      title: '谱面 & 导出',
      style: '流行',
      mood: '温柔',
      key: 'D 大调',
      filePath: '/tmp/a.mp3',
      fileName: 'a.mp3',
      lyrics: '',
      engine: 'shenglan-rust-dsp-v4',
      bpm: 120,
      seed: 5,
      sampleRate: 32000,
      bitrateKbps: 128,
      sizeBytes: 0,
      durationSecs: 4,
      createdAt: DateTime(2026, 1, 1),
      chords: const <ChordEvent>[
        ChordEvent(name: 'D', degree: 'I', start: 0, end: 1, bar: 0, section: '前奏'),
        ChordEvent(name: 'Bm7', degree: 'vi7', start: 1, end: 2, bar: 0, section: '前奏'),
      ],
      sections: const <SectionInfo>[],
      melody: const <NoteEvent>[
        NoteEvent(midi: 62, start: 0, end: 0.5, syllable: '晚', section: '前奏', velocity: 0.8),
        NoteEvent(midi: 66, start: 0.5, end: 1.0, syllable: '风', section: '前奏', velocity: 0.8),
        NoteEvent(midi: 69, start: 1.0, end: 2.0, syllable: '吹', section: '前奏', velocity: 0.8),
      ],
      timeline: const <LineTiming>[],
      waveform: const <double>[],
      mix: const MixSettings(),
      chordEdits: const <ChordEdit>[],
      // 和声声部：MusicXML 要多一个声部，PDF 要多画几个符头。
      harmony: const <NoteEvent>[
        NoteEvent(midi: 59, start: 0, end: 0.5, syllable: '晚', section: '前奏', velocity: 0.6),
        NoteEvent(midi: 62, start: 0.5, end: 1.0, syllable: '风', section: '前奏', velocity: 0.6),
      ],
      harmonySettings: const HarmonySettings(),
    );

    final xml = ScoreExportService.musicXml(song);
    expect(xml, contains('<score-partwise version="3.1">'));
    expect(xml, contains('<fifths>2</fifths>')); // D 大调两个升号
    expect(xml, contains('<step>F</step>'));
    expect(xml, contains('<alter>1</alter>')); // F#
    expect(xml, contains('<lyric number="1">'));
    expect(xml, contains('谱面 &amp; 导出')); // 转义
    expect(xml, contains('<harmony>'));
    expect(xml, contains('<kind>minor-seventh</kind>'));
    expect(xml, contains('<offset>16</offset>')); // 第 2 拍 = 2*8
    expect(xml.trimRight().endsWith('</score-partwise>'), isTrue);
    // 多声部：主旋律 + 和声两个声部，和弦标记只写一遍。
    expect(xml, contains('<part-name>Harmony</part-name>'));
    expect(xml, contains('<part id="P2">'));
    // 两个和弦各一个 <harmony>，和声声部不应再重复写一遍。
    expect('<harmony>'.allMatches(xml).length, song.chords.length);

    // 矢量 PDF：嵌入子集字体（Type0/CIDFontType2 + FontFile2），不是位图。
    final result = await ScoreExportService.vectorPdf(song, title: '谱面 & 导出');
    final pdf = result.bytes;
    final text = String.fromCharCodes(pdf);
    expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
    expect(text, contains('/Subtype /Type0'));
    expect(text, contains('/Subtype /CIDFontType2'));
    expect(text, contains('/FontFile2'));
    expect(text, contains('/Encoding /Identity-H'));
    expect(text, contains('/Type /Page'));
    expect(text, isNot(contains('/Subtype /Image')));
    expect(result.pages, greaterThanOrEqualTo(1));
    expect(result.missingGlyphs, 0);
    expect(String.fromCharCodes(pdf.skip(pdf.length - 6)), contains('EOF'));
    expect(pdf.length, greaterThan(2000));
  });

  test('多声部与朗读韵律的 ABI 字段能双向解析', () {
    // Rust `HarmonySettings` 的序列化结果（key 必须是 snake_case）。
    final harmony = HarmonySettings.fromJson(<String, dynamic>{
      'mode': 'sixth',
      'direction': 'above',
      'chorus_only': false,
      'gain': 0.72,
      'engine': 'instrument',
      'voices': 2,
    });
    expect(harmony.mode, 'sixth');
    expect(harmony.direction, 'above');
    expect(harmony.chorusOnly, isFalse);
    expect(harmony.gain, closeTo(0.72, 1e-6));
    expect(harmony.engine, 'instrument');
    expect(harmony.voices, 2);
    expect(harmony.summary, contains('六度上方'));
    // 往返一次不应丢字段。
    final again = HarmonySettings.fromJson(harmony.toJson());
    expect(again, harmony);
    expect(const HarmonySettings(mode: 'off').enabled, isFalse);

    final prosody = TtsProsodySettings.fromJson(<String, dynamic>{
      'enabled': true,
      'comma_ms': 220,
      'sentence_ms': 420,
      'max_pause_ms': 800,
      'energy_tone': true,
      'instructions': true,
      'base_rate': 1.05,
      'base_pitch': 0.98,
    });
    expect(prosody.enabled, isTrue);
    expect(prosody.commaMs, 220);
    expect(prosody.summary, contains('逗号 220ms'));
    expect(TtsProsodySettings.fromJson(prosody.toJson()).commaMs, 220);

    // Rust `mn_tts_plan` 的返回结构。
    final plan = TtsProsodyPlan.fromJson(<String, dynamic>{
      'segments': <Map<String, dynamic>>[
        <String, dynamic>{
          'line': 0,
          'index': 0,
          'text': '晚风吹过天台，',
          'start': 4.0,
          'end': 6.4,
          'speed': 1.08,
          'pitch': 1.01,
          'pause_after_ms': 180,
          'section': '副歌',
          'energy': 0.92,
          'instruction': '用温柔口气朗读',
        },
        <String, dynamic>{
          'line': 0,
          'index': 1,
          'text': '星光落进口袋',
          'start': 6.58,
          'end': 8.0,
          'speed': 1.08,
          'pitch': 1.0,
          'pause_after_ms': 0,
          'section': '副歌',
          'energy': 0.92,
          'instruction': '用温柔口气朗读',
        },
      ],
      'pauses': 1,
      'total_pause_ms': 180,
    });
    expect(plan.phrases, hasLength(2));
    expect(plan.pauses, 1);
    expect(plan.summary, contains('2 句短语'));
    expect(plan.phrases[0].instruction, contains('温柔'));
    expect(plan.phrases[1].pauseAfterMs, 0);
    // 短语窗口不能互相重叠，中间至少留出停顿。
    expect(
      plan.phrases[1].start - plan.phrases[0].end,
      closeTo(0.18, 0.001),
    );
  });

  test('时间格式化', () {
    expect(formatClock(0), '0:00');
    expect(formatClock(65.4), '1:05');
    expect(formatClock(double.nan), '0:00');
  });

  test('乐谱调号解析', () {
    expect(describeKeySignature('C 大调'), '无升降号');
    expect(describeKeySignature('D 大调'), '2 个升号');
    expect(describeKeySignature('F 大调'), '1 个降号');
    expect(describeKeySignature('A 小调'), '无升降号');
    expect(describeKeySignature('F# 小调'), '3 个升号');
    expect(describeKeySignature(''), '无升降号');
  });
}
