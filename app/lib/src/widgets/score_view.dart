import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../models/song.dart';
import '../services/pdf/vpath.dart';
import '../theme/app_theme.dart';

/// 谱面统一字体（与矢量 PDF 嵌入的字体是同一个文件，保证所见即所得）。
const String kScoreFontFamily = 'ShenglanScore';

/// 播放页「乐谱」视图：钢琴大谱表（高音谱表 + 低音谱表）。
///
/// 数据全部来自工程文件本身，不依赖任何外部谱面：
/// * 高音谱表 —— 旋律轨（`song.melody`），带歌词音节；
/// * 低音谱表 —— 和弦轨（`song.chords`），每小节根音 + 五音；
/// * 调号/拍号 —— `song.key`、`bpm`。
///
/// 点击谱面任意位置可以按小节定位播放位置，点击音符则精确跳到该音符。
/// 提供 [onEditPitch] 时可以**长按音符上下拖动改音高**：
/// 拖动时每 3.5px（半条谱线间距）走一个半音，松手即生效；
/// 修改只写入旋律数据，音频要「重新渲染」才会按新音高重唱。
class ScoreView extends StatefulWidget {
  const ScoreView({
    super.key,
    required this.song,
    required this.position,
    required this.onSeek,
    this.onEditPitch,
  });

  final Song song;
  final Duration position;

  /// 回调参数是 0–1 的播放进度。
  final ValueChanged<double> onSeek;

  /// 长按拖拽改音高（旋律音）。为空表示只读谱面。
  final void Function(double startSecs, int newMidi)? onEditPitch;

  @override
  State<ScoreView> createState() => _ScoreViewState();
}

class _ScoreViewState extends State<ScoreView> {
  final ScrollController _scroll = ScrollController();
  int _lastSystem = -1;
  double _width = 0;

