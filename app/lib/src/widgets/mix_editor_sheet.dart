import 'package:material_ui/material_ui.dart';

import '../models/harmony_settings.dart';
import '../models/mix_settings.dart';
import '../models/song.dart';
import '../theme/app_theme.dart';

/// 调音台 + 逐小节和弦编辑的返回结果。
class MixEditResult {
  const MixEditResult({
    required this.mix,
    required this.edits,
    required this.harmony,
  });

  final MixSettings mix;
  final List<ChordEdit> edits;
  final HarmonySettings harmony;
}

Future<MixEditResult?> showMixEditor(
  BuildContext context, {
  required Song song,
  required MixSettings mix,
  required List<ChordEdit> edits,
  HarmonySettings harmony = const HarmonySettings(),
}) {
  return showModalBottomSheet<MixEditResult>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF12152A),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
    ),
    builder: (BuildContext context) => _MixEditorSheet(
      song: song,
      mix: mix,
      edits: edits,
      harmony: harmony,
    ),
  );
}

class _MixEditorSheet extends StatefulWidget {
  const _MixEditorSheet({
    required this.song,
    required this.mix,
    required this.edits,
    required this.harmony,
  });

  final Song song;
  final MixSettings mix;
  final List<ChordEdit> edits;
  final HarmonySettings harmony;

  @override
  State<_MixEditorSheet> createState() => _MixEditorSheetState();
}

class _MixEditorSheetState extends State<_MixEditorSheet> {
  late MixSettings _mix;
  late HarmonySettings _harmony;
  late final Map<int, TextEditingController> _chords;

  /// 小节 → 覆盖起点（拍，0 表示小节第一拍）。
  late final Map<int, int> _beats;
  bool _resetEdits = false;

  @override
  void initState() {
    super.initState();
    _mix = widget.mix;
    _harmony = widget.harmony;
    final edited = <int, ChordEdit>{
      for (final edit in widget.edits) edit.bar: edit,
    };
    _chords = <int, TextEditingController>{};
    _beats = <int, int>{};
    for (final chord in widget.song.chords) {
      final bar = chord.bar;
      _chords.putIfAbsent(
        bar,
        () => TextEditingController(text: edited[bar]?.name ?? chord.name),
      );
      _beats.putIfAbsent(bar, () => (edited[bar]?.beat ?? 0).round().clamp(0, 3));
    }
  }

