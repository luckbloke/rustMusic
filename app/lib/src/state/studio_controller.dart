import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import '../models/harmony_settings.dart';
import '../models/mix_settings.dart';
import '../models/project.dart';
import '../models/song.dart';
import '../models/tts_prosody.dart';
import '../services/library_service.dart';
import '../services/llm_service.dart';
import '../services/native_engine.dart';
import '../services/player_service.dart';
import '../services/settings_service.dart';
import '../services/system_tts_service.dart';
import '../services/tts_service.dart';

const List<String> kStyles = <String>['流行', '民谣', '电子', '摇滚', 'R&B', '国风'];
const List<String> kMoods = <String>['温柔', '思念', '治愈', '热血', '孤独', '浪漫'];
const List<String> kKeys = <String>[
  'C',
  'G',
  'D',
  'A',
  'E',
  'F',
  'Am',
  'Em',
  'Bm',
  'F#m',
  'Dm',
  'Cm',
];

/// 创作页的状态机：负责写词、编曲、云端人声、导出、工程与入库播放。
class StudioController extends ChangeNotifier {
  StudioController({
    required this.engine,
    required this.library,
    required this.settings,
    required this.llm,
    required this.tts,
    required this.systemTts,
    required this.player,
  }) {
    bpm = settings.defaultBpm;
    key = settings.defaultKey;
    vocalEngine = settings.vocalEngine;
  }

  final NativeEngine engine;
  final LibraryService library;
  final SettingsService settings;
  final LlmService llm;
  final TtsService tts;
  final SystemTtsService systemTts;
  final PlayerService player;

  final TextEditingController topicController = TextEditingController(
    text: '晚风与星光',
  );
  final TextEditingController titleController = TextEditingController();
  final TextEditingController lyricsController = TextEditingController();

  String style = '流行';
  String styleSecond = '';
  double styleMix = 0;
  String mood = '温柔';
  String key = 'C';
  int bpm = 92;
  bool vocal = true;
  String vocalEngine = 'synth';
  int seed = DateTime.now().millisecondsSinceEpoch % 1000000;
  final List<String> keywords = <String>['晚风', '星光'];

  /// 调音台与和弦编辑（写入工程文件，参与每次渲染）。
  MixSettings mix = const MixSettings();
  List<ChordEdit> chordEdits = const <ChordEdit>[];

  /// 谱面拖拽改音高（写入工程文件，重新渲染时生效）。
  List<MelodyEdit> melodyEdits = const <MelodyEdit>[];

  /// 多声部：主旋律 + 自动和声（按和弦分配）。
  HarmonySettings harmony = const HarmonySettings();

  bool generatingLyrics = false;
  bool composing = false;
  bool exporting = false;
  String? error;
  String? notice;
  String status = '';
  LyricResult? lyrics;
  Song? latest;
  ExportResult? lastExport;
  ProjectFile? lastProject;
  bool usedCloud = false;

  /// 最近一次设备语音实际用的音色（设置页「试听」会回显）。
  String _lastSystemVoice = '';

  /// 上一次合成时设备语音是否不可用（用于状态徽标提示已回退）。
  bool _deviceVoiceDown = false;

  String get lastSystemVoice => _lastSystemVoice;

  /// 流式写词的实时预览（已经从 JSON 增量里整理成可读歌词）。
  String streamingLyrics = '';
  bool streaming = false;
  bool _cancelStreaming = false;

  Timer? _statusTimer;

  String get lyricsText => lyricsController.text;

  bool get busy => generatingLyrics || composing || exporting;

  bool get ttsSelected => vocalEngine == 'tts';

  bool get ttsReady => settings.ttsReady;

  String get styleLabel {
    if (styleSecond.isEmpty || styleMix <= 0.02) return style;
    return '$style×$styleSecond ${(styleMix * 100).round()}%';
  }

  String get vocalEngineLabel {
    if (!vocal) return '纯器乐';
    switch (vocalEngine) {
      case 'tts':
        return settings.ttsBackend == 'system' ? '设备语音人声' : '云端 TTS 人声';
      case 'hifi':
        return settings.voiceModel.isEmpty ? '高保真本地人声' : '高保真 · 音色包';
      case 'onnx':
        return settings.voiceModel.isEmpty ? 'ONNX 歌声模型' : 'ONNX 歌声 · 音色包';
      case 'soulx':
        return 'SoulX 歌声 · ${settings.soulxSteps} 步';
      default:
        return '本地共振峰人声';
    }
  }

  String get engineBadge {
    if (exporting) return '导出中';
    if (composing) {
      return (vocal && vocalEngine == 'tts' && settings.ttsReady)
          ? (settings.ttsBackend == 'system' ? '设备人声合成中' : '云端人声合成中')
          : '编曲渲染中';
    }
    if (generatingLyrics) {
      return streaming ? '云端流式写词中' : (usedCloud ? '云端作词中' : '本地作词中');
    }
    if (settings.ttsReady && vocalEngine == 'tts') {
      if (settings.ttsBackend == 'system' && _deviceVoiceDown) {
        return '设备语音不可用 · 本地高保真';
      }
      return settings.ttsBackend == 'system' ? '设备语音 + 本地引擎' : '云端 TTS + 本地引擎';
    }
    if (vocalEngine == 'hifi') {
      return '高保真本地引擎';
    }
    if (vocalEngine == 'onnx') {
      return 'ONNX 歌声模型';
    }
    if (vocalEngine == 'soulx') {
      return 'SoulX 九图歌声';
    }
    return settings.cloudReady ? '云端 + 本地双引擎' : '本地 AI 引擎';
  }

