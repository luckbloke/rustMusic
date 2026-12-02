import 'dart:convert';

import 'harmony_settings.dart';
import 'mix_settings.dart';

double _d(dynamic v) => (v as num?)?.toDouble() ?? 0;
int _i(dynamic v) => (v as num?)?.toInt() ?? 0;
String _s(dynamic v) => v as String? ?? '';

class ChordEvent {
  final String name;
  final String degree;
  final double start;
  final double end;
  final int bar;
  final String section;

  const ChordEvent({
    required this.name,
    required this.degree,
    required this.start,
    required this.end,
    required this.bar,
    required this.section,
  });

  factory ChordEvent.fromJson(Map<String, dynamic> json) => ChordEvent(
        name: _s(json['name']),
        degree: _s(json['degree']),
        start: _d(json['start']),
        end: _d(json['end']),
        bar: _i(json['bar']),
        section: _s(json['section']),
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        'degree': degree,
        'start': start,
        'end': end,
        'bar': bar,
        'section': section,
      };
}

class NoteEvent {
  final int midi;
  final double start;
  final double end;
  final String syllable;
  final String section;
  final double velocity;

  const NoteEvent({
    required this.midi,
    required this.start,
    required this.end,
    required this.syllable,
    required this.section,
    required this.velocity,
  });

  factory NoteEvent.fromJson(Map<String, dynamic> json) => NoteEvent(
        midi: _i(json['midi']),
        start: _d(json['start']),
        end: _d(json['end']),
        syllable: _s(json['syllable']),
        section: _s(json['section']),
        velocity: _d(json['velocity']),
      );

  Map<String, dynamic> toJson() => {
        'midi': midi,
        'start': start,
        'end': end,
        'syllable': syllable,
        'section': section,
        'velocity': velocity,
      };
}

class SectionInfo {
  final String name;
  final String kind;
  final double start;
  final double end;
  final int bars;

  const SectionInfo({
    required this.name,
    required this.kind,
    required this.start,
    required this.end,
    required this.bars,
  });

  factory SectionInfo.fromJson(Map<String, dynamic> json) => SectionInfo(
        name: _s(json['name']),
        kind: _s(json['kind']),
        start: _d(json['start']),
        end: _d(json['end']),
        bars: _i(json['bars']),
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        'kind': kind,
        'start': start,
        'end': end,
        'bars': bars,
      };
}

class LineTiming {
  final String text;
  final double start;
  final double end;
  final String section;

  const LineTiming({
    required this.text,
    required this.start,
    required this.end,
    required this.section,
  });

  factory LineTiming.fromJson(Map<String, dynamic> json) => LineTiming(
        text: _s(json['text']),
        start: _d(json['start']),
        end: _d(json['end']),
        section: _s(json['section']),
      );

  Map<String, dynamic> toJson() => {
        'text': text,
        'start': start,
        'end': end,
        'section': section,
      };
}

class Song {
  final String id;
  final String title;
  final String style;
  final String secondaryStyle;
  final double styleMix;
  final String mood;
  final String key;
  final String filePath;
  final String fileName;
  final String lyrics;
  final String engine;
  final String vocalEngine;
  final int bpm;
  final int seed;
  final int sampleRate;
  final int bitrateKbps;
  final int sizeBytes;
  final double durationSecs;
  final DateTime createdAt;
  final List<ChordEvent> chords;
  final List<SectionInfo> sections;
  final List<NoteEvent> melody;
  final List<LineTiming> timeline;
  final List<double> waveform;
  final MixSettings mix;
  final List<ChordEdit> chordEdits;
  final String voiceModel;
  final String voiceStatus;
  final String ttsStemDir;

  /// 自动分配出来的和声声部（与 [melody] 同结构，可画谱/导出）。
  final List<NoteEvent> harmony;

  /// 生效的和声设置。
  final HarmonySettings harmonySettings;

  /// 和声渲染状态（声部数 / 引擎 / 回退说明）。
  final String harmonyStatus;

