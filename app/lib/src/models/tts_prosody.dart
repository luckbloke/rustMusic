/// 朗读韵律设置：按标点分句、按段落能量调语速与语调。
class TtsProsodySettings {
  const TtsProsodySettings({
    this.enabled = false,
    this.commaMs = 180,
    this.sentenceMs = 340,
    this.maxPauseMs = 700,
    this.energyTone = true,
    this.instructions = false,
    this.emotionRate = 1.0,
    this.emotionPitch = 1.0,
  });

  /// 是否启用「按标点分句 + 停顿」。
  final bool enabled;

  /// 逗号类停顿（毫秒）。
  final int commaMs;

  /// 句末停顿（毫秒）。
  final int sentenceMs;

  /// 单次停顿上限。
  final int maxPauseMs;

  /// 按段落能量调语速/音高（副歌更快更高）。
  final bool energyTone;

  /// 给云端 TTS 发 `instructions`（需要支持该字段的模型，如 gpt-4o-mini-tts）。
  final bool instructions;

  /// 基准语速 / 音高（设备语音与云端都生效）。
  final double emotionRate;
  final double emotionPitch;

  TtsProsodySettings copyWith({
    bool? enabled,
    int? commaMs,
    int? sentenceMs,
    int? maxPauseMs,
    bool? energyTone,
    bool? instructions,
    double? emotionRate,
    double? emotionPitch,
  }) =>
      TtsProsodySettings(
        enabled: enabled ?? this.enabled,
        commaMs: commaMs ?? this.commaMs,
        sentenceMs: sentenceMs ?? this.sentenceMs,
        maxPauseMs: maxPauseMs ?? this.maxPauseMs,
        energyTone: energyTone ?? this.energyTone,
        instructions: instructions ?? this.instructions,
        emotionRate: emotionRate ?? this.emotionRate,
        emotionPitch: emotionPitch ?? this.emotionPitch,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'enabled': enabled,
        'comma_ms': commaMs,
        'sentence_ms': sentenceMs,
        'max_pause_ms': maxPauseMs,
        'energy_tone': energyTone,
        'instructions': instructions,
        'base_rate': emotionRate,
        'base_pitch': emotionPitch,
      };

  factory TtsProsodySettings.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const TtsProsodySettings();
    return TtsProsodySettings(
      enabled: json['enabled'] == true,
      commaMs: ((json['comma_ms'] as num?)?.toInt() ?? 180).clamp(0, 1200),
      sentenceMs: ((json['sentence_ms'] as num?)?.toInt() ?? 340).clamp(0, 1600),
      maxPauseMs: ((json['max_pause_ms'] as num?)?.toInt() ?? 700).clamp(60, 2000),
      energyTone: json['energy_tone'] != false,
      instructions: json['instructions'] == true,
      emotionRate:
          ((json['base_rate'] as num?)?.toDouble() ?? 1.0).clamp(0.5, 2.0),
      emotionPitch:
          ((json['base_pitch'] as num?)?.toDouble() ?? 1.0).clamp(0.5, 2.0),
    );
  }

  String get summary {
    if (!enabled) return '关闭';
    final parts = <String>[
      '逗号 ${commaMs}ms',
      '句末 ${sentenceMs}ms',
      if (energyTone) '能量语调',
      if (instructions) '情感指令',
    ];
    return parts.join(' · ');
  }
}

/// 一个短语：占有 [start, end] 的窗口，合成 [text]。
class TtsPhrase {
  const TtsPhrase({
    required this.line,
    required this.index,
    required this.text,
    required this.start,
    required this.end,
    required this.speed,
    required this.pitch,
    required this.pauseAfterMs,
    required this.section,
    required this.energy,
    required this.instruction,
  });

  final int line;
  final int index;
  final String text;
  final double start;
  final double end;
  final double speed;
  final double pitch;
  final int pauseAfterMs;
  final String section;
  final double energy;
  final String instruction;

  factory TtsPhrase.fromJson(Map<String, dynamic> json) => TtsPhrase(
        line: (json['line'] as num?)?.toInt() ?? 0,
        index: (json['index'] as num?)?.toInt() ?? 0,
        text: (json['text'] ?? '').toString(),
        start: (json['start'] as num?)?.toDouble() ?? 0,
        end: (json['end'] as num?)?.toDouble() ?? 0,
        speed: (json['speed'] as num?)?.toDouble() ?? 1.0,
        pitch: (json['pitch'] as num?)?.toDouble() ?? 1.0,
        pauseAfterMs: (json['pause_after_ms'] as num?)?.toInt() ?? 0,
        section: (json['section'] ?? '').toString(),
        energy: (json['energy'] as num?)?.toDouble() ?? 0.5,
        instruction: (json['instruction'] ?? '').toString(),
      );
}

/// 把一行的短语序列编译成 SSML（设备 TTS 用）。
///
/// 短语间的停顿用 `<break>` 写进音频本体、逐短语的语速音高用 `<prosody>`，
/// 比旧「窗口留白」更自然：停顿是引擎自己休止出来的，而不是拼轨时的死气口。
/// 引擎不支持 SSML 时会整段拒掉 —— 调用方要先用 [_ssmlLikelySupported] 判一下。
String buildLineSsml(List<TtsPhrase> phrases) {
  final buf = StringBuffer('<speak>');
  for (final ph in phrases) {
    final rate = (ph.speed * 100).round().clamp(50, 200);
    final pct = ((ph.pitch - 1) * 100).round();
    final pitchAttr = pct == 0 ? '' : ' pitch="${pct > 0 ? '+' : ''}$pct%"';
    buf.write(
      '<prosody rate="$rate%"$pitchAttr>${_escapeSsml(ph.text)}</prosody>',
    );
    if (ph.pauseAfterMs > 0) {
      buf.write('<break time="${ph.pauseAfterMs.clamp(40, 2000)}ms"/>');
    }
  }
  buf.write('</speak>');
  return buf.toString();
}

/// 已知对 SSML 支持较好的系统 TTS 引擎包名（小写匹配）。
/// 没在这个名单里的引擎按「不支持」处理，继续走逐短语 + 窗口留白。
const List<String> _ssmlFriendlyEngines = <String>[
  'com.google.android.tts',
  'com.google.android.tts.ondevice',
];

/// 引擎包名是否大概率支持 SSML。
bool ssmlLikelySupported(String enginePackage) {
  final e = enginePackage.trim().toLowerCase();
  if (e.isEmpty) return false;
  return _ssmlFriendlyEngines.any((String k) => e.startsWith(k));
}

String _escapeSsml(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;');

/// `mn_tts_plan` 的结果。
class TtsProsodyPlan {
  const TtsProsodyPlan({
    required this.phrases,
    required this.pauses,
    required this.totalPauseMs,
  });

  final List<TtsPhrase> phrases;
  final int pauses;
  final int totalPauseMs;

  bool get isEmpty => phrases.isEmpty;

  String get summary =>
      '${phrases.length} 句短语 · $pauses 处停顿 · '
      '${(totalPauseMs / 1000).toStringAsFixed(1)}s';

  factory TtsProsodyPlan.fromJson(Map<String, dynamic> json) => TtsProsodyPlan(
        phrases: ((json['segments'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => TtsPhrase.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        pauses: (json['pauses'] as num?)?.toInt() ?? 0,
        totalPauseMs: (json['total_pause_ms'] as num?)?.toInt() ?? 0,
      );
}