  String get progressHint {
    if (exporting) {
      return '正在写出文件，分轨导出通常需要 1–2 分钟';
    }
    if (composing &&
        vocal &&
        vocalEngine == 'tts' &&
        settings.ttsReady &&
        !_deviceVoiceDown) {
      return settings.ttsBackend == 'system'
          ? '逐行设备语音合成 → Rust 时间对齐 → 混音编码'
          : '逐行云端合成 → Rust 时间对齐 → 混音编码';
    }
    return '本地 Rust 引擎渲染，通常需要 10–40 秒';
  }

  void setStyle(String value) {
    style = value;
    if (styleSecond == value) {
      styleSecond = '';
      styleMix = 0;
    }
    notifyListeners();
  }

  void setStyleSecond(String value) {
    styleSecond = value;
    if (value.isEmpty) {
      styleMix = 0;
    } else if (styleMix < 0.05) {
      styleMix = 0.3;
    }
    notifyListeners();
  }

  void setStyleMix(double value) {
    styleMix = value.clamp(0.0, 1.0);
    notifyListeners();
  }

  void setMood(String value) {
    mood = value;
    notifyListeners();
  }

  void setKey(String value) {
    key = value;
    notifyListeners();
  }

  void setBpm(int value) {
    bpm = value.clamp(50, 180);
    notifyListeners();
  }

  void setVocal(bool value) {
    vocal = value;
    notifyListeners();
  }

  Future<void> setVocalEngine(String value) async {
    vocalEngine = value;
    notifyListeners();
    await settings.setVocalEngine(value);
  }

  void setMix(MixSettings value) {
    mix = value;
    notifyListeners();
  }

  void setHarmony(HarmonySettings value) {
    harmony = value;
    notifyListeners();
  }

  void setChordEdits(List<ChordEdit> value) {
    chordEdits = List<ChordEdit>.unmodifiable(value);
    notifyListeners();
  }

  /// 谱面拖拽改音高：同一位置重复拖拽时覆盖旧编辑。
  /// 立刻更新 [latest] 的旋律数据（谱面/钢琴卷帘即时可见），
  /// 音频本身要「重新渲染」才会按新音高重唱。
  void editMelodyPitch(double startSecs, int midi) {
    final next = <MelodyEdit>[
      for (final e in melodyEdits)
        if ((e.startSecs - startSecs).abs() > 0.02) e,
      MelodyEdit(startSecs: startSecs, midi: midi),
    ];
    melodyEdits = List<MelodyEdit>.unmodifiable(next);
    final current = latest;
    if (current != null) {
      latest = current.copyWith(
        melody: <NoteEvent>[
          for (final n in current.melody)
            (n.start - startSecs).abs() <= 0.02
                ? NoteEvent(
                    midi: midi,
                    start: n.start,
                    end: n.end,
                    syllable: n.syllable,
                    section: n.section,
                    velocity: n.velocity,
                  )
                : n,
        ],
        harmony: const <NoteEvent>[],
      );
    }
    notifyListeners();
  }

  void randomizeSeed() {
    seed = math.Random().nextInt(999999);
    notifyListeners();
  }

  void addKeyword(String raw) {
    final value = raw.trim().replaceAll(RegExp(r'[,，、;；\s]+'), '');
    if (value.isEmpty) return;
    if (keywords.contains(value)) return;
    if (keywords.length >= 6) {
      notice = '最多保留 6 个关键词';
      notifyListeners();
      return;
    }
    keywords.add(value);
    notifyListeners();
  }

  void removeKeyword(String value) {
    keywords.remove(value);
    notifyListeners();
  }

  void clearMessages() {
    error = null;
    notice = null;
    notifyListeners();
  }

  /// 停止流式写词。下一次收到 SSE 增量时生效。
  void cancelStreamingLyrics() {
    if (!generatingLyrics) return;
    _cancelStreaming = true;
    status = '正在停止…';
    notifyListeners();
  }

  Future<void> generateLyrics({bool preferCloud = true}) async {
    if (busy) return;
    generatingLyrics = true;
    streaming = false;
    streamingLyrics = '';
    _cancelStreaming = false;
    error = null;
    notice = null;
    usedCloud = false;
    status = '正在捕捉意象…';
    notifyListeners();

    final topic = topicController.text.trim();
    final title = titleController.text.trim();

    try {
      LyricResult? result;
      if (preferCloud && settings.cloudReady) {
        usedCloud = true;
        streaming = true;
        status = '云端作词人正在落笔…';
        notifyListeners();
        try {
          result = await llm.generateLyricsStream(
            baseUrl: settings.llmBaseUrl,
            apiKey: settings.llmApiKey,
            model: settings.llmModel,
            topic: topic,
            title: title,
            mood: mood,
            style: styleLabel,
            keywords: keywords,
            seed: seed,
            onPartial: (String partial) {
              streamingLyrics = _lyricPreview(partial);
              notifyListeners();
            },
            isCancelled: () => _cancelStreaming,
          );
        } catch (cloudError) {
          if (_cancelStreaming) {
            notice = '已停止生成';
            status = '';
            return;
          }
          streaming = false;
          streamingLyrics = '';
          notice = '流式写词失败，尝试普通云端写词：$cloudError';
          status = '云端作词人正在重试…';
          notifyListeners();
          try {
            result = await llm.generateLyrics(
              baseUrl: settings.llmBaseUrl,
              apiKey: settings.llmApiKey,
              model: settings.llmModel,
              topic: topic,
              title: title,
              mood: mood,
              style: styleLabel,
              keywords: keywords,
              seed: seed,
            );
          } catch (secondError) {
            usedCloud = false;
            notice = '云端写词失败，已切换本地引擎：$secondError';
            status = '本地 AI 正在补写…';
            notifyListeners();
            result = await engine.generateLyrics(
              topic: topic,
              title: title,
              mood: mood,
              style: styleLabel,
              keywords: keywords,
              seed: seed,
            );
          }
        }
      } else {
        result = await engine.generateLyrics(
          topic: topic,
          title: title,
          mood: mood,
          style: styleLabel,
          keywords: keywords,
          seed: seed,
        );
      }

      lyrics = result;
      if (titleController.text.trim().isEmpty) {
        titleController.text = result.title;
      }
      lyricsController.text = result.fullText;
      status = result.engine.startsWith('cloud') ? '云端歌词已就绪' : '本地歌词已就绪';
    } catch (failure) {
      if (_cancelStreaming) {
        notice = '已停止生成';
        status = '';
      } else {
        error = '写词失败：$failure';
        status = '';
      }
    } finally {
      generatingLyrics = false;
      streaming = false;
      streamingLyrics = '';
      _cancelStreaming = false;
      notifyListeners();
    }
  }

