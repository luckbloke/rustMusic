/// 多声部设置：主旋律 + 自动和声。
///
/// 和声不是固定的「降三度」：Rust 侧会按每个旋律音所在的和弦，
/// 把调内三度/六度吸附到和弦音上，再做级进优先的声部进行。
/// 进阶特性：四声部叠置、经过音、延留音、跟随和弦节奏切分。
class HarmonySettings {
  const HarmonySettings({
    this.mode = 'third',
    this.direction = 'below',
    this.chorusOnly = true,
    this.gain = 0.55,
    this.engine = 'voice',
    this.voices = 1,
    this.passing = false,
    this.suspension = false,
    this.rhythm = 'melody',
  });

  /// `off` 关闭 / `third` 三度叠置 / `sixth` 六度 / `octave` 八度齐唱。
  final String mode;

  /// `below` 在旋律下方 / `above` 上方。
  final String direction;

  /// 只在副歌加入。
  final bool chorusOnly;

  /// 和声声部音量（相对主旋律）。
  final double gain;

  /// `voice` 同一个人声引擎演唱 / `instrument` 交给 lead 音色。
  final String engine;

  /// 声部数 1..4（三度模式 = 三度/五度/八度/十度 叠置）。
  final int voices;

  /// 经过音：相距三度的两个和声长音之间插入级进经过音。
  final bool passing;

  /// 延留音：换和弦时先保持上一颗和声音，再解决到新和弦音。
  final bool suspension;

  /// `melody` 跟旋律 / `chord` 跟随和弦变化切分换音。
  final String rhythm;

  bool get enabled => mode != 'off';

  String get modeLabel {
    switch (mode) {
      case 'off':
        return '关闭';
      case 'sixth':
        return '六度';
      case 'octave':
        return '八度';
      default:
        return '三度';
    }
  }

  String get directionLabel => direction == 'above' ? '上方' : '下方';

  String get engineLabel => engine == 'instrument' ? '器乐声部' : '人声演唱';

  /// 「三度下方 · 4 声部 · 仅副歌」这类短描述。
  String get summary {
    if (!enabled) return '关闭';
    final parts = <String>[
      '$modeLabel$directionLabel',
      if (voices > 1) '$voices 声部',
      if (passing) '经过音',
      if (suspension) '延留音',
      if (rhythm == 'chord') '跟和弦切分',
      if (chorusOnly) '仅副歌',
      engineLabel,
    ];
    return parts.join(' · ');
  }

  HarmonySettings copyWith({
    String? mode,
    String? direction,
    bool? chorusOnly,
    double? gain,
    String? engine,
    int? voices,
    bool? passing,
    bool? suspension,
    String? rhythm,
  }) =>
      HarmonySettings(
        mode: mode ?? this.mode,
        direction: direction ?? this.direction,
        chorusOnly: chorusOnly ?? this.chorusOnly,
        gain: gain ?? this.gain,
        engine: engine ?? this.engine,
        voices: voices ?? this.voices,
        passing: passing ?? this.passing,
        suspension: suspension ?? this.suspension,
        rhythm: rhythm ?? this.rhythm,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'mode': mode,
        'direction': direction,
        'chorus_only': chorusOnly,
        'gain': gain,
        'engine': engine,
        'voices': voices,
        'passing': passing,
        'suspension': suspension,
        'rhythm': rhythm,
      };

  factory HarmonySettings.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const HarmonySettings();
    final mode = (json['mode'] ?? 'third').toString();
    final gain = (json['gain'] as num?)?.toDouble() ?? 0.55;
    final rhythm = (json['rhythm'] ?? 'melody').toString();
    return HarmonySettings(
      mode: const <String>['off', 'third', 'sixth', 'octave'].contains(mode)
          ? mode
          : 'third',
      direction: (json['direction'] ?? 'below').toString() == 'above'
          ? 'above'
          : 'below',
      chorusOnly: json['chorus_only'] != false,
      gain: gain.clamp(0.0, 1.5).toDouble(),
      engine: (json['engine'] ?? 'voice').toString() == 'instrument'
          ? 'instrument'
          : 'voice',
      voices: ((json['voices'] as num?)?.toInt() ?? 1).clamp(1, 4),
      passing: json['passing'] == true,
      suspension: json['suspension'] == true,
      rhythm: rhythm == 'chord' ? 'chord' : 'melody',
    );
  }

  @override
  bool operator ==(Object other) =>
      other is HarmonySettings &&
      other.mode == mode &&
      other.direction == direction &&
      other.chorusOnly == chorusOnly &&
      (other.gain - gain).abs() < 0.001 &&
      other.engine == engine &&
      other.voices == voices &&
      other.passing == passing &&
      other.suspension == suspension &&
      other.rhythm == rhythm;

  @override
  int get hashCode => Object.hash(mode, direction, chorusOnly, gain.round(),
      engine, voices, passing, suspension, rhythm);
}