  /// 正在拖拽的音符：起点秒、原 midi、按下的 y。
  ({double startSecs, int midi, double originDy})? _drag;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _followPosition();
    });
  }

  @override
  void didUpdateWidget(covariant ScoreView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.position == widget.position) return;
    _followPosition();
  }

  void _followPosition() {
    if (widget.position <= Duration.zero) return;
    final layout = _layoutOf(_width);
    final system = layout.systemAt(widget.position.inMilliseconds / 1000.0);
    if (system < 0 || system == _lastSystem) return;
    _lastSystem = system;
    if (!_scroll.hasClients) return;
    final target = (system * (_kSystemHeight + _kSystemGap))
        .clamp(0.0, _scroll.position.maxScrollExtent);
    _scroll.animateTo(
      target,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  _ScoreLayout _layoutOf(double width) =>
      _ScoreLayout.build(widget.song, width <= 0 ? 360 : width);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final song = widget.song;
    if (song.melody.isEmpty && song.chords.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(24, 10, 24, 30),
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(16),
            decoration: glassDecoration(radius: 18),
            child: const Text(
              '这首作品没有可记谱的音符数据。',
              style: TextStyle(fontSize: 12, color: AppColors.muted),
            ),
          ),
        ],
      );
    }
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        _width = constraints.maxWidth;
        final layout = _ScoreLayout.build(song, constraints.maxWidth);
        final seconds =
            widget.position.inMilliseconds / 1000.0;
        final activeSystem =
            _isPlayingHere(song) ? layout.systemAt(seconds) : -1;
        return Column(
          children: <Widget>[
            _header(song, layout),
            Expanded(
              child: ListView.builder(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 30),
                itemCount: layout.systems,
                itemExtent: _kSystemHeight + _kSystemGap,
                itemBuilder: (BuildContext context, int index) {
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (TapDownDetails details) {
                      final fraction = layout.fractionAt(
                        index,
                        details.localPosition,
                      );
                      if (fraction >= 0) widget.onSeek(fraction);
                    },
                    // 长按音符后上下拖动改音高：长按赢得手势仲裁后，
                    // 父级 ListView 就不会再吃掉纵向拖动了。
                    onLongPressStart: widget.onEditPitch == null
                        ? null
                        : (LongPressStartDetails details) {
                            final hit = layout.noteAt(index, details.localPosition);
                            if (hit != null) {
                              setState(() {
                                _drag = (
                                  startSecs: hit.startSecs,
                                  midi: hit.midi,
                                  originDy: details.localPosition.dy,
                                );
                              });
                            }
                          },
                    onLongPressMoveUpdate: widget.onEditPitch == null || _drag == null
                        ? null
                        : (LongPressMoveUpdateDetails details) {
                            final drag = _drag!;
                            final delta =
                                -((details.localPosition.dy - drag.originDy) /
                                    (_kLineGap / 2))
                                    .round();
                            final midi = (drag.midi + delta).clamp(40, 84);
                            if (midi != drag.midi) {
                              widget.onEditPitch!(drag.startSecs, midi);
                            }
                          },
                    onLongPressEnd: _drag == null
                        ? null
                        : (LongPressEndDetails _) => setState(() => _drag = null),
                    child: CustomPaint(
                      painter: _ScorePainter(
                        layout: layout,
                        system: index,
                        seconds: activeSystem == index ? seconds : -1,
                        hot: activeSystem == index,
                        draggingStart: _drag?.startSecs,
                      ),
                      size: Size(layout.width, _kSystemHeight),
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  bool _isPlayingHere(Song song) => widget.position > Duration.zero;

  Widget _header(Song song, _ScoreLayout layout) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 2, 18, 6),
      child: Row(
        children: <Widget>[
          _pill(Icons.music_note_rounded, '${song.key} · ${song.bpm} BPM'),
          const SizedBox(width: 7),
          _pill(Icons.linear_scale_rounded, '4/4 · ${layout.totalBars} 小节'),
          const Spacer(),
          Text(
            widget.onEditPitch == null
                ? '点击谱面定位'
                : '点击定位 · 长按音符上下拖动改音高',
            style: TextStyle(
              fontSize: 9.5,
              color: AppColors.faint.withValues(alpha: 0.9),
            ),
          ),
        ],
      ),
    );
  }

  Widget _pill(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 12, color: AppColors.violet),
          const SizedBox(width: 4),
          Text(
            label,
            style: const TextStyle(fontSize: 10, color: AppColors.muted),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 版面常量
// ---------------------------------------------------------------------------

const double _kLineGap = 7.0;
const double _kSystemHeight = 152.0;
const double _kSystemGap = 16.0;
const double _kTrebleTop = 30.0;
const double _kTrebleBottom = _kTrebleTop + 4 * _kLineGap; // 58
const double _kBassTop = 90.0;
const double _kBassBottom = _kBassTop + 4 * _kLineGap; // 118
const double _kChordRow = 2.0;
const double _kLyricRow = 64.0;
const double _kBarNumberRow = 132.0;

// ---------------------------------------------------------------------------
// 音高换算
// ---------------------------------------------------------------------------

const List<int> _letterOfSharpPc = <int>[0, 0, 1, 1, 2, 3, 3, 4, 4, 5, 5, 6];
const List<int> _letterOfFlatPc = <int>[0, 1, 1, 2, 2, 3, 4, 4, 5, 5, 6, 6];

/// 调号（五度圈位置）：大调。
const Map<String, int> _majorFifths = <String, int>{
  'C': 0, 'G': 1, 'D': 2, 'A': 3, 'E': 4, 'B': 5, 'F#': 6, 'C#': 7,
  'F': -1, 'Bb': -2, 'Eb': -3, 'Ab': -4, 'Db': -5, 'Gb': -6, 'Cb': -7,
};

/// 调号（五度圈位置）：小调。
const Map<String, int> _minorFifths = <String, int>{
  'A': 0, 'E': 1, 'B': 2, 'F#': 3, 'C#': 4, 'G#': 5, 'D#': 6, 'A#': 7,
  'D': -1, 'G': -2, 'C': -3, 'F': -4, 'Bb': -5, 'Eb': -6, 'Ab': -7,
};

/// 升号在谱表上的位置（以底线上方多少个半格计，字符顺序 F C G D A E B）。
const List<int> _sharpStepsTreble = <int>[8, 5, 11, 6, 3, 7, 4];
const List<int> _sharpStepsBass = <int>[6, 3, 7, 4, 1, 5, 2];
/// 降号顺序 B E A D G C F。
const List<int> _flatStepsTreble = <int>[4, 7, 3, 6, 2, 5, 1];
const List<int> _flatStepsBass = <int>[2, 5, 1, 4, 0, 3, 6];

class _KeySig {
  const _KeySig({required this.fifths, required this.flat, required this.label});

  final int fifths;
  final bool flat;
  final String label;

  int get count => fifths.abs();

  /// 该调号对某个音名字母（C=0 … B=6）的升降量。
  int alterForLetter(int letter) {
    if (fifths > 0) {
      const List<int> order = <int>[3, 0, 4, 1, 5, 2, 6];
      for (var i = 0; i < fifths && i < 7; i++) {
        if (order[i] == letter) return 1;
      }
      return 0;
    }
    if (fifths < 0) {
      const List<int> order = <int>[6, 2, 5, 1, 4, 0, 3];
      for (var i = 0; i < -fifths && i < 7; i++) {
        if (order[i] == letter) return -1;
      }
      return 0;
    }
    return 0;
  }

  static _KeySig parse(String raw) {
    final text = raw.replaceAll('♯', '#').replaceAll('♭', 'b').trim();
    final minor = text.contains('小调') || text.toLowerCase().contains('minor');
    final letters = StringBuffer();
    for (final rune in text.runes) {
      final ch = String.fromCharCode(rune);
      if ((ch.compareTo('A') >= 0 && ch.compareTo('G') <= 0) ||
          ch == '#' ||
          ch == 'b') {
        letters.write(ch);
      } else if (letters.isNotEmpty) {
        break;
      }
    }
    var root = letters.toString();
    if (root.isEmpty) return const _KeySig(fifths: 0, flat: false, label: 'C');
    if (root.length > 1 && root[0] == 'b') root = root.substring(1);
    final table = minor ? _minorFifths : _majorFifths;
    final fifths = table[root] ?? 0;
    return _KeySig(
      fifths: fifths,
      flat: fifths < 0,
      label: minor ? '$root 小调' : '$root 大调',
    );
  }
}

class _Chord {
  const _Chord({
    required this.name,
    required this.rootPc,
    required this.minor,
    required this.sus,
    required this.degree,
    required this.start,
    required this.end,
    required this.bar,
  });

  final String name;
  final int rootPc;
  final bool minor;
  final bool sus;
  final String degree;
  final double start;
  final double end;
  final int bar;

  int get thirdInterval => sus ? 5 : (minor ? 3 : 4);

  static _Chord fromEvent(ChordEvent event, double barDur) {
    final parsed = _parseRoot(event.name);
    return _Chord(
      name: event.name,
      rootPc: parsed.$1,
      minor: parsed.$2,
      sus: parsed.$3,
      degree: event.degree,
      start: event.start,
      end: event.end,
      bar: barDur <= 0 ? event.bar : (event.start / barDur).floor(),
    );
  }

  static (int, bool, bool) _parseRoot(String name) {
    if (name.isEmpty) return (0, false, false);
    var text = name.trim();
    final lower = text.toLowerCase();
    var pc = 0;
    final letter = text[0].toUpperCase();
    const Map<String, int> base = <String, int>{
      'C': 0, 'D': 2, 'E': 4, 'F': 5, 'G': 7, 'A': 9, 'B': 11,
    };
    pc = base[letter] ?? 0;
    var rest = text.substring(1);
    if (rest.startsWith('#') || rest.startsWith('♯')) {
      pc = (pc + 1) % 12;
      rest = rest.substring(1);
    } else if (rest.startsWith('b') || rest.startsWith('♭')) {
      pc = (pc + 11) % 12;
      rest = rest.substring(1);
    }
    final minor = rest.startsWith('m') && !rest.startsWith('maj');
    final sus = rest.startsWith('sus') || lower.contains('sus');
    return (pc, minor, sus);
  }
}

class _Note {
  _Note({
    required this.midi,
    required this.start,
    required this.end,
    required this.syllable,
    required this.bass,
    required this.hollow,
    this.chordTone = false,
    this.harmony = false,
  });

  final int midi;
  final double start;
  final double end;
  final String syllable;
  final bool bass;

  /// 二分音符/全音符用空心符头。
  final bool hollow;

  /// 由和弦推导出来的伴奏音（不是旋律）。
  final bool chordTone;

  /// 自动分配的和声声部（画小一号，避让主旋律）。
  final bool harmony;
}

class _Bar {
  _Bar({required this.index, required this.start, required this.notes, this.chord});

  final int index;
  final double start;
  final List<_Note> notes;
  final _Chord? chord;
}

/// 谱面布局：一次性算出所有小节、音符位置与系统切分。
class _ScoreLayout {
  _ScoreLayout._({
    required this.width,
    required this.bars,
    required this.key,
    required this.spb,
    required this.barDur,
    required this.barsPerSystem,
    required this.barWidth,
    required this.gutter,
    required this.totalBars,
    required this.duration,
  });

  final double width;
  final List<_Bar> bars;
  final _KeySig key;
  final double spb;
  final double barDur;
  final int barsPerSystem;
  final double barWidth;
  final double gutter;
  final int totalBars;
  final double duration;

  int get systems => (totalBars / barsPerSystem).ceil().clamp(1, 512);

  double barX(int globalBar) {
    final local = globalBar % barsPerSystem;
    return gutter + local * barWidth;
  }

  int systemOfBar(int bar) => bar ~/ barsPerSystem;

  int systemAt(double seconds) {
    if (barDur <= 0) return -1;
    final bar = (seconds / barDur).floor();
    if (bar < 0 || bar >= totalBars) return -1;
    return systemOfBar(bar);
  }

  /// 点击位置 → 播放进度（0–1）。命中音符时精确到音符。
  double fractionAt(int system, Offset local) {
    if (barDur <= 0 || duration <= 0) return -1;
    final x = local.dx;
    if (x < gutter - 6) return -1;
    final localBar = ((x - gutter) / barWidth).floor().clamp(0, barsPerSystem - 1);
    final bar = system * barsPerSystem + localBar;
    if (bar >= totalBars) return -1;
    var target = bar * barDur;
    // 命中音符（水平距离够近）就跳到音符起点。
    for (final b in bars) {
      if (b.index != bar) continue;
      for (final n in b.notes) {
        final nx = xOf(b, n);
        if ((nx - x).abs() < 7) {
          target = n.start;
          break;
        }
      }
    }
    return (target / duration).clamp(0.0, 1.0);
  }

  /// 命中该系统里可编辑的旋律音（排除低音 / 和弦音 / 和声声部）。
  /// 返回音符的起点秒与当前音高；没有命中返回 null。
  ({double startSecs, int midi})? noteAt(int system, Offset local) {
    if (barDur <= 0) return null;
    final x = local.dx;
    final localBar = ((x - gutter) / barWidth).floor().clamp(0, barsPerSystem - 1);
    final bar = system * barsPerSystem + localBar;
    if (bar >= totalBars) return null;
    for (final b in bars) {
      if (b.index != bar) continue;
      _Note? best;
      var bestDist = 12.0;
      for (final n in b.notes) {
        if (n.bass || n.chordTone || n.harmony) continue;
        final dist = (xOf(b, n) - x).abs();
        if (dist < bestDist) {
          bestDist = dist;
          best = n;
        }
      }
      if (best != null) return (startSecs: best.start, midi: best.midi);
    }
    return null;
  }

  /// 音符符头在系统内的 x 坐标。
  double xOf(_Bar bar, _Note note) {
    final beatInBar = ((note.start - bar.start) / spb).clamp(0.0, 3.9);
    final span = barWidth - 16;
    return barX(bar.index) + 8 + (beatInBar / 4.0) * span;
  }

  double stemLength(_Note note) {
    final beats = (note.end - note.start) / spb;
    return beats <= 0.6 ? 24 : 21;
  }

  static _ScoreLayout build(Song song, double width) {
    final bpm = song.bpm <= 0 ? 96 : song.bpm;
    final spb = 60.0 / bpm;
    const beatsPerBar = 4.0;
    final barDur = spb * beatsPerBar;
    final key = _KeySig.parse(song.key);

    final chords = <_Chord>[
      for (final ChordEvent c in song.chords) _Chord.fromEvent(c, barDur),
    ];
    final melody = <_Note>[
      for (final NoteEvent n in song.melody)
        _Note(
          midi: n.midi,
          start: n.start,
          end: n.end,
          syllable: n.syllable,
          bass: false,
          hollow: (n.end - n.start) / spb >= 1.8,
        ),
    ];

    final harmony = <_Note>[
      for (final NoteEvent n in song.harmony)
        _Note(
          midi: n.midi,
          start: n.start,
          end: n.end,
          // 歌词只在主旋律上出现，和声共用同一拍，避免重复叠字。
          syllable: '',
          bass: false,
          hollow: (n.end - n.start) / spb >= 1.8,
          harmony: true,
        ),
    ];

    var maxBar = 0;
    for (final n in melody) {
      maxBar = math.max(maxBar, (n.start / barDur).floor());
    }
    for (final c in chords) {
      maxBar = math.max(maxBar, c.bar);
    }
    final endBar = song.durationSecs <= 0
        ? 0
        : ((song.durationSecs - 0.05) / barDur).floor();
    final totalBars = math.max(maxBar, endBar) + 1;

    // 每个小节的旋律与和弦。
    final byBar = <int, List<_Note>>{};
    for (final n in melody) {
      final bar = (n.start / barDur).floor();
      byBar.putIfAbsent(bar, () => <_Note>[]).add(n);
    }
    final harmonyByBar = <int, List<_Note>>{};
    for (final n in harmony) {
      harmonyByBar.putIfAbsent((n.start / barDur).floor(), () => <_Note>[]).add(n);
      maxBar = math.max(maxBar, (n.start / barDur).floor());
    }
    final chordByBar = <int, _Chord>{};
    for (final c in chords) {
      chordByBar.putIfAbsent(c.bar, () => c);
    }

    final bars = <_Bar>[];
    for (var i = 0; i < totalBars; i++) {
      final start = i * barDur;
      final chord = chordByBar[i];
      final notes = <_Note>[...?byBar[i], ...?harmonyByBar[i]];
      if (notes.isEmpty && chord != null) {
        // 纯器乐小节：把和弦摊成三音，让谱面依然可以照弹。
        final root = 60 + chord.rootPc; // C4 起，落在高音谱表内
        for (final interval in <int>[0, chord.thirdInterval, 7]) {
          notes.add(
            _Note(
              midi: root + interval,
              start: start,
              end: start + barDur,
              syllable: '',
              bass: false,
              hollow: true,
              chordTone: true,
            ),
          );
        }
      }
      // 左手：根音 + 五音。
      if (chord != null) {
        final rootMidi = 36 + chord.rootPc; // C2 起
        notes.add(
          _Note(
            midi: rootMidi,
            start: start,
            end: start + barDur / 2,
            syllable: '',
            bass: true,
            hollow: true,
          ),
        );
        notes.add(
          _Note(
            midi: rootMidi + 7,
            start: start + barDur / 2,
            end: start + barDur,
            syllable: '',
            bass: true,
            hollow: true,
          ),
        );
      }
      notes.sort((_Note a, _Note b) => a.start.compareTo(b.start));
      bars.add(_Bar(index: i, start: start, notes: notes, chord: chord));
    }

    final gutter =
        26.0 + key.count * 7.5 + 26.0;
    final available = math.max(120.0, width - gutter - 10);
    final perSystem = (available / 148).floor().clamp(1, 4);
    final barWidth = available / perSystem;

    return _ScoreLayout._(
      width: width,
      bars: bars,
      key: key,
      spb: spb,
      barDur: barDur,
      barsPerSystem: perSystem,
      barWidth: barWidth,
      gutter: gutter,
      totalBars: totalBars,
      duration: song.durationSecs > 0
          ? song.durationSecs
          : totalBars * barDur,
    );
  }
}

// ---------------------------------------------------------------------------
// 绘制
// ---------------------------------------------------------------------------

class _ScorePainter extends CustomPainter {
  _ScorePainter({
    required this.layout,
    required this.system,
    required this.seconds,
    required this.hot,
    this.printMode = false,
    this.draggingStart,
  });

  final _ScoreLayout layout;
  final int system;
  final double seconds;
  final bool hot;

  /// 正在拖拽的音符起点秒（高亮显示）；null 表示没有在拖拽。
  final double? draggingStart;

  /// 打印/PDF 模式：纸是白的，墨必须反过来；游标与高亮一律不画。
  final bool printMode;

  static const Color _inkScreen = Color(0xFFE8EAF6);
  static const Color _inkSoftScreen = Color(0xFFAEB4CC);
  static const Color _inkPrint = Color(0xFF16181F);
  static const Color _inkSoftPrint = Color(0xFF4A5060);

  Color get _ink => printMode ? _inkPrint : _inkScreen;
  Color get _inkSoft => printMode ? _inkSoftPrint : _inkSoftScreen;

  /// 和弦符号（屏幕上用紫，纸面用深靛）。
  Color get _chordColor => printMode ? const Color(0xFF2F3480) : AppColors.violet;

  /// 级数、小节号等弱化文字。
  Color get _faintColor => printMode ? const Color(0xFF5A6070) : AppColors.faint;

  /// 歌词。
  Color get _lyricColor => printMode ? const Color(0xFF23262E) : AppColors.muted;

  @override
  void paint(Canvas canvas, Size size) {
    final firstBar = system * layout.barsPerSystem;
    if (firstBar >= layout.totalBars) return;

    final staff = Paint()
      ..color = _inkSoft.withValues(alpha: 0.42)
      ..strokeWidth = 0.9;
    final barLine = Paint()
      ..color = _inkSoft.withValues(alpha: 0.55)
      ..strokeWidth = 1.0;

    final left = 14.0;
    final right = size.width - 6;

    // 谱线
    for (var i = 0; i < 5; i++) {
      final y1 = _kTrebleTop + i * _kLineGap;
      final y2 = _kBassTop + i * _kLineGap;
      canvas.drawLine(Offset(left, y1), Offset(right, y1), staff);
      canvas.drawLine(Offset(left, y2), Offset(right, y2), staff);
    }

    // 左侧大括号
    final bracket = Paint()
      ..color = _inkSoft.withValues(alpha: 0.7)
      ..strokeWidth = 2.0;
    canvas.drawLine(
      Offset(left - 4, _kTrebleTop - 3),
      Offset(left - 4, _kBassBottom + 3),
      bracket,
    );
    final tick = Paint()
      ..color = _inkSoft.withValues(alpha: 0.7)
      ..strokeWidth = 1.4;
    canvas.drawLine(
      Offset(left - 4, _kTrebleTop - 3),
      Offset(left + 2, _kTrebleTop - 3),
      tick,
    );
    canvas.drawLine(
      Offset(left - 4, _kBassBottom + 3),
      Offset(left + 2, _kBassBottom + 3),
      tick,
    );

    _drawClefs(canvas, left + 4);
    var cursorX = left + 22.0;
    if (layout.key.count > 0) {
      _drawKeySignature(canvas, cursorX);
      cursorX += layout.key.count * 7.5 + 6;
    }
    if (system == 0) {
      _drawTimeSignature(canvas, cursorX + 2);
    }

    // 小节
    final lastBar = math.min(
      firstBar + layout.barsPerSystem,
      layout.totalBars,
    );
    for (var bar = firstBar; bar < lastBar; bar++) {
      final cell = layout.bars[bar];
      final x0 = layout.barX(bar);
      final isLast = bar == layout.totalBars - 1;
      canvas.drawLine(
        Offset(x0, _kTrebleTop),
        Offset(x0, _kTrebleBottom),
        barLine,
      );
      canvas.drawLine(Offset(x0, _kBassTop), Offset(x0, _kBassBottom), barLine);
      if (isLast) {
        final endX = x0 + layout.barWidth;
        final thick = Paint()
          ..color = _inkSoft.withValues(alpha: 0.6)
          ..strokeWidth = 2.6;
        canvas.drawLine(
          Offset(endX - 4, _kTrebleTop),
          Offset(endX - 4, _kTrebleBottom),
          thick,
        );
        canvas.drawLine(
          Offset(endX - 4, _kBassTop),
          Offset(endX - 4, _kBassBottom),
          thick,
        );
      }
      _drawChordLabel(canvas, cell, x0);
      _drawBarNumber(canvas, cell, x0);
      for (final note in cell.notes) {
        _drawNote(canvas, cell, note);
      }
    }

    // 结束线
    final endBar = layout.totalBars - 1;
    if (lastBar == layout.totalBars) {
      final endX = layout.barX(endBar) + layout.barWidth;
      final thin = Paint()
        ..color = _inkSoft.withValues(alpha: 0.55)
        ..strokeWidth = 1.0;
      canvas.drawLine(
        Offset(endX - 1, _kTrebleTop),
        Offset(endX - 1, _kTrebleBottom),
        thin,
      );
      canvas.drawLine(
        Offset(endX - 1, _kBassTop),
        Offset(endX - 1, _kBassBottom),
        thin,
      );
    }

    if (hot) _drawCursor(canvas, size);
  }

  // -- 谱号 ----------------------------------------------------------------

  void _drawClefs(Canvas canvas, double x) {
    final paint = Paint()
      ..color = _ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // 高音谱号：绕 G 线盘的旋 + 上挑的竖干。
    final cx = x + 4;
    final gy = _kTrebleBottom - 2 * _kLineGap; // G4 线
    final g = VPath()
      ..moveTo(cx + 7, gy + 26)
      ..cubicTo(cx - 1, gy + 23, cx - 4, gy + 13, cx + 3, gy + 6)
      ..cubicTo(cx + 9, gy, cx + 18, gy + 3, cx + 17, gy + 11)
      ..cubicTo(cx + 16, gy + 19, cx + 6, gy + 19, cx + 5, gy + 11)
      ..cubicTo(cx + 4, gy + 1, cx + 9, gy - 11, cx + 11, gy - 23)
      ..cubicTo(cx + 13, gy - 32, cx + 8, gy - 37, cx + 4, gy - 33)
      ..cubicTo(cx, gy - 28, cx + 2, gy - 19, cx + 7, gy - 13);
    _paintPath(canvas, g, paint);

    // 低音谱号：F 线上的实心点 + 右上的尾巴 + 两个点。
    final fy = _kBassTop + _kLineGap;
    canvas.drawCircle(
      Offset(cx + 4, fy),
      3.6,
      Paint()..color = _ink,
    );
    final tail = VPath()
      ..moveTo(cx + 7, fy - 2)
      ..cubicTo(cx + 13, fy - 5, cx + 16, fy - 12, cx + 13, fy - 19)
      ..cubicTo(cx + 12, fy - 21.5, cx + 10, fy - 22, cx + 9, fy - 21);
    _paintPath(canvas, tail, paint..strokeWidth = 1.8);
    final dot = Paint()..color = _ink;
    canvas.drawCircle(Offset(cx + 17, fy - 3.5), 1.5, dot);
    canvas.drawCircle(Offset(cx + 17, fy + 3.5), 1.5, dot);
  }

  // -- 调号 / 拍号 ---------------------------------------------------------

  void _drawKeySignature(Canvas canvas, double x) {
    final steps = layout.key.flat ? _flatStepsTreble : _sharpStepsTreble;
    final bassSteps = layout.key.flat ? _flatStepsBass : _sharpStepsBass;
    for (var i = 0; i < layout.key.count; i++) {
      final dx = x + i * 7.5;
      _drawAccidental(
        canvas,
        dx,
        _kTrebleBottom - steps[i] * _kLineGap / 2,
        layout.key.flat ? -1 : 1,
      );
      _drawAccidental(
        canvas,
        dx,
        _kBassBottom - bassSteps[i] * _kLineGap / 2,
        layout.key.flat ? -1 : 1,
      );
    }
  }

  void _drawTimeSignature(Canvas canvas, double x) {
    for (var i = 0; i < 2; i++) {
      final tp = TextPainter(
        text: TextSpan(
          text: '4',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: _ink,
            height: 1.0,
            fontFamily: kScoreFontFamily,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      _paintText(canvas, tp, Offset(x, _kTrebleTop + i * _kLineGap * 2 - 1.5));
      _paintText(canvas, tp, Offset(x, _kBassTop + i * _kLineGap * 2 - 1.5));
    }
  }

  /// `dir`：1 升号、-1 降号、0 还原号。
  void _drawAccidental(Canvas canvas, double x, double y, int dir) {
    final line = Paint()
      ..color = _ink
      ..strokeWidth = 1.5;
    final thick = Paint()
      ..color = _ink
      ..strokeWidth = 2.6;
    if (dir == 1) {
      canvas.drawLine(Offset(x + 1.4, y - 5), Offset(x + 1.4, y + 5), line);
      canvas.drawLine(Offset(x + 4.6, y - 5), Offset(x + 4.6, y + 5), line);
      canvas.drawLine(Offset(x, y + 1.6), Offset(x + 6, y - 0.4), thick);
      canvas.drawLine(Offset(x, y - 1.6), Offset(x + 6, y - 3.6), thick);
    } else if (dir == -1) {
      canvas.drawLine(Offset(x + 1.6, y - 6), Offset(x + 1.6, y + 4), line);
      final bump = VPath()
        ..moveTo(x + 1.6, y - 5)
        ..cubicTo(x + 6.4, y - 5, x + 6.4, y + 1.5, x + 1.6, y + 1.5)
        ..close();
      _paintPath(
        canvas,
        bump,
        Paint()..color = _ink..style = PaintingStyle.fill,
      );
    } else {
      canvas.drawLine(Offset(x + 1.4, y - 6), Offset(x + 1.4, y + 1), line);
      canvas.drawLine(Offset(x + 4.6, y - 1), Offset(x + 4.6, y + 6), line);
      canvas.drawLine(Offset(x, y + 2.4), Offset(x + 6, y + 0.4), thick);
      canvas.drawLine(Offset(x, y - 0.6), Offset(x + 6, y - 2.6), thick);
    }
  }

  // -- 文字 ----------------------------------------------------------------

  void _drawChordLabel(Canvas canvas, _Bar bar, double x0) {
    final chord = bar.chord;
    if (chord == null) return;
    final tp = TextPainter(
      text: TextSpan(
        children: <InlineSpan>[
          TextSpan(
            text: chord.name,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: _chordColor,
              fontFamily: kScoreFontFamily,
            ),
          ),
          if (chord.degree.isNotEmpty)
            TextSpan(
              text: ' ${chord.degree}',
              style: TextStyle(
                fontSize: 8.5,
                color: _faintColor,
                fontFamily: kScoreFontFamily,
              ),
            ),
        ],
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: layout.barWidth - 8);
    _paintText(canvas, tp, Offset(x0 + 5, _kChordRow));
  }

  void _drawBarNumber(Canvas canvas, _Bar bar, double x0) {
    if (bar.index % 4 != 0) return;
    final tp = TextPainter(
      text: TextSpan(
        text: '${bar.index + 1}',
        style: TextStyle(
          fontSize: 8,
          color: _faintColor.withValues(alpha: 0.85),
          fontFamily: kScoreFontFamily,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    _paintText(canvas, tp, Offset(x0 + layout.barWidth - tp.width - 5, _kBarNumberRow));
  }

  // -- 音符 ----------------------------------------------------------------

  void _drawNote(Canvas canvas, _Bar bar, _Note note) {
    final x = layout.xOf(bar, note);
    final playing = hot &&
        seconds >= note.start &&
        seconds < note.end;
    final dragging = draggingStart != null &&
        (note.start - draggingStart!).abs() < 0.02 &&
        !note.bass &&
        !note.chordTone &&
        !note.harmony;
    final color = dragging
        ? AppColors.pink
        : (playing
            ? AppColors.cyan
            : (note.harmony ? (_chordColor) : _ink));
    final y = _yFor(note.midi, note.bass);
    final head = dragging
        ? AppColors.pink
        : (playing
            ? AppColors.cyan
            : (note.harmony
                ? _chordColor
                : (note.chordTone ? _inkSoft : _ink)));

    // 符头：和声声部小一号并向右偏一点，避免和主旋律的符头完全重叠。
    final w = note.harmony ? 6.0 : 7.4;
    final h = note.harmony ? 4.4 : 5.4;
    final headX = note.harmony ? x + 3.2 : x;
    _drawLedger(canvas, headX, y, note.bass);
    canvas.save();
    canvas.translate(headX, y);
    canvas.rotate(-0.34);
    final oval = Rect.fromCenter(center: Offset.zero, width: w, height: h);
    if (note.hollow) {
      canvas.drawOval(
        oval,
        Paint()
          ..color = head
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
    } else {
      canvas.drawOval(oval, Paint()..color = head);
    }
    canvas.restore();

    // 符干与符尾
    final beats = (note.end - note.start) / layout.spb;
    final stemUp = y > _middleLine(note.bass);
    final stemX = stemUp ? headX + w / 2 - 0.6 : headX - w / 2 + 0.6;
    final stemLen = layout.stemLength(note);

    // 全音符不带符干。
    final whole = beats >= 3.6;
    if (!whole) {
      final stemTop = stemUp ? y - stemLen : y + stemLen;
      canvas.drawLine(
        Offset(stemX, y),
        Offset(stemX, stemTop),
        Paint()
          ..color = color
          ..strokeWidth = 1.15,
      );
      if (beats < 0.9 && !note.hollow) {
        final flags = beats < 0.4 ? 2 : 1;
        for (var i = 0; i < flags; i++) {
          final fy = stemUp ? stemTop + i * 4.5 : stemTop - i * 4.5;
          final flag = VPath()
            ..moveTo(stemX, fy)
            ..cubicTo(
              stemX + 5,
              fy + (stemUp ? 2 : -2),
              stemX + 6,
              fy + (stemUp ? 5 : -5),
              stemX + 3.4,
              fy + (stemUp ? 8 : -8),
            );
          _paintPath(
            canvas,
            flag,
            Paint()
              ..color = color
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.5
              ..strokeCap = StrokeCap.round,
          );
        }
      }
    }

    // 临时记号
    final alt = _accidentalFor(note.midi, note.bass);
    if (alt != 0) {
      _drawAccidental(canvas, headX - 13, y, alt);
    }

    // 歌词
    if (note.syllable.isNotEmpty) {
      final tp = TextPainter(
        text: TextSpan(
          text: note.syllable,
          style: TextStyle(
            fontSize: 9.5,
            color: playing ? AppColors.cyan : _lyricColor,
            fontWeight: playing ? FontWeight.w700 : FontWeight.w400,
            fontFamily: kScoreFontFamily,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: layout.barWidth / 2);
      _paintText(canvas, tp, Offset(x - tp.width / 2, _kLyricRow));
    }
  }

  double _middleLine(bool bass) =>
      bass ? _kBassTop + 2 * _kLineGap : _kTrebleTop + 2 * _kLineGap;

  double _yFor(int midi, bool bass) {
    final pc = midi % 12;
    final octave = (midi ~/ 12) - 1;
    final letter = layout.key.flat ? _letterOfFlatPc[pc] : _letterOfSharpPc[pc];
    final diatonic = octave * 7 + letter;
    if (bass) {
      // 低音谱表底线是 G2（全音阶序号 18）。
      final y = _kBassBottom - (diatonic - 18) * _kLineGap / 2;
      return y.clamp(_kTrebleBottom + 6, _kSystemHeight - 12);
    }
    // 高音谱表底线是 E4（全音阶序号 30）。
    final y = _kTrebleBottom - (diatonic - 30) * _kLineGap / 2;
    return y.clamp(4.0, _kBassTop - 8);
  }

  void _drawLedger(Canvas canvas, double x, double y, bool bass) {
    final paint = Paint()
      ..color = _inkSoft.withValues(alpha: 0.5)
      ..strokeWidth = 0.9;
    if (bass) {
      // 低于 G2 或高于 A3 的加线。
      for (var dy = _kBassBottom + _kLineGap;
          dy <= y + 0.5;
          dy += _kLineGap) {
        canvas.drawLine(Offset(x - 7, dy), Offset(x + 7, dy), paint);
      }
      for (var dy = _kBassTop - _kLineGap;
          dy >= y - 0.5;
          dy -= _kLineGap) {
        canvas.drawLine(Offset(x - 7, dy), Offset(x + 7, dy), paint);
      }
    } else {
      for (var dy = _kTrebleBottom + _kLineGap;
          dy <= y + 0.5;
          dy += _kLineGap) {
        canvas.drawLine(Offset(x - 7, dy), Offset(x + 7, dy), paint);
      }
      for (var dy = _kTrebleTop - _kLineGap;
          dy >= y - 0.5;
          dy -= _kLineGap) {
        canvas.drawLine(Offset(x - 7, dy), Offset(x + 7, dy), paint);
      }
    }
  }

  /// 相对调号还需要画的升降号：1 升、-1 降、2 还原。
  int _accidentalFor(int midi, bool bass) {
    final pc = midi % 12;
    final flatSpelling = layout.key.flat;
    final letter = flatSpelling ? _letterOfFlatPc[pc] : _letterOfSharpPc[pc];
    final sharpish = pc == 1 || pc == 3 || pc == 6 || pc == 8 || pc == 10;
    final noteAlt = sharpish ? (flatSpelling ? -1 : 1) : 0;
    final keyAlt = layout.key.alterForLetter(letter);
    final diff = noteAlt - keyAlt;
    if (diff == 0) return 0;
    if (diff == 1) return 1;
    if (diff == -1) return -1;
    if (diff >= 2 || diff <= -2) return 0; // 双升降极少见，按调号处理
    return 0;
  }

  // -- 播放游标 ------------------------------------------------------------

  void _drawCursor(Canvas canvas, Size size) {
    final bar = (seconds / layout.barDur).floor();
    if (bar < 0 || bar >= layout.totalBars) return;
    if (layout.systemOfBar(bar) != system) return;
    final cell = layout.bars[bar];
    final beatInBar = ((seconds - cell.start) / layout.spb).clamp(0.0, 4.0);
    final x = layout.barX(bar) + 8 + (beatInBar / 4.0) * (layout.barWidth - 16);
    final paint = Paint()
      ..color = AppColors.cyan.withValues(alpha: 0.55)
      ..strokeWidth = 1.4;
    canvas.drawLine(
      Offset(x, _kTrebleTop - 8),
      Offset(x, _kBassBottom + 8),
      paint,
    );
    final tri = VPath()
      ..moveTo(x - 4.5, _kTrebleTop - 12)
      ..lineTo(x + 4.5, _kTrebleTop - 12)
      ..lineTo(x, _kTrebleTop - 5)
      ..close();
    _paintPath(canvas, tri, Paint()..color = AppColors.cyan);
  }

  // -- 屏幕 / PDF 双路绘制 --------------------------------------------------

  /// 路径：屏幕走 `ui.Path`，PDF 走同一份 [VPath] 指令。
  void _paintPath(Canvas canvas, VPath path, Paint paint) {
    if (canvas is VectorPathSink) {
      (canvas as VectorPathSink).vectorPath(path, paint);
      return;
    }
    canvas.drawPath(path.toUiPath(), paint);
  }

  /// 文字：屏幕用 [TextPainter]，PDF 用嵌入字体。
  ///
  /// 两种方式都按「左上角」定位，PDF 侧会自动换算到基线。
  void _paintText(Canvas canvas, TextPainter tp, Offset at) {
    if (canvas is VectorTextSink) {
      final span = tp.text;
      final style = span?.style;
      final baseline = tp.computeDistanceToActualBaseline(TextBaseline.alphabetic);
      (canvas as VectorTextSink).text(
        span?.toPlainText() ?? '',
        at.dx,
        at.dy + baseline,
        style?.fontSize ?? 10,
        style?.color ?? _ink,
      );
      return;
    }
    tp.paint(canvas, at);
  }

  @override
  bool shouldRepaint(covariant _ScorePainter oldDelegate) =>
      oldDelegate.system != system ||
      oldDelegate.seconds != seconds ||
      oldDelegate.hot != hot ||
      oldDelegate.draggingStart != draggingStart ||
      oldDelegate.layout.width != layout.width ||
      oldDelegate.layout.totalBars != layout.totalBars;
}

/// 供外部判断调号的工具方法（测试用）。
String describeKeySignature(String key) {
  final sig = _KeySig.parse(key);
  if (sig.count == 0) return '无升降号';
  return '${sig.count} 个${sig.flat ? '降' : '升'}号';
}

/// 打印/导出用的谱面布局：与屏幕共用同一套排版与绘制代码（[printMode] 只把
/// 墨色反转、关掉游标），因此导出的 PDF 与屏幕看到的是同一张谱。
class ScorePrintLayout {
  ScorePrintLayout._(this._layout);

  factory ScorePrintLayout.build(Song song, double width) =>
      ScorePrintLayout._(_ScoreLayout.build(song, width));

  final _ScoreLayout _layout;

  double get width => _layout.width;

  int get systems => _layout.systems;

  /// 单行谱表高度。
  double get rowHeight => _kSystemHeight;

  /// 行距（行高 + 间隔）。
  double get rowStep => _kSystemHeight + _kSystemGap;

  bool get isEmpty => _layout.totalBars <= 0;

  /// 在 [canvas] 上画出第 [index] 行，原点为该行左上角。
  void paintSystem(Canvas canvas, int index) {
    if (index < 0 || index >= systems) return;
    _ScorePainter(
      layout: _layout,
      system: index,
      seconds: -1,
      hot: false,
      printMode: true,
    ).paint(canvas, Size(_layout.width, _kSystemHeight));
  }

  /// 整首谱需要的高度（不含页眉页脚）。
  double get contentHeight => systems * rowStep - (rowStep - rowHeight);
}