  /// 从增量 JSON 里提取已经生成的段落与歌词行，给用户一个可读的实时预览。
  static String _lyricPreview(String raw) {
    final out = StringBuffer();
    final sectionRegex = RegExp(
      r'"name"\s*:\s*"((?:[^"\\]|\\.)*)"[\s\S]*?"lines"\s*:\s*\[([\s\S]*?)(?:\]|$)',
    );
    final stringRegex = RegExp(r'"((?:[^"\\]|\\.)*)"');
    for (final match in sectionRegex.allMatches(raw)) {
      final name = _decodeJsonString('"${match.group(1) ?? ''}"');
      final body = match.group(2) ?? '';
      if (name.isNotEmpty) out.writeln('[$name]');
      for (final token in stringRegex.allMatches(body)) {
        final line = _decodeJsonString(token.group(0)!);
        if (line.trim().isNotEmpty) out.writeln(line);
      }
      out.writeln();
    }
    if (out.isEmpty) {
      final plain = raw.replaceAll(RegExp(r'[{}\[\]]'), '').trim();
      if (plain.isNotEmpty) {
        return plain.length > 500 ? plain.substring(plain.length - 500) : plain;
      }
    }
    return out.toString().trimRight();
  }

  static String _decodeJsonString(String token) {
    try {
      final decoded = jsonDecode(token);
      return decoded is String ? decoded : token;
    } catch (_) {
      return token.replaceAll('"', '');
    }
  }

  Future<Song?> compose() async {
    if (busy) return null;
    final text = lyricsController.text.trim();
    if (text.isEmpty) {
      error = '请先让 AI 写一段歌词，或手动输入歌词';
      notifyListeners();
      return null;
    }
    final dir = library.songsDirPath;
    if (dir == null) {
      error = '歌曲目录尚未准备好，请稍后重试';
      notifyListeners();
      return null;
    }

    composing = true;
    error = null;
    notice = null;
    _startStatusRotation();
    notifyListeners();

    final title = titleController.text.trim().isEmpty
        ? (lyrics?.title ?? '未命名')
        : titleController.text.trim();

    try {
      // 先决定这次到底用哪种人声。设备语音后端最容易「设置里是开的、
      // 引擎却起不来」，所以合成前先探测一次；不可用就直接回退本地高保真，
      // 而不是渲染完再丢一句错误、让用户听到半成品。
      var voiceEngine = vocalEngine;
      String? fallbackNotice;
      _deviceVoiceDown = false;
      if (vocal && vocalEngine == 'tts') {
        if (!settings.ttsReady) {
          voiceEngine = 'synth';
          fallbackNotice = settings.ttsBackend == 'system'
              ? '设备语音未开启，本次使用本地合成人声'
              : '未配置云端 TTS，本次使用本地合成人声';
        } else if (settings.ttsBackend == 'system') {
          status = '正在检测设备语音…';
          notifyListeners();
          final st = await systemTts.status(engine: settings.ttsSystemEngine);
          if (!st.available) {
            voiceEngine = 'hifi';
            _deviceVoiceDown = true;
            fallbackNotice = st.error.isEmpty
                ? '设备语音引擎不可用，已自动改用本地高保真人声'
                : '设备语音引擎不可用（${st.error}），已自动改用本地高保真人声';
          } else if (st.needsData) {
            voiceEngine = 'hifi';
            _deviceVoiceDown = true;
            fallbackNotice = '设备语音缺中文语音包，已自动改用本地高保真人声';
          }
        }
      }
      final ttsActive = vocal && voiceEngine == 'tts';
      var song = await engine.compose(
        title: title,
        lyrics: text,
        style: style,
        mood: mood,
        key: key,
        bpm: bpm,
        seed: seed,
        outputDir: dir,
        vocal: vocal,
        secondaryStyle: styleSecond,
        styleMix: styleMix,
        vocalEngine: voiceEngine,
        mix: mix,
        chordEdits: chordEdits,
        melodyEdits: melodyEdits,
        voiceModel: settings.voiceModel,
        voiceModelsDir: library.voiceModelsDirPath ?? '',
        voiceDiffSteps: settings.soulxSteps,
        harmony: vocal ? harmony : const HarmonySettings(mode: 'off'),
      );

      if (vocal && vocalEngine == 'tts') {
        if (!ttsActive) {
          notice = fallbackNotice ?? '本次使用本地合成人声';
        } else {
          final mixed = await _applyTts(song, dir);
          if (mixed != null) song = mixed;
        }
      }

      await library.add(song);
      latest = song;
      status = '渲染完成 · ${song.durationLabel}';
      await player.playSong(song, queue: library.songs);
      return song;
    } catch (failure) {
      error = '编曲失败：$failure';
      status = '';
      return null;
    } finally {
      composing = false;
      _statusTimer?.cancel();
      _statusTimer = null;
      notifyListeners();
    }
  }

