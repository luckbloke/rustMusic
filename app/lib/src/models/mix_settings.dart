/// 工程级调音台参数，与 Rust `MixSettings` 一一对应。
class MixSettings {
  const MixSettings({
    this.drums = 1,
    this.bass = 1,
    this.chords = 1,
    this.lead = 1,
    this.vocal = 1,
    this.reverbSend = 1,
    this.delaySend = 1,
    this.masterGain = 1,
    this.width = 1,
  });

  final double drums;
  final double bass;
  final double chords;
  final double lead;
  final double vocal;
  final double reverbSend;
  final double delaySend;
  final double masterGain;
  final double width;

  static const MixSettings neutral = MixSettings();

  factory MixSettings.fromJson(Map<String, dynamic>? json) {
    if (json == null) return neutral;
    double read(String key) {
      final value = json[key];
      if (value is num) return value.toDouble().clamp(0, 2);
      return 1;
    }

    return MixSettings(
      drums: read('drums'),
      bass: read('bass'),
      chords: read('chords'),
      lead: read('lead'),
      vocal: read('vocal'),
      reverbSend: read('reverb_send'),
      delaySend: read('delay_send'),
      masterGain: read('master_gain'),
      width: (json['width'] as num?)?.toDouble().clamp(0, 1.8) ?? 1,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'drums': drums,
        'bass': bass,
        'chords': chords,
        'lead': lead,
        'vocal': vocal,
        'reverb_send': reverbSend,
        'delay_send': delaySend,
        'master_gain': masterGain,
        'width': width,
      };

  MixSettings copyWith({
    double? drums,
    double? bass,
    double? chords,
    double? lead,
    double? vocal,
    double? reverbSend,
    double? delaySend,
    double? masterGain,
    double? width,
  }) =>
      MixSettings(
        drums: drums ?? this.drums,
        bass: bass ?? this.bass,
        chords: chords ?? this.chords,
        lead: lead ?? this.lead,
        vocal: vocal ?? this.vocal,
        reverbSend: reverbSend ?? this.reverbSend,
        delaySend: delaySend ?? this.delaySend,
        masterGain: masterGain ?? this.masterGain,
        width: width ?? this.width,
      );

  bool get isNeutral =>
      drums == 1 &&
      bass == 1 &&
      chords == 1 &&
      lead == 1 &&
      vocal == 1 &&
      reverbSend == 1 &&
      delaySend == 1 &&
      masterGain == 1 &&
      width == 1;
}

/// 逐小节和弦覆盖。`bar` 从 0 开始（前奏也算），`name` 形如 `C`/`Am7`/`G/B`。
/// 一次和弦覆盖。
///
/// [beat] 是相对小节起点的偏移（单位：拍，0 表示整小节从第一拍开始）。
/// [beat] > 0 时原和弦会在该位置被切成两段，前半段保持原样。
class ChordEdit {
  const ChordEdit({required this.bar, required this.name, this.beat = 0});

  final int bar;
  final String name;
  final double beat;

  /// 展示用：`4 小节` 或 `4 小节 · 3 拍`。
  String get label {
    if (beat <= 0) return '第 ${bar + 1} 小节';
    return '第 ${bar + 1} 小节 · ${(beat + 1).toInt()} 拍';
  }

  factory ChordEdit.fromJson(Map<String, dynamic> json) => ChordEdit(
        bar: (json['bar'] as num?)?.toInt() ?? 0,
        name: (json['name'] ?? '').toString(),
        beat: (json['beat'] as num?)?.toDouble() ?? 0,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'bar': bar,
        'beat': beat,
        'name': name,
      };
}

/// 谱面拖拽改音高：把 `startBeat`（秒）处的旋律音改成 `midi`。
///
/// Rust 侧按「start_beat（拍）」匹配，容差 0.05 拍；Dart 侧存秒，
/// 发请求时按 BPM 换算成拍。
class MelodyEdit {
  const MelodyEdit({required this.startSecs, required this.midi});

  /// 音符起点（秒，与 `NoteEvent.start` 同基准）。
  final double startSecs;

  /// 拖拽后的 MIDI 音高。
  final int midi;

  /// 换算成 Rust ABI 用的拍位置。
  double beatAt(double spb) => spb <= 0 ? 0 : startSecs / spb;

  factory MelodyEdit.fromJson(Map<String, dynamic> json) => MelodyEdit(
        startSecs: (json['start_secs'] as num?)?.toDouble() ?? 0,
        midi: (json['midi'] as num?)?.toInt() ?? 60,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'start_secs': startSecs,
        'midi': midi,
      };
}