  const Song({
    required this.id,
    required this.title,
    required this.style,
    this.secondaryStyle = '',
    this.styleMix = 0,
    required this.mood,
    required this.key,
    required this.filePath,
    required this.fileName,
    required this.lyrics,
    required this.engine,
    this.vocalEngine = 'synth',
    required this.bpm,
    required this.seed,
    required this.sampleRate,
    required this.bitrateKbps,
    required this.sizeBytes,
    required this.durationSecs,
    required this.createdAt,
    required this.chords,
    required this.sections,
    required this.melody,
    required this.timeline,
    required this.waveform,
    this.mix = const MixSettings(),
    this.chordEdits = const <ChordEdit>[],
    this.voiceModel = '',
    this.voiceStatus = '',
    this.ttsStemDir = '',
    this.harmony = const <NoteEvent>[],
    this.harmonySettings = const HarmonySettings(),
    this.harmonyStatus = '',
  });

  factory Song.fromNative(Map<String, dynamic> json, {DateTime? createdAt}) {
    final path = _s(json['path']);
    final when = createdAt ??
        DateTime.tryParse(_s(json['created_at'])) ??
        DateTime.now();
    return Song(
      id: path.isNotEmpty ? path : _s(json['file_name']),
      title: _s(json['title']),
      style: _s(json['style']),
      secondaryStyle: _s(json['secondary_style']),
      styleMix: _d(json['style_mix']),
      mood: _s(json['mood']),
      key: _s(json['key']),
      filePath: path,
      fileName: _s(json['file_name']),
      lyrics: _s(json['lyrics']),
      engine: _s(json['engine']),
      vocalEngine: _s(json['vocal_engine']).isEmpty
          ? 'synth'
          : _s(json['vocal_engine']),
      bpm: _i(json['bpm']),
      seed: _i(json['seed']),
      sampleRate: _i(json['sample_rate']),
      bitrateKbps: _i(json['bitrate_kbps']),
      sizeBytes: _i(json['size_bytes']),
      durationSecs: _d(json['duration_secs']),
      createdAt: when,
      chords: ((json['chords'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => ChordEvent.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      sections: ((json['sections'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => SectionInfo.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      melody: ((json['melody'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => NoteEvent.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      timeline: ((json['timeline'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => LineTiming.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      waveform: ((json['waveform'] as List?) ?? const [])
          .map((e) => _d(e))
          .toList(),
      mix: MixSettings.fromJson(
        json['mix'] is Map
            ? Map<String, dynamic>.from(json['mix'] as Map)
            : null,
      ),
      chordEdits: ((json['chord_edits'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => ChordEdit.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      voiceModel: _s(json['voice_model']),
      voiceStatus: _s(json['voice_status']),
      ttsStemDir: _s(json['tts_stem_dir']),
      harmony: ((json['harmony'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => NoteEvent.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      harmonySettings: HarmonySettings.fromJson(
        json['harmony_settings'] is Map
            ? Map<String, dynamic>.from(json['harmony_settings'] as Map)
            : null,
      ),
      harmonyStatus: _s(json['harmony_status']),
    );
  }

  Map<String, dynamic> toJson() => {
        'path': filePath,
        'file_name': fileName,
        'title': title,
        'style': style,
        'secondary_style': secondaryStyle,
        'style_mix': styleMix,
        'mood': mood,
        'key': key,
        'bpm': bpm,
        'seed': seed,
        'duration_secs': durationSecs,
        'sample_rate': sampleRate,
        'bitrate_kbps': bitrateKbps,
        'size_bytes': sizeBytes,
        'lyrics': lyrics,
        'engine': engine,
        'vocal_engine': vocalEngine,
        'created_at': createdAt.toIso8601String(),
        'chords': chords.map((e) => e.toJson()).toList(),
        'sections': sections.map((e) => e.toJson()).toList(),
        'melody': melody.map((e) => e.toJson()).toList(),
        'timeline': timeline.map((e) => e.toJson()).toList(),
        'waveform': waveform,
        'mix': mix.toJson(),
        'chord_edits': chordEdits.map((e) => e.toJson()).toList(),
        'voice_model': voiceModel,
        'voice_status': voiceStatus,
        'tts_stem_dir': ttsStemDir,
        'harmony': harmony.map((e) => e.toJson()).toList(),
        'harmony_settings': harmonySettings.toJson(),
        'harmony_status': harmonyStatus,
      };

  /// 还原成 Rust 编曲请求（用于 MIDI / 分轨导出与工程文件）。
  Map<String, dynamic> toComposeRequest({String outputDir = ''}) =>
      <String, dynamic>{
        'title': title,
        'lyrics': lyrics,
        'style': style,
        'secondary_style': secondaryStyle,
        'style_mix': styleMix,
        'mood': mood,
        'key': key,
        'bpm': bpm,
        'seed': seed,
        'output_dir': outputDir,
        'vocal': lyrics.trim().isNotEmpty,
        'vocal_engine': vocalEngine,
        'mix': mix.toJson(),
        'chord_edits': chordEdits.map((e) => e.toJson()).toList(),
        'voice_model': voiceModel,
        'harmony': harmonySettings.toJson(),
      };

  String get styleLabel {
    if (secondaryStyle.isEmpty || styleMix <= 0.02) return style;
    final mix = (styleMix * 100).round();
    return '$style×$secondaryStyle $mix%';
  }

  Song copyWith({
    String? filePath,
    String? fileName,
    String? lyrics,
    String? engine,
    String? vocalEngine,
    int? sizeBytes,
    double? durationSecs,
    DateTime? createdAt,
    MixSettings? mix,
    List<ChordEdit>? chordEdits,
    String? voiceModel,
    String? voiceStatus,
    String? ttsStemDir,
    List<NoteEvent>? melody,
    List<NoteEvent>? harmony,
    HarmonySettings? harmonySettings,
    String? harmonyStatus,
  }) =>
      Song(
        id: (filePath ?? this.filePath).isNotEmpty ? (filePath ?? this.filePath) : id,
        title: title,
        style: style,
        secondaryStyle: secondaryStyle,
        styleMix: styleMix,
        mood: mood,
        key: key,
        filePath: filePath ?? this.filePath,
        fileName: fileName ?? this.fileName,
        lyrics: lyrics ?? this.lyrics,
        engine: engine ?? this.engine,
        vocalEngine: vocalEngine ?? this.vocalEngine,
        bpm: bpm,
        seed: seed,
        sampleRate: sampleRate,
        bitrateKbps: bitrateKbps,
        sizeBytes: sizeBytes ?? this.sizeBytes,
        durationSecs: durationSecs ?? this.durationSecs,
        createdAt: createdAt ?? this.createdAt,
        chords: chords,
        sections: sections,
        melody: melody ?? this.melody,
        timeline: timeline,
        waveform: waveform,
        mix: mix ?? this.mix,
        chordEdits: chordEdits ?? this.chordEdits,
        voiceModel: voiceModel ?? this.voiceModel,
        voiceStatus: voiceStatus ?? this.voiceStatus,
        ttsStemDir: ttsStemDir ?? this.ttsStemDir,
        harmony: harmony ?? this.harmony,
        harmonySettings: harmonySettings ?? this.harmonySettings,
        harmonyStatus: harmonyStatus ?? this.harmonyStatus,
      );

  String toJsonString() => jsonEncode(toJson());

  int? lineIndexAt(double seconds) {
    for (var i = 0; i < timeline.length; i++) {
      final line = timeline[i];
      if (seconds >= line.start - 0.05 && seconds < line.end + 0.15) {
        return i;
      }
    }
    return null;
  }

  String get durationLabel {
    final total = durationSecs.round();
    final m = total ~/ 60;
    final s = total % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  String get sizeLabel {
    if (sizeBytes <= 0) return '';
    final mb = sizeBytes / 1024 / 1024;
    return '${mb.toStringAsFixed(1)} MB';
  }

  String get dateLabel {
    final d = createdAt;
    return '${d.year}.${d.month.toString().padLeft(2, '0')}.${d.day.toString().padLeft(2, '0')}';
  }
}

class LyricSection {
  final String name;
  final String kind;
  final List<String> lines;

  const LyricSection({
    required this.name,
    required this.kind,
    required this.lines,
  });

  factory LyricSection.fromJson(Map<String, dynamic> json) => LyricSection(
        name: _s(json['name']),
        kind: _s(json['kind']),
        lines: ((json['lines'] as List?) ?? const [])
            .map((e) => e.toString())
            .toList(),
      );
}

class LyricResult {
  final String title;
  final List<LyricSection> sections;
  final String fullText;
  final String rhyme;
  final int seed;
  final String engine;

  const LyricResult({
    required this.title,
    required this.sections,
    required this.fullText,
    required this.rhyme,
    required this.seed,
    required this.engine,
  });

  factory LyricResult.fromNative(Map<String, dynamic> json) => LyricResult(
        title: _s(json['title']),
        sections: ((json['sections'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => LyricSection.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        fullText: _s(json['full_text']),
        rhyme: _s(json['rhyme']),
        seed: _i(json['seed']),
        engine: _s(json['engine']),
      );
}