  /// 逐行合成真人语音（设备 TTS 或云端接口），再交给 Rust 做时间对齐、混音与重新编码。
  /// 逐行音频会长期保留在作品自己的目录里，供「导出人声分轨」重新拼轨。
  ///
  /// 开启「朗读韵律」后，一行会按标点拆成若干短语分别合成：
  /// 每个短语只占自己的说话时间，段间空白就是真正的换气停顿；
  /// 语速/音高按段落能量微调，云端还能带一句情感指令。
  Future<Song?> _applyTts(Song base, String outputDir) async {
    final lines = base.timeline
        .where(
          (LineTiming line) =>
              line.text.trim().isNotEmpty && line.end > line.start + 0.2,
        )
        .toList();
    if (lines.isEmpty) return null;

    late final Directory dir;
    try {
      dir = await library.ttsLineDirectory(title: base.title, seed: base.seed);
    } catch (failure) {
      notice = '无法准备 TTS 分轨目录：$failure';
      return null;
    }

    final phrases = await _planPhrases(base, lines);
    final staged = <TtsMixLine>[];
    final manifestLines = <Map<String, dynamic>>[];
    var failures = 0;
    var firstError = '';
    final backend = settings.ttsBackend == 'system' ? '设备' : '云端';
    // 设备语音先自检一次：引擎起不来就别白跑几十行合成再失败，
    // 直接把「为什么」摆到用户面前（设置页有「诊断」能看逐引擎明细）。
    if (settings.ttsBackend == 'system') {
      final st = await systemTts.status(engine: settings.ttsSystemEngine);
      if (!st.available) {
        notice = st.error.isEmpty
            ? '设备语音不可用：没有找到可用的语音引擎'
            : '设备语音不可用：${st.error}';
        return null;
      }
      if (st.needsData) {
        notice =
            '设备语音缺中文语音包，合成会没有声音。'
            '请到 设置 → 设备语音 → 安装语音包，或改用云端合成。';
        return null;
      }
    }
    // SSML 整行合成：停顿用 <break> 写进音频，替换「窗口留白」的死气口。
    // 只在设备后端 + 引擎支持 SSML + 设置开启时启用。
    final ssmlMode =
        settings.ttsBackend == 'system' &&
        settings.ttsSsml &&
        settings.prosody.enabled &&
        await _deviceSsmlSupported();
    var index = 0;
    try {
      var i = 0;
      while (i < phrases.length) {
        final phrase = phrases[i];
        // 同一行的短语在 SSML 模式下合并成一次合成。
        var j = i + 1;
        if (ssmlMode) {
          while (j < phrases.length && phrases[j].line == phrase.line) {
            j++;
          }
        }
        final group = phrases.sublist(i, j);
        status =
            '$backend人声合成 ${index + 1}/${ssmlMode ? _lineCount(phrases) : phrases.length}';
        notifyListeners();
        try {
          final File file;
          final double segStart;
          final double segEnd;
          final bool viaSsml;
          if (group.length > 1) {
            final r = await _synthesizeLineSsml(group, index, dir, base);
            file = r.$1;
            segStart = group.first.start;
            segEnd = group.last.end;
            viaSsml = r.$2;
          } else {
            file = await _synthesizePhrase(phrase, index, dir, base);
            segStart = phrase.start;
            segEnd = phrase.end;
            viaSsml = false;
          }
          staged.add(TtsMixLine(path: file.path, start: segStart, end: segEnd));
          manifestLines.add(<String, dynamic>{
            'index': index,
            'line': phrase.line,
            'text': group.map((g) => g.text).join(),
            'start': segStart,
            'end': segEnd,
            'speed': phrase.speed,
            'pitch': phrase.pitch,
            'pause_after_ms': viaSsml
                ? group.fold<int>(0, (int s, g) => s + g.pauseAfterMs)
                : phrase.pauseAfterMs,
            'ssml': viaSsml,
            'file': p.basename(file.path),
          });
        } catch (failure) {
          failures++;
          if (firstError.isEmpty) firstError = '$failure';
        }
        index++;
        i = j;
      }

      if (staged.isEmpty) {
        notice = settings.ttsBackend == 'system'
            ? '设备语音全部合成失败：$firstError'
            : '云端人声全部合成失败，已保留本地引导人声';
        await _cleanupDir(dir.path);
        return null;
      }

      status = '正在对齐并混入人声…';
      notifyListeners();
      final mixed = await engine.mixVocals(
        masterPath: base.filePath,
        outputDir: outputDir,
        title: base.title,
        lines: staged,
        gain: settings.ttsGain,
      );
      try {
        final guide = File(base.filePath);
        if (await guide.exists()) {
          await guide.delete();
        }
      } catch (_) {
        // The guide can stay on disk if it is locked; metadata already moved on.
      }
      if (failures > 0) {
        notice =
            '$failures 段$backend人声合成失败，'
            '已用引导人声补齐${firstError.isEmpty ? '' : '（$firstError）'}';
      }
      await File(p.join(dir.path, 'lines.json')).writeAsString(
        jsonEncode(<String, dynamic>{
          'version': 2,
          'title': base.title,
          'seed': base.seed,
          'gain': settings.ttsGain,
          'duration_secs': mixed.durationSecs,
          'backend': settings.ttsBackend,
          'prosody': settings.prosody.toJson(),
          'lines': manifestLines,
        }),
        flush: true,
      );
      return base.copyWith(
        filePath: mixed.path,
        fileName: p.basename(mixed.path),
        engine: '${base.engine}+tts',
        sizeBytes: mixed.sizeBytes,
        durationSecs: mixed.durationSecs,
        ttsStemDir: dir.path,
      );
    } catch (failure) {
      notice = '云端人声混音失败，已保留本地引导人声：$failure';
      await _cleanupDir(dir.path);
      return null;
    }
  }