  @override
  void dispose() {
    for (final controller in _chords.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _apply() {
    final edits = <ChordEdit>[];
    if (!_resetEdits) {
      final original = <int, String>{
        for (final chord in widget.song.chords) chord.bar: chord.name,
      };
      for (final entry in _chords.entries) {
        final text = entry.value.text.trim();
        if (text.isEmpty) continue;
        final beat = (_beats[entry.key] ?? 0).clamp(0, 3);
        if (text != original[entry.key] || beat > 0) {
          edits.add(
            ChordEdit(bar: entry.key, beat: beat.toDouble(), name: text),
          );
        }
      }
    }
    Navigator.of(context).pop(
      MixEditResult(mix: _mix, edits: edits, harmony: _harmony),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sections = <String, List<ChordEvent>>{};
    for (final chord in widget.song.chords) {
      sections.putIfAbsent(chord.section, () => <ChordEvent>[]).add(chord);
    }
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.92,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const SizedBox(height: 10),
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
              child: Row(
                children: <Widget>[
                  const Expanded(
                    child: Text(
                      '调音台与和弦',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      setState(() => _mix = const MixSettings());
                    },
                    child: const Text('复位推子'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                children: <Widget>[
                  Text(
                    '《${widget.song.title}》· 重新渲染会生成一个新版本，原作品保留。',
                    style: const TextStyle(
                      fontSize: 10.5,
                      height: 1.6,
                      color: AppColors.faint,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _groupTitle('轨道音量'),
                  _slider('鼓组', _mix.drums,
                      (double v) => setState(() => _mix = _mix.copyWith(drums: v))),
                  _slider('贝斯', _mix.bass,
                      (double v) => setState(() => _mix = _mix.copyWith(bass: v))),
                  _slider('和弦铺底', _mix.chords,
                      (double v) => setState(() => _mix = _mix.copyWith(chords: v))),
                  _slider('主奏', _mix.lead,
                      (double v) => setState(() => _mix = _mix.copyWith(lead: v))),
                  _slider('人声', _mix.vocal,
                      (double v) => setState(() => _mix = _mix.copyWith(vocal: v))),
                  const SizedBox(height: 8),
                  _groupTitle('发送与总线'),
                  _slider('混响发送', _mix.reverbSend,
                      (double v) =>
                          setState(() => _mix = _mix.copyWith(reverbSend: v))),
                  _slider('延迟发送', _mix.delaySend,
                      (double v) =>
                          setState(() => _mix = _mix.copyWith(delaySend: v))),
                  _slider('总线增益', _mix.masterGain,
                      (double v) =>
                          setState(() => _mix = _mix.copyWith(masterGain: v))),
                  _slider('立体声宽度', _mix.width,
                      (double v) => setState(() => _mix = _mix.copyWith(width: v)),
                      min: 0, max: 1.8),
                  const SizedBox(height: 14),
                  Row(
                    children: <Widget>[
                      _groupTitle('副旋律 / 和声'),
                      const Spacer(),
                      Text(
                        _harmony.summary,
                        style: const TextStyle(
                          fontSize: 10.5,
                          color: AppColors.faint,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: <Widget>[
                      for (final entry in <List<String>>[
                        <String>['off', '关闭'],
                        <String>['third', '三度'],
                        <String>['sixth', '六度'],
                        <String>['octave', '八度'],
                      ])
                        _choice(
                          entry[1],
                          selected: _harmony.mode == entry[0],
                          onTap: () => setState(() {
                            _harmony = _harmony.copyWith(mode: entry[0]);
                          }),
                        ),
                      for (final entry in <List<String>>[
                        <String>['below', '下方'],
                        <String>['above', '上方'],
                      ])
                        _choice(
                          entry[1],
                          selected: _harmony.direction == entry[0],
                          onTap: () => setState(() {
                            _harmony = _harmony.copyWith(direction: entry[0]);
                          }),
                        ),
                      for (final n in <int>[1, 2, 3, 4])
                        _choice(
                          '$n 声部',
                          selected: _harmony.voices == n,
                          onTap: () => setState(() {
                            _harmony = _harmony.copyWith(voices: n);
                          }),
                        ),
                      for (final entry in <List<String>>[
                        <String>['melody', '跟旋律'],
                        <String>['chord', '跟和弦'],
                      ])
                        _choice(
                          entry[1],
                          selected: _harmony.rhythm == entry[0],
                          onTap: () => setState(() {
                            _harmony = _harmony.copyWith(rhythm: entry[0]);
                          }),
                        ),
                      for (final entry in <List<String>>[
                        <String>['voice', '人声唱'],
                        <String>['instrument', '器乐'],
                      ])
                        _choice(
                          entry[1],
                          selected: _harmony.engine == entry[0],
                          onTap: () => setState(() {
                            _harmony = _harmony.copyWith(engine: entry[0]);
                          }),
                        ),
                    ],
                  ),
                  if (_harmony.enabled) ...<Widget>[
                    const SizedBox(height: 6),
                    Row(
                      children: <Widget>[
                        const Expanded(
                          child: Text(
                            '只在副歌加入和声',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: AppColors.muted,
                            ),
                          ),
                        ),
                        Switch.adaptive(
                          value: _harmony.chorusOnly,
                          activeTrackColor: AppColors.violet,
                          onChanged: (bool value) => setState(() {
                            _harmony = _harmony.copyWith(chorusOnly: value);
                          }),
                        ),
                      ],
                    ),
                    Row(
                      children: <Widget>[
                        const Expanded(
                          child: Text(
                            '经过音（三度间插级进音）',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: AppColors.muted,
                            ),
                          ),
                        ),
                        Switch.adaptive(
                          value: _harmony.passing,
                          activeTrackColor: AppColors.violet,
                          onChanged: (bool value) => setState(() {
                            _harmony = _harmony.copyWith(passing: value);
                          }),
                        ),
                      ],
                    ),
                    Row(
                      children: <Widget>[
                        const Expanded(
                          child: Text(
                            '延留音（换和弦先保持再解决）',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: AppColors.muted,
                            ),
                          ),
                        ),
                        Switch.adaptive(
                          value: _harmony.suspension,
                          activeTrackColor: AppColors.violet,
                          onChanged: (bool value) => setState(() {
                            _harmony = _harmony.copyWith(suspension: value);
                          }),
                        ),
                      ],
                    ),
                    _slider(
                      '和声音量',
                      _harmony.gain,
                      (double v) => setState(() {
                        _harmony = _harmony.copyWith(gain: v);
                      }),
                      max: 1.5,
                    ),
                    Text(
                      '和声不是死降三度：每个旋律音都会吸附到当前和弦的音上，'
                      '再做级进优先的声部进行。标题带「和声」的副歌段落才会有。',
                      style: const TextStyle(
                        fontSize: 10,
                        height: 1.55,
                        color: AppColors.faint,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: <Widget>[
                      _groupTitle('和弦编辑'),
                      const Spacer(),
                      TextButton(
                        onPressed: () => setState(() => _resetEdits = true),
                        child: const Text('恢复自动'),
                      ),
                    ],
                  ),
                  const Text(
                    '按小节修改，支持 C / Am / Am7 / Fmaj7 / G7 / Dsus4 / G/B；'
                    '留空或非法符号会跳过。',
                    style: TextStyle(
                      fontSize: 10,
                      height: 1.5,
                      color: AppColors.faint,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final entry in sections.entries) ...<Widget>[
                    Padding(
                      padding: const EdgeInsets.only(top: 8, bottom: 4),
                      child: Text(
                        entry.key,
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppColors.violet,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ),
                    for (final chord in entry.value)
                      _chordRow(chord),
                  ],
                  if (widget.song.chords.isEmpty)
                    const Text(
                      '这首作品没有和弦数据。',
                      style: TextStyle(fontSize: 11, color: AppColors.faint),
                    ),
                  const SizedBox(height: 16),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.muted,
                        side: const BorderSide(color: AppColors.border),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: const Text('取消'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: FilledButton.icon(
                      onPressed: _apply,
                      icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
                      label: const Text('应用并重新渲染'),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.cyan,
                        foregroundColor: const Color(0xFF04222A),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chordRow(ChordEvent chord) {
    final controller = _chords[chord.bar];
    if (controller == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 70,
            child: Text(
              '第 ${chord.bar + 1} 小节',
              style: const TextStyle(fontSize: 10.5, color: AppColors.muted),
            ),
          ),
          const SizedBox(width: 6),
          GestureDetector(
            onTap: () {
              setState(() {
                _beats[chord.bar] = ((_beats[chord.bar] ?? 0) + 1) % 4;
                _resetEdits = false;
              });
            },
            child: Container(
              width: 30,
              height: 38,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: (_beats[chord.bar] ?? 0) > 0
                    ? AppColors.violet.withValues(alpha: 0.22)
                    : const Color(0x0DFFFFFF),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(
                  color: (_beats[chord.bar] ?? 0) > 0
                      ? AppColors.violet.withValues(alpha: 0.7)
                      : AppColors.border,
                ),
              ),
              child: Text(
                '${(_beats[chord.bar] ?? 0) + 1}',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: (_beats[chord.bar] ?? 0) > 0
                      ? AppColors.text
                      : AppColors.faint,
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: SizedBox(
              height: 38,
              child: TextField(
                controller: controller,
                textCapitalization: TextCapitalization.characters,
                style: const TextStyle(fontSize: 13),
                onChanged: (_) => setState(() => _resetEdits = false),
                decoration: InputDecoration(
                  isDense: true,
                  filled: true,
                  fillColor: const Color(0x0DFFFFFF),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: AppColors.border),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: AppColors.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(
                      color: AppColors.violet.withValues(alpha: 0.7),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 38,
            child: Text(
              chord.degree,
              textAlign: TextAlign.right,
              style: const TextStyle(fontSize: 10, color: AppColors.faint),
            ),
          ),
        ],
      ),
    );
  }

  Widget _choice(
    String label, {
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.violet.withValues(alpha: 0.24)
              : const Color(0x0DFFFFFF),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: selected
                ? AppColors.violet.withValues(alpha: 0.8)
                : AppColors.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
            color: selected ? AppColors.text : AppColors.muted,
          ),
        ),
      ),
    );
  }

  Widget _groupTitle(String text) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.4,
      ),
    );
  }

  Widget _slider(
    String label,
    double value,
    ValueChanged<double> onChanged, {
    double min = 0,
    double max = 2,
  }) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 74,
            child: Text(
              label,
              style: const TextStyle(fontSize: 11, color: AppColors.muted),
            ),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 2,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
              ),
              child: Slider(
                value: value.clamp(min, max),
                min: min,
                max: max,
                divisions: ((max - min) * 20).round(),
                activeColor: AppColors.violet,
                inactiveColor: Colors.white.withValues(alpha: 0.1),
                onChanged: onChanged,
              ),
            ),
          ),
          SizedBox(
            width: 44,
            child: Text(
              '${(value * 100).round()}%',
              textAlign: TextAlign.right,
              style: const TextStyle(
                fontSize: 10.5,
                color: AppColors.text,
                fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