  /// 把时间轴上的歌词行规划成「短语 + 停顿」。
  ///
  /// 关闭韵律时退化成「一行一段」，行为与旧版完全一致。
  Future<List<TtsPhrase>> _planPhrases(
    Song base,
    List<LineTiming> lines,
  ) async {
    if (!settings.prosody.enabled) {
      return _perLinePhrases(lines);
    }
    final kindByName = <String, String>{
      for (final section in base.sections) section.name: section.kind,
    };
    try {
      final plan = await engine.ttsPlan(
        lines: <Map<String, dynamic>>[
          for (final line in lines)
            <String, dynamic>{
              'text': line.text,
              'start': line.start,
              'end': line.end,
              'section': line.section,
              'kind': kindByName[line.section] ?? '',
            },
        ],
        settings: settings.prosody,
        mood: base.mood,
      );
      if (plan.phrases.isEmpty) {
        notice = '分句结果为空，已按整行合成';
        return _perLinePhrases(lines);
      }
      status = '已分句 · ${plan.summary}';
      return plan.phrases;
    } catch (failure) {
      notice = '分句失败，已按整行合成：$failure';
      return _perLinePhrases(lines);
    }
  }

  /// 退化成「一行一段」：关闭韵律或分句失败时使用，行为与旧版一致。
  List<TtsPhrase> _perLinePhrases(List<LineTiming> lines) => <TtsPhrase>[
    for (var i = 0; i < lines.length; i++)
      TtsPhrase(
        line: i,
        index: 0,
        text: lines[i].text,
        start: lines[i].start,
        end: lines[i].end,
        speed: 1,
        pitch: 1,
        pauseAfterMs: 0,
        section: lines[i].section,
        energy: 0.5,
        instruction: '',
      ),
  ];

  /// 设备引擎是否支持 SSML：只信已知的友好引擎名单（Google TTS 等）。
  /// 探测结果缓存住，一次导出只查一次。
  bool? _ssmlCache;
  Future<bool> _deviceSsmlSupported() async {
    if (_ssmlCache != null) return _ssmlCache!;
    try {
      final status = await systemTts.status(engine: settings.ttsSystemEngine);
      return _ssmlCache = ssmlLikelySupported(status.engine);
    } catch (_) {
      return _ssmlCache = false;
    }
  }

  /// 旋律音高的中位数（音高轮廓的基准）。
  int _medianMelodyMidi(Song song) {
    final midis = song.melody.map((NoteEvent n) => n.midi).toList()..sort();
    if (midis.isEmpty) return 60;
    return midis[midis.length ~/ 2];
  }

  /// 设备 TTS 的音高轮廓：把短语带到它对应的旋律音上。
  ///
  /// 设备 TTS 本质是「朗读」，只会平着说；这里按每个短语对应的旋律音
  /// 相对全曲中位音高的距离，用引擎的 setPitch 做乘性升降
  /// （Android `setPitch(2.0)` ≈ 升八度），听感上就有了旋律起伏，
  /// 不再是一马平川的播音腔。找不到对应旋律音时返回 1.0。
  double _pitchContour(Song song, TtsPhrase phrase) {
    if (song.melody.isEmpty) return 1.0;
    NoteEvent? best;
    var bestDist = 0.75;
    for (final NoteEvent n in song.melody) {
      final d = (n.start - phrase.start).abs();
      if (d < bestDist) {
        bestDist = d;
        best = n;
      }
    }
    if (best == null) return 1.0;
    final delta = best.midi - _medianMelodyMidi(song);
    if (delta == 0) return 1.0;
    return math.pow(2.0, delta / 12.0).clamp(0.62, 1.75).toDouble();
  }

  /// 同一行有多少个短语（SSML 模式下的进度分母）。
  int _lineCount(List<TtsPhrase> phrases) {
    var lines = 0;
    var last = -1;
    for (final phrase in phrases) {
      if (phrase.line != last) {
        lines++;
        last = phrase.line;
      }
    }
    return lines;
  }

  /// 把一行短语用 SSML 一次合成成 WAV。
  ///
  /// 停顿（`<break>`）与逐短语语速音高（`<prosody>`）都写进音频本体；
  /// 引擎拒收 SSML 或合成失败时，回退成纯文本整行再试一次，
  /// 返回 `viaSsml=false` 告诉调用方这行没有「内嵌停顿」。
  Future<(File, bool)> _synthesizeLineSsml(
    List<TtsPhrase> phrases,
    int index,
    Directory dir,
    Song song,
  ) async {
    final tag = index.toString().padLeft(3, '0');
    final file = File(p.join(dir.path, 'line_$tag.wav'));
    // 音高轮廓写进 SSML 的 <prosody pitch>：每个短语跟到自己的旋律音上。
    final scaled = <TtsPhrase>[
      for (final TtsPhrase ph in phrases)
        TtsPhrase(
          line: ph.line,
          index: ph.index,
          text: ph.text,
          start: ph.start,
          end: ph.end,
          speed: ph.speed,
          pitch: ph.pitch * _pitchContour(song, ph),
          pauseAfterMs: ph.pauseAfterMs,
          section: ph.section,
          energy: ph.energy,
          instruction: ph.instruction,
        ),
    ];
    final result = await systemTts.synthesize(
      text: buildLineSsml(scaled),
      path: file.path,
      rate: settings.ttsRate,
      pitch: settings.ttsPitch,
      voice: settings.ttsSystemVoice,
      engine: settings.ttsSystemEngine,
    );
    if (result.ok) {
      if (result.voice.isNotEmpty) _lastSystemVoice = result.voice;
      return (file, true);
    }
    // 回退：纯文本整行（停顿退回窗口留白），至少保证能出声。
    final first = scaled.first;
    final fallback = await systemTts.synthesize(
      text: phrases.map((g) => g.text).join(),
      path: file.path,
      rate: (settings.ttsRate * first.speed).clamp(0.5, 2.0),
      pitch: (settings.ttsPitch * first.pitch).clamp(0.6, 1.6),
      voice: settings.ttsSystemVoice,
      engine: settings.ttsSystemEngine,
    );
    if (!fallback.ok) {
      throw TtsException(fallback.error.isEmpty ? '设备语音合成失败' : fallback.error);
    }
    return (file, false);
  }

  /// 把一个短语合成成文件：设备语音产出 WAV，云端 TTS 产出 MP3。
  ///
  /// 两条路径的产物都交给 Rust 的 `mn_mix_vocals` / `mn_assemble_tts`，
  /// 后者会自动按文件头选择 WAV / MP3 解码器。
  Future<File> _synthesizePhrase(
    TtsPhrase phrase,
    int index,
    Directory dir,
    Song song,
  ) async {
    final tag = index.toString().padLeft(3, '0');
    if (settings.ttsBackend == 'system') {
      final file = File(p.join(dir.path, 'phr_$tag.wav'));
      final result = await systemTts.synthesize(
        text: phrase.text,
        path: file.path,
        rate: (settings.ttsRate * phrase.speed).clamp(0.5, 2.0),
        pitch: (settings.ttsPitch * phrase.pitch * _pitchContour(song, phrase))
            .clamp(0.6, 1.6),
        voice: settings.ttsSystemVoice,
        engine: settings.ttsSystemEngine,
      );
      if (!result.ok) {
        throw TtsException(result.error.isEmpty ? '设备语音合成失败' : result.error);
      }
      if (result.voice.isNotEmpty) {
        _lastSystemVoice = result.voice;
      }
      return file;
    }
    final bytes = await tts.synthesize(
      baseUrl: settings.ttsBaseUrl,
      apiKey: settings.ttsApiKey,
      model: settings.ttsModel,
      voice: settings.ttsVoice,
      text: phrase.text,
      speed: phrase.speed.clamp(0.5, 2.0),
      instructions: settings.prosody.instructions ? phrase.instruction : '',
    );
    final file = File(p.join(dir.path, 'phr_$tag.mp3'));
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  Future<void> _cleanupDir(String dirPath) async {
    try {
      final dir = Directory(dirPath);
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    } catch (_) {
      // Keep the files if another process is using them.
    }
  }

  Future<Map<String, dynamic>?> _readTtsManifest(String dirPath) async {
    if (dirPath.trim().isEmpty) return null;
    try {
      final file = File(p.join(dirPath, 'lines.json'));
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } catch (_) {
      return null;
    }
  }

  List<TtsMixLine> _linesFromManifest(
    Map<String, dynamic> manifest,
    String dir,
  ) {
    final raw = (manifest['lines'] as List?) ?? const [];
    return raw
        .whereType<Map>()
        .map((Map item) {
          final map = Map<String, dynamic>.from(item);
          return TtsMixLine(
            path: p.join(dir, (map['file'] ?? '').toString()),
            start: (map['start'] as num?)?.toDouble() ?? 0,
            end: (map['end'] as num?)?.toDouble() ?? 0,
          );
        })
        .where((TtsMixLine line) => line.path.trim().isNotEmpty)
        .toList();
  }

  // ------------------------------------------------------------------ export

  Future<ExportResult?> exportMidi(Song song) => _export(song, 'midi');

  Future<ExportResult?> exportStems(Song song) => _export(song, 'stems');

  Future<ExportResult?> _export(Song song, String kind) async {
    if (busy) return null;
    final root = library.exportsDirPath;
    if (root == null) {
      error = '导出目录尚未准备好';
      notifyListeners();
      return null;
    }
    exporting = true;
    error = null;
    notice = null;
    status = kind == 'midi' ? '正在生成 MIDI…' : '正在渲染 5 组分轨…';
    notifyListeners();

    final outDir = p.join(root, '${_slug(song.title)}_$kind');
    try {
      final request = song.toComposeRequest(outputDir: outDir);
      // 云端人声无法写进本地 WAV 分轨，改用高保真本地人声保证每条轨道独立可用。
      if ((request['vocal_engine'] ?? '') == 'tts') {
        request['vocal_engine'] = 'hifi';
      }
      request['voice_models_dir'] = library.voiceModelsDirPath ?? '';
      request['voice_diff_steps'] = settings.soulxSteps;
      final result = await engine.export(
        request: request,
        kind: kind,
        outputDir: outDir,
      );
      lastExport = result;
      status = '已导出 ${result.files.length} 个文件';
      return result;
    } catch (failure) {
      error = '导出失败：$failure';
      status = '';
      return null;
    } finally {
      exporting = false;
      notifyListeners();
    }
  }

  /// 导出云端 TTS 人声分轨：逐行 MP3 + 按时间轴拼好的整轨 WAV + timeline.json。
  Future<ExportResult?> exportTtsStem(Song song) async {
    if (busy) return null;
    final root = library.exportsDirPath;
    if (root == null) {
      error = '导出目录尚未准备好';
      notifyListeners();
      return null;
    }
    final manifest = await _readTtsManifest(song.ttsStemDir);
    if (manifest == null) {
      error = '该作品没有保留云端人声分轨。请重新生成云端 TTS 版本后再导出。';
      notifyListeners();
      return null;
    }
    final lines = _linesFromManifest(
      manifest,
      song.ttsStemDir,
    ).where((TtsMixLine line) => File(line.path).existsSync()).toList();
    if (lines.isEmpty) {
      error = '逐行人声文件已丢失，无法拼轨';
      notifyListeners();
      return null;
    }

    exporting = true;
    error = null;
    notice = null;
    status = '正在拼装云端人声分轨…';
    notifyListeners();

    final outDir = p.join(root, '${_slug(song.title)}_tts_stem');
    try {
      await Directory(outDir).create(recursive: true);
      final copied = <Map<String, dynamic>>[];
      for (var i = 0; i < lines.length; i++) {
        final source = File(lines[i].path);
        final name = p.basename(source.path);
        await source.copy(p.join(outDir, name));
        copied.add(<String, dynamic>{
          'index': i,
          'name': name,
          'start': lines[i].start,
          'end': lines[i].end,
        });
      }
      final gain = (manifest['gain'] as num?)?.toDouble() ?? settings.ttsGain;
      final stem = await engine.assembleTtsStem(
        outputDir: outDir,
        title: song.title,
        durationSecs: song.durationSecs,
        lines: lines,
        gain: gain,
      );
      final timeline = File(p.join(outDir, 'timeline.json'));
      await timeline.writeAsString(
        jsonEncode(<String, dynamic>{
          'title': song.title,
          'duration_secs': song.durationSecs,
          'sample_rate': 44100,
          'lines': copied,
        }),
        flush: true,
      );
      final files = <ExportFile>[
        ExportFile(
          kind: 'vocal',
          label: '云端人声',
          name: p.basename(stem.path),
          path: stem.path,
          sizeBytes: stem.sizeBytes,
          durationSecs: stem.durationSecs,
        ),
        for (final entry in copied)
          ExportFile(
            kind: 'tts_line',
            label: '逐行',
            name: (entry['name'] ?? '').toString(),
            path: p.join(outDir, (entry['name'] ?? '').toString()),
            sizeBytes: File(p.join(outDir, (entry['name'] ?? '').toString()))
                .lengthSync(),
            durationSecs:
                ((entry['end'] as num?)?.toDouble() ?? 0) -
                ((entry['start'] as num?)?.toDouble() ?? 0),
          ),
        ExportFile(
          kind: 'timeline',
          label: '时间轴',
          name: 'timeline.json',
          path: timeline.path,
          sizeBytes: timeline.lengthSync(),
          durationSecs: song.durationSecs,
        ),
      ];
      final result = ExportResult(
        title: song.title,
        style: song.styleLabel,
        bpm: song.bpm,
        seed: song.seed,
        dir: outDir,
        files: files,
      );
      lastExport = result;
      status = '已导出 ${files.length} 个文件';
      return result;
    } catch (failure) {
      error = '导出云端人声分轨失败：$failure';
      status = '';
      return null;
    } finally {
      exporting = false;
      notifyListeners();
    }
  }

  /// 按新的混音/和弦参数重新渲染一首作品。
  /// 云端 TTS 作品会复用已保存的逐行音频，无需再次联网。
  Future<Song?> rerender(
    Song song, {
    MixSettings? nextMix,
    List<ChordEdit>? nextEdits,
    HarmonySettings? nextHarmony,
  }) async {
    if (busy) return null;
    final dir = library.songsDirPath;
    if (dir == null) {
      error = '歌曲目录尚未准备好，请稍后重试';
      notifyListeners();
      return null;
    }
    final targetMix = nextMix ?? mix;
    final edits = nextEdits ?? chordEdits;
    final targetHarmony = nextHarmony ?? song.harmonySettings;

    composing = true;
    error = null;
    notice = null;
    _startStatusRotation();
    notifyListeners();

    try {
      final manifest = await _readTtsManifest(song.ttsStemDir);
      final cachedLines = manifest == null
          ? <TtsMixLine>[]
          : _linesFromManifest(manifest, song.ttsStemDir);
      final wantsTts = song.vocalEngine == 'tts';
      final useCached = wantsTts && cachedLines.isNotEmpty;
      if (wantsTts && !useCached) {
        notice = '没有找到逐行人声缓存，本次使用本地高保真人声重渲染';
      }
      var fresh = await engine.compose(
        title: song.title,
        lyrics: song.lyrics,
        style: song.style,
        secondaryStyle: song.secondaryStyle,
        styleMix: song.styleMix,
        mood: song.mood,
        key: song.key,
        bpm: song.bpm,
        seed: song.seed,
        outputDir: dir,
        vocal: song.lyrics.trim().isNotEmpty,
        vocalEngine: wantsTts ? (useCached ? 'tts' : 'hifi') : song.vocalEngine,
        mix: targetMix,
        chordEdits: edits,
        melodyEdits: melodyEdits,
        voiceModel: song.voiceModel,
        voiceModelsDir: library.voiceModelsDirPath ?? '',
        voiceDiffSteps: settings.soulxSteps,
        harmony: song.lyrics.trim().isNotEmpty
            ? targetHarmony
            : const HarmonySettings(mode: 'off'),
      );

      if (useCached) {
        status = '正在把逐行人声对齐到新伴奏…';
        notifyListeners();
        final mixed = await engine.mixVocals(
          masterPath: fresh.filePath,
          outputDir: dir,
          title: fresh.title,
          lines: cachedLines,
          gain: settings.ttsGain,
        );
        try {
          final guide = File(fresh.filePath);
          if (await guide.exists()) {
            await guide.delete();
          }
        } catch (_) {
          // Ignore locked guide files.
        }
        fresh = fresh.copyWith(
          filePath: mixed.path,
          fileName: p.basename(mixed.path),
          engine: '${fresh.engine}+tts',
          sizeBytes: mixed.sizeBytes,
          durationSecs: mixed.durationSecs,
          ttsStemDir: song.ttsStemDir,
        );
      }

      mix = targetMix;
      chordEdits = List<ChordEdit>.unmodifiable(edits);
      harmony = targetHarmony;
      await library.add(fresh);
      latest = fresh;
      status = '已按新混音重新渲染 · ${fresh.durationLabel}';
      await player.playSong(fresh, queue: library.songs);
      return fresh;
    } catch (failure) {
      error = '重新渲染失败：$failure';
      status = '';
      return null;
    } finally {
      composing = false;
      _statusTimer?.cancel();
      _statusTimer = null;
      notifyListeners();
    }
  }

  // ---------------------------------------------------------------- projects
  /// 保存工程：传入 song 时保存该作品；否则保存创作页当前参数。
  Future<ProjectFile?> saveProject({Song? song}) async {
    try {
      late final String title;
      late final Map<String, dynamic> request;
      if (song != null) {
        title = song.title;
        request = song.toComposeRequest();
        request['output_dir'] = '';
      } else {
        title = titleController.text.trim().isEmpty
            ? (lyrics?.title ?? latest?.title ?? '未命名')
            : titleController.text.trim();
        final text = lyricsController.text.trim().isEmpty
            ? (latest?.lyrics ?? '')
            : lyricsController.text;
        request = <String, dynamic>{
          'title': title,
          'lyrics': text,
          'style': style,
          'secondary_style': styleSecond,
          'style_mix': styleMix,
          'mood': mood,
          'key': key,
          'bpm': bpm,
          'seed': seed,
          'output_dir': '',
          'vocal': vocal,
          'vocal_engine': vocalEngine,
          'mix': mix.toJson(),
          'chord_edits': chordEdits.map((e) => e.toJson()).toList(),
          'melody_edits': melodyEdits.map((e) => e.toJson()).toList(),
          'voice_model': settings.voiceModel,
          'harmony': harmony.toJson(),
        };
      }
      final project = await library.saveProject(
        title: title,
        request: request,
        songId: song?.filePath ?? latest?.filePath ?? '',
      );
      lastProject = project;
      notice = '工程已保存：${project.title}';
      notifyListeners();
      return project;
    } catch (failure) {
      error = '保存工程失败：$failure';
      notifyListeners();
      return null;
    }
  }

  void applyProject(ProjectFile project) {
    final request = project.request;
    String text(String key, String fallback) {
      final value = request[key];
      if (value == null) return fallback;
      final result = value.toString();
      return result.isEmpty ? fallback : result;
    }

    style = text('style', '流行');
    styleSecond = text('secondary_style', '');
    styleMix = ((request['style_mix'] as num?)?.toDouble() ?? 0).clamp(0, 1);
    mood = text('mood', '温柔');
    key = text('key', 'C');
    bpm = ((request['bpm'] as num?)?.toInt() ?? 92).clamp(50, 180);
    seed = (request['seed'] as num?)?.toInt() ?? seed;
    vocal = request['vocal'] != false;
    vocalEngine = text('vocal_engine', 'synth');
    mix = project.mix;
    chordEdits = project.chordEdits;
    melodyEdits = <MelodyEdit>[
      for (final raw in (request['melody_edits'] as List?) ?? const <dynamic>[])
        if (raw is Map) MelodyEdit.fromJson(Map<String, dynamic>.from(raw)),
    ];
    harmony = project.harmony;
    if (project.voiceModel.isNotEmpty) {
      settings.setVoiceModel(project.voiceModel);
    }
    titleController.text = project.title;
    lyricsController.text = text('lyrics', '');
    lyrics = null;
    latest = null;
    usedCloud = false;
    error = null;
    notice = null;
    status = '已载入工程《${project.title}》';
    notifyListeners();
  }

  static String _slug(String raw) {
    final cleaned = raw
        .replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .trim();
    return cleaned.isEmpty ? 'song' : cleaned;
  }

  void _startStatusRotation() {
    const steps = <String>[
      '正在确定调性与和声走向…',
      '铺设鼓组与贝斯律动…',
      '编写主旋律与副歌 hook…',
      '叠加 Pad、Pluck 与氛围声场…',
      '混音、母带与 MP3 编码…',
    ];
    var index = 0;
    status = steps.first;
    _statusTimer?.cancel();
    _statusTimer = Timer.periodic(const Duration(milliseconds: 2400), (_) {
      index = (index + 1) % steps.length;
      status = steps[index];
      notifyListeners();
    });
  }

  @override
  void dispose() {
    _statusTimer?.cancel();
    topicController.dispose();
    titleController.dispose();
    lyricsController.dispose();
    super.dispose();
  }
}
