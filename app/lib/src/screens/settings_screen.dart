import 'dart:io';

import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../services/library_service.dart';
import '../services/llm_service.dart';
import '../services/native_engine.dart';
import '../services/settings_service.dart';
import '../services/system_tts_service.dart';
import '../services/voice_model_downloader.dart';
import '../services/tts_service.dart';
import '../state/studio_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/app_background.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.settings,
    required this.engine,
    required this.library,
  });

  final SettingsService settings;
  final NativeEngine engine;
  final LibraryService library;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final LlmService _llm = LlmService();
  final TtsService _tts = TtsService();
  final SystemTtsService _systemTts = SystemTtsService();
  final AudioPlayer _preview = AudioPlayer();
  SystemTtsStatus? _sysStatus;
  bool _sysLoading = false;
  bool _sysTesting = false;
  late final TextEditingController _baseUrlController;
  late final TextEditingController _apiKeyController;
  late final TextEditingController _modelController;
  late final TextEditingController _ttsBaseUrlController;
  late final TextEditingController _ttsApiKeyController;
  late final TextEditingController _ttsModelController;
  late final TextEditingController _ttsVoiceController;
  late final Future<String> _versionFuture;

  bool _obscureKey = true;
  bool _obscureTtsKey = true;
  bool _testing = false;
  bool _ttsTesting = false;
  String? _testMessage;
  bool _testOk = false;
  String? _ttsMessage;
  bool _ttsOk = false;
  double _ttsGain = 1.0;
  late int _bpm;
  List<VoiceModelPack> _voiceModels = const <VoiceModelPack>[];
  OnnxRuntimeInfo _onnxRuntime = const OnnxRuntimeInfo(
    available: false,
    version: '',
    hint: '',
  );
  LicenseListInfo _licenseList = LicenseListInfo.empty;
  String? _probeMessage;
  bool _probeOk = false;
  bool _loadingModels = false;
  final GlobalKey _modelCardKey = GlobalKey();
  final ScrollController _scroll = ScrollController();
  VoiceModelDownloader? _downloader;
  SoulxDownloader? _soulxDownloader;
  bool _modelBusy = false;
  bool _bundledModel = false;

  /// 设置页各模块的展开状态（默认收起，点标题展开）。
  final Map<String, bool> _expanded = <String, bool>{};

  @override
  void initState() {
    super.initState();
    _baseUrlController = TextEditingController(
      text: widget.settings.llmBaseUrl,
    );
    _apiKeyController = TextEditingController(text: widget.settings.llmApiKey);
    _modelController = TextEditingController(text: widget.settings.llmModel);
    _ttsBaseUrlController = TextEditingController(
      text: widget.settings.ttsBaseUrl,
    );
    _ttsApiKeyController = TextEditingController(
      text: widget.settings.ttsApiKey,
    );
    _ttsModelController = TextEditingController(text: widget.settings.ttsModel);
    _ttsVoiceController = TextEditingController(text: widget.settings.ttsVoice);
    _versionFuture = widget.engine.version();
    _bpm = widget.settings.defaultBpm;
    _ttsGain = widget.settings.ttsGain;
    final dir = widget.library.voiceModelsDirPath;
    if (dir != null) {
      _downloader = VoiceModelDownloader(
        documentsPath: p.dirname(dir),
        engine: widget.engine,
      )..addListener(_onDownloaderChanged);
      _soulxDownloader = SoulxDownloader(
        documentsPath: p.dirname(dir),
        engine: widget.engine,
      )..addListener(_onDownloaderChanged);
    }
    _downloader?.assetsAvailable().then((bool available) {
      if (mounted && available) setState(() => _bundledModel = true);
    });
    _loadVoiceModels();
    _loadSystemTts(refresh: true);
  }

  /// 离线安装包：把 assets 里的模型释放到音色包目录。
  Future<void> _installBundledModel() async {
    final dl = _downloader;
    if (dl == null || _modelBusy) return;
    setState(() => _modelBusy = true);
    final ok = await dl.installFromAssets();
    if (!mounted) return;
    setState(() => _modelBusy = false);
    if (ok) {
      _toast('内置模型已就绪，正在重新扫描音色包…');
      await _loadVoiceModels();
      _revealModels();
    } else {
      _toast('释放失败：${dl.error}');
    }
  }

  void _onDownloaderChanged() {
    if (mounted) setState(() {});
  }

  /// 读取设备语音引擎状态（引擎名、可用语音、中文语音数量）。
  ///
  /// `refresh` 会真的重建一次原生引擎 —— 「初始化失败」不能被缓存成永久结论，
  /// 否则用户装完语音包、换一个引擎之后，界面会一直挂着上次的错误。
  Future<void> _loadSystemTts({bool refresh = false}) async {
    if (_sysLoading) return;
    setState(() => _sysLoading = true);
    final status = await _systemTts.status(
      refresh: refresh,
      engine: widget.settings.ttsSystemEngine,
    );
    if (!mounted) return;
    setState(() {
      _sysStatus = status;
      _sysLoading = false;
      // 引擎这次真起来了（而且探测出过声），就把上一次的红字擦掉。
      if (status.available) {
        _ttsMessage = null;
        _ttsOk = true;
      } else {
        // 设备语音坏了就把「设备语音」模块展开，把诊断和回退按钮直接摆出来。
        _expanded['voice'] = true;
      }
    });
  }

  /// 重建引擎（用户点「重试引擎」）。
  Future<void> _restartSystemTts() async {
    if (_sysLoading) return;
    setState(() {
      _sysLoading = true;
      _ttsMessage = null;
    });
    final status = await _systemTts.restart(
      engine: widget.settings.ttsSystemEngine,
    );
    if (!mounted) return;
    setState(() {
      _sysStatus = status;
      _sysLoading = false;
      if (!status.available) {
        _ttsOk = false;
        _ttsMessage = status.error.isEmpty ? '设备上没有可用的语音引擎' : status.error;
      } else {
        _ttsOk = true;
        _ttsMessage = status.needsData
            ? '引擎已就绪（${status.engine.isEmpty ? '系统默认' : status.engine}），'
                  '但还缺中文语音包，试听会没有声音'
            : '引擎已就绪，可以试听了';
      }
    });
    if (status.available && !status.needsData) _toast('引擎已就绪，可以试听了');
  }

  /// 换引擎：立刻重新探测，让用户马上知道这个引擎行不行。
  Future<void> _pickEngine(String pkg) async {
    await widget.settings.setTtsSystemEngine(pkg);
    await widget.settings.setTtsSystemVoice('');
    if (!mounted) return;
    setState(() => _ttsMessage = null);
    await _loadSystemTts(refresh: true);
  }

  /// 设备语音起不来时的一键回退：关掉 TTS、切到本地高保真。
  Future<void> _useLocalVoice() async {
    await widget.settings.setTtsEnabled(false);
    await widget.settings.setVocalEngine('hifi');
    if (!mounted) return;
    setState(() {
      _ttsOk = true;
      _ttsMessage = '已改用本地高保真人声；装好系统语音包后可在上方重新开启设备语音。';
    });
    _toast('已改用本地高保真人声');
  }

  /// 弹出逐引擎诊断明细：哪个引擎过了、哪个没过、卡在哪一步。
  void _showTtsDiagnosis() {
    final status = _sysStatus;
    if (status == null) {
      _toast('还没检测过，先点「重新检测」');
      return;
    }
    final String body = <String>[
      '可用：${status.available ? '是' : '否'}',
      '引擎：${status.engine.isEmpty ? '系统默认' : status.engine}',
      '中文 locale：${status.locale.isEmpty ? '未确定' : status.locale}',
      '语音：${status.voice.isEmpty ? '未选' : status.voice}',
      '中文语音数：${status.chineseVoices.length}',
      '缺语音包：${status.needsData ? '是' : '否'}',
      '',
      '逐引擎探测：',
      status.diagnosis,
    ].join('\n');
    showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        title: const Text('设备语音诊断', style: TextStyle(fontSize: 15)),
        content: SingleChildScrollView(
          child: SelectableText(
            body,
            style: const TextStyle(
              fontSize: 11,
              height: 1.6,
              color: AppColors.muted,
            ),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  /// 跳到系统的语音包安装页。
  Future<void> _installVoicePack() async {
    final error = await _systemTts.installVoiceData(
      engine: widget.settings.ttsSystemEngine,
    );
    if (!mounted) return;
    if (error.isEmpty) {
      _toast('已打开语音包安装页，装完回来点「重新检测」');
    } else {
      setState(() {
        _ttsOk = false;
        _ttsMessage = error;
      });
    }
  }

  /// 用设备语音合成一句示例并直接播放，让用户听到实际音色。
  ///
  /// 每次都强制重建引擎：只有这样才能把「上次初始化失败」翻篇，
  /// 也才能在用户刚装完语音包时立刻生效。
  Future<void> _testSystemVoice() async {
    final settings = widget.settings;
    setState(() {
      _sysTesting = true;
      _ttsMessage = null;
      _ttsOk = false;
    });
    try {
      final status = await _systemTts.status(
        refresh: true,
        engine: settings.ttsSystemEngine,
      );
      if (!mounted) return;
      _sysStatus = status;
      if (!status.available) {
        setState(() {
          _ttsOk = false;
          _ttsMessage = status.error.isEmpty ? '设备上没有可用的语音引擎' : status.error;
        });
        return;
      }
      final dir = await Directory.systemTemp.createTemp('shenglan_tts');
      final file = File(p.join(dir.path, 'preview.wav'));
      final result = await _systemTts.synthesize(
        text: '晚风轻轻吹过，星光落在窗前。',
        path: file.path,
        rate: settings.ttsRate,
        pitch: settings.ttsPitch,
        voice: settings.ttsSystemVoice,
        engine: settings.ttsSystemEngine,
      );
      if (!result.ok) {
        setState(() {
          _ttsOk = false;
          // 缺语音包要给出可执行的下一步，而不是一句「合成失败」。
          final String base = result.error.isEmpty
              ? '合成失败（引擎没有给出原因）'
              : result.error;
          final bool hintData =
              result.needsData || base.contains('语音包') || base.contains('静音');
          _ttsMessage = hintData
              ? '$base\n点下面的「安装语音包」装完再回来试听；'
                    '也可以长按「诊断」看是哪个引擎卡住了。'
              : base;
        });
        return;
      }
      // 16-bit 单声道按 24 kHz 粗估时长，仅用于展示。
      final seconds = (result.bytes / 48000).clamp(0.0, 600.0);
      await _preview.stop();
      await _preview.setVolume(1.0);
      await _preview.setFilePath(file.path);
      await _preview.play();
      if (!mounted) return;
      setState(() {
        _ttsOk = true;
        _ttsMessage =
            '合成成功并已开始播放 · '
            '${(result.bytes / 1024).toStringAsFixed(0)} KB'
            ' · 峰值 ${result.peak}'
            '${seconds > 0 ? ' · 约 ${seconds.toStringAsFixed(1)} 秒' : ''}'
            '${result.voice.isEmpty ? '' : ' · ${result.voice}'}';
      });
    } catch (e) {
      setState(() {
        _ttsOk = false;
        _ttsMessage =
            '合成成功但播放失败：$e\n'
            '若手机静音或媒体音量为 0，也会听不到声音。';
      });
    } finally {
      if (mounted) setState(() => _sysTesting = false);
    }
  }

  Future<void> _loadVoiceModels() async {
    try {
      final scan = await widget.engine.voiceModels(
        widget.library.voiceModelsDirPath ?? '',
      );
      if (!mounted) return;
      setState(() {
        _voiceModels = scan.packs;
        _onnxRuntime = scan.runtime;
        _licenseList = scan.licenseList;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _voiceModels = const <VoiceModelPack>[]);
    } finally {
      if (mounted) setState(() => _loadingModels = false);
    }
  }

  Future<void> _probeModel(VoiceModelPack pack) async {
    setState(() {
      _probeMessage = '正在加载 ${pack.name} 的权重…';
      _probeOk = false;
    });
    try {
      final result = await widget.engine.probeOnnx(pack.dir);
      if (!mounted) return;
      setState(() {
        _probeOk = result.ready;
        _probeMessage = result.ready
            ? '会话创建成功：输入 ${result.inputs.join(', ')}；'
                  '输出 ${result.outputs.join(', ')}；'
                  '采样率 ${result.sampleRate} Hz'
            : '不可用：${result.reason}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _probeOk = false;
        _probeMessage = '加载失败：$e';
      });
    }
  }

  @override
  void dispose() {
    _downloader?.removeListener(_onDownloaderChanged);
    _downloader?.dispose();
    _baseUrlController.dispose();
    _apiKeyController.dispose();
    _modelController.dispose();
    _ttsBaseUrlController.dispose();
    _ttsApiKeyController.dispose();
    _ttsModelController.dispose();
    _ttsVoiceController.dispose();
    _scroll.dispose();
    _preview.dispose();
    super.dispose();
  }

  /// 就地给一条提示。`_probeMessage` 显示在下方的音色包卡片里，
  /// 用户在引擎 chip 附近点完看不到任何变化，所以这里额外弹一条 SnackBar。
  void _toast(String message) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message, style: const TextStyle(fontSize: 12.5)),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  /// 把音色包卡片滚到可见位置，方便用户接着处理。
  void _revealModels() {
    if (!mounted) return;
    setState(() => _expanded['voice'] = true);
    // 等折叠动画把内容铺开后再滚动，否则拿到的还是收起时的高度。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _modelCardKey.currentContext;
      if (ctx == null) return;
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
        alignment: 0.05,
      );
    });
  }

  Future<void> _save() async {
    await widget.settings.setBaseUrl(_baseUrlController.text);
    await widget.settings.setApiKey(_apiKeyController.text);
    await widget.settings.setModel(_modelController.text);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('云端配置已保存')));
  }

  Future<void> _saveAndTest() async {
    FocusScope.of(context).unfocus();
    await _save();
    if (!mounted) return;
    setState(() {
      _testing = true;
      _testMessage = null;
    });
    try {
      final reply = await _llm.testConnection(
        baseUrl: _baseUrlController.text,
        apiKey: _apiKeyController.text,
        model: _modelController.text,
      );
      if (!mounted) return;
      setState(() {
        _testOk = true;
        _testMessage =
            '连接成功：${reply.length > 40 ? reply.substring(0, 40) : reply}';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _testOk = false;
        _testMessage = '$error';
      });
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _saveTts() async {
    await widget.settings.setTtsBaseUrl(_ttsBaseUrlController.text);
    await widget.settings.setTtsApiKey(_ttsApiKeyController.text);
    await widget.settings.setTtsModel(_ttsModelController.text);
    await widget.settings.setTtsVoice(_ttsVoiceController.text);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          widget.settings.ttsBackend == 'system' ? '设备语音设置已保存' : 'TTS 配置已保存',
        ),
      ),
    );
  }

  Future<void> _saveTtsAndTest() async {
    FocusScope.of(context).unfocus();
    await _saveTts();
    if (!mounted) return;
    if (widget.settings.ttsBackend == 'system') {
      await _testSystemVoice();
      return;
    }
    setState(() {
      _ttsTesting = true;
      _ttsMessage = null;
    });
    try {
      final bytes = await _tts.synthesize(
        baseUrl: _ttsBaseUrlController.text,
        apiKey: _ttsApiKeyController.text,
        model: _ttsModelController.text,
        voice: _ttsVoiceController.text,
        text: '声澜音乐，让此刻的心情变成一首歌。',
      );
      if (!mounted) return;
      setState(() {
        _ttsOk = true;
        _ttsMessage =
            '语音合成成功，收到 ${(bytes.length / 1024).toStringAsFixed(0)} KB 音频';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _ttsOk = false;
        _ttsMessage = '$error';
      });
    } finally {
      if (mounted) setState(() => _ttsTesting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppBackground(
      child: SafeArea(
        bottom: false,
        child: ListView(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 30),
          children: <Widget>[
            const Text(
              '设置',
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: 3),
            const Text(
              '云端能力、默认参数与引擎信息',
              style: TextStyle(fontSize: 11.5, color: AppColors.muted),
            ),
            const SizedBox(height: 18),
            _section(
              id: 'cloud',
              title: '云端 AI 写词',
              subtitle: '兼容 OpenAI Chat Completions 协议',
              icon: Icons.cloud_outlined,
              color: AppColors.cyan,
              trailing: Switch.adaptive(
                value: widget.settings.useCloudLyrics,
                activeTrackColor: AppColors.cyan,
                onChanged: (bool value) {
                  widget.settings.setCloud(value);
                  setState(() {});
                },
              ),
              body: _buildCloudBody(),
            ),
            const SizedBox(height: 12),
            _section(
              id: 'voice',
              title: '人声引擎',
              subtitle: _voiceSectionSubtitle,
              icon: Icons.record_voice_over_rounded,
              color: AppColors.pink,
              trailing: _loadingModels
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.mint,
                      ),
                    )
                  : IconButton(
                      onPressed: _loadVoiceModels,
                      icon: const Icon(Icons.refresh_rounded, size: 20),
                      color: AppColors.mint,
                      tooltip: '重新扫描音色包',
                    ),
              body: _buildVoiceEngineBody(),
            ),
            const SizedBox(height: 12),
            _section(
              id: 'music',
              title: '默认音乐参数',
              subtitle: '新建歌曲时自动带入的调性与速度',
              icon: Icons.piano_outlined,
              color: AppColors.violet,
              body: _buildMusicBody(),
            ),
            const SizedBox(height: 12),
            _section(
              id: 'engine',
              title: '本地引擎',
              subtitle: '版本、能力与存储位置',
              icon: Icons.memory_rounded,
              color: AppColors.mint,
              body: _buildEngineBody(),
            ),
            const SizedBox(height: 12),
            _section(
              id: 'about',
              title: '关于声澜',
              subtitle: 'v1.7.0 · build 12 · Flutter + Rust',
              icon: Icons.graphic_eq_rounded,
              color: AppColors.violet,
              body: _buildAboutBody(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCloudBody() {
    final settings = widget.settings;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          settings.useCloudLyrics
              ? '写词时会优先请求云端模型；网络异常或返回失败会自动回退到本地引擎。'
              : '当前只使用本地引擎。开启后可获得更丰富的措辞与更长篇幅。',
          style: const TextStyle(
            fontSize: 11,
            height: 1.6,
            color: AppColors.muted,
          ),
        ),
        const SizedBox(height: 14),
        _field(
          controller: _baseUrlController,
          label: '接口地址',
          hint: 'https://api.openai.com/v1',
          icon: Icons.link_rounded,
        ),
        const SizedBox(height: 10),
        _field(
          controller: _apiKeyController,
          label: 'API Key',
          hint: 'sk-…',
          icon: Icons.key_rounded,
          obscure: _obscureKey,
          suffix: IconButton(
            onPressed: () => setState(() => _obscureKey = !_obscureKey),
            icon: Icon(
              _obscureKey
                  ? Icons.visibility_off_rounded
                  : Icons.visibility_rounded,
              size: 18,
            ),
            color: AppColors.muted,
          ),
        ),
        const SizedBox(height: 10),
        _field(
          controller: _modelController,
          label: '模型名称',
          hint: 'gpt-4o-mini / deepseek-chat / qwen-plus',
          icon: Icons.memory_rounded,
        ),
        const SizedBox(height: 14),
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton(
                onPressed: _testing ? null : _save,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.muted,
                  side: const BorderSide(color: AppColors.border),
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(13),
                  ),
                ),
                child: const Text('保存'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: FilledButton.icon(
                onPressed: _testing ? null : _saveAndTest,
                icon: _testing
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Color(0xFF04222A),
                        ),
                      )
                    : const Icon(Icons.bolt_rounded, size: 18),
                label: Text(_testing ? '测试中…' : '保存并测试连接'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.cyan,
                  foregroundColor: const Color(0xFF04222A),
                  disabledBackgroundColor: AppColors.cyan.withValues(
                    alpha: 0.35,
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(13),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ),
        if (_testMessage != null) ...<Widget>[
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: (_testOk ? AppColors.mint : AppColors.danger).withValues(
                alpha: 0.1,
              ),
              borderRadius: BorderRadius.circular(11),
              border: Border.all(
                color: (_testOk ? AppColors.mint : AppColors.danger).withValues(
                  alpha: 0.3,
                ),
              ),
            ),
            child: Text(
              _testMessage!,
              style: TextStyle(
                fontSize: 11,
                height: 1.55,
                color: _testOk ? AppColors.mint : AppColors.danger,
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// 人声引擎总入口：先选引擎，再只显示这个引擎需要的设置。
  ///
  /// 之前「真人语音 TTS」内部有一套「默认人声引擎」选择器，
  /// 「本地歌声模型」又能改同一个 `vocalEngine`，两边容易互相打架。
  /// 合并后只有一个选择器，`useTts` 跟着引擎自动同步。
  Widget _buildVoiceEngineBody() {
    final settings = widget.settings;
    final engine = settings.vocalEngine;
    final isTts = engine == 'tts';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          isTts
              ? (settings.ttsBackend == 'system'
                    ? '用设备自带的语音引擎逐行合成人声（离线可用，音质取决于系统语音包），'
                          '再由 Rust 做时间伸缩、对齐与混音。'
                    : '逐行请求云端语音合成，再由 Rust 做时间伸缩、对齐与混音；'
                          '只有歌词文本会发送到接口，伴奏与母带始终留在设备上。')
              : (engine == 'onnx'
                    ? '用音色包里的 ONNX 权重直接合成歌声，音质最好，速度取决于手机算力。'
                    : engine == 'soulx'
                    ? 'SoulX-Singer 九图扩散管线：音高跟随旋律、中英文可用，'
                          '24 kHz 输出；INT8 权重约 922 MB，离线渲染较慢，建议 8–16 步。'
                    : engine == 'hifi'
                    ? '内置高保真歌声：声门脉冲 + 共振峰 + 气声/颤音，可选音色包换音色。'
                    : '轻量共振峰合成：速度最快、无需音色包，适合快速试听。'),
          style: const TextStyle(
            fontSize: 11,
            height: 1.6,
            color: AppColors.muted,
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          '人声引擎',
          style: TextStyle(fontSize: 11.5, color: AppColors.muted),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: <Widget>[
            _chip(
              label: '轻量共振峰',
              selected: engine == 'synth',
              onTap: () {
                settings.setTtsEnabled(false);
                settings.setVocalEngine('synth');
                setState(() {});
              },
            ),
            _chip(
              label: '高保真本地',
              selected: engine == 'hifi',
              onTap: () {
                settings.setTtsEnabled(false);
                settings.setVocalEngine('hifi');
                setState(() {});
              },
            ),
            _chip(
              label: _onnxRuntime.available ? 'ONNX 歌声' : 'ONNX（不可用）',
              selected: engine == 'onnx',
              onTap: _selectOnnxEngine,
            ),
            _chip(
              label: 'SoulX 歌声',
              selected: engine == 'soulx',
              onTap: _selectSoulxEngine,
            ),
            _chip(
              label: '设备语音',
              selected: isTts && settings.ttsBackend == 'system',
              onTap: () {
                settings.setTtsEnabled(true);
                settings.setTtsBackend('system');
                settings.setVocalEngine('tts');
                setState(() {});
                if (_sysStatus == null) _loadSystemTts(refresh: true);
              },
            ),
            _chip(
              label: '云端语音',
              selected: isTts && settings.ttsBackend == 'cloud',
              onTap: () {
                settings.setTtsEnabled(true);
                settings.setTtsBackend('cloud');
                settings.setVocalEngine('tts');
                setState(() {});
              },
            ),
          ],
        ),
        if (!isTts) ...<Widget>[
          const SizedBox(height: 16),
          KeyedSubtree(key: _modelCardKey, child: _buildVoiceModelBody()),
        ],
        if (isTts) ...<Widget>[const SizedBox(height: 16), _buildTtsBody()],
      ],
    );
  }

  /// 切到 ONNX 歌声：先确认运行时可用、至少有一个能唱的音色包。
  void _selectOnnxEngine() {
    if (_loadingModels) {
      _toast('正在扫描音色包，稍等一下…');
      return;
    }
    if (!_onnxRuntime.available) {
      final hint = _onnxRuntime.hint.isEmpty
          ? '本机没有可用的 ONNX Runtime'
          : _onnxRuntime.hint;
      setState(() {
        _probeOk = false;
        _probeMessage = hint;
      });
      _toast(hint);
      _revealModels();
      return;
    }
    final ready = _voiceModels
        .where((VoiceModelPack pack) => pack.canSing)
        .toList();
    if (ready.isEmpty) {
      final reason = _voiceModels.isEmpty
          ? '还没有音色包：把 MeloTTS / VITS 模型目录放进 '
                '${widget.library.voiceModelsDirPath ?? 'voice_models'}'
          : '音色包未就绪：${_voiceModels.first.onnx.reason}';
      setState(() {
        _probeOk = false;
        _probeMessage = reason;
      });
      _toast(reason);
      _revealModels();
      return;
    }
    widget.settings.setTtsEnabled(false);
    widget.settings.setVoiceModel(ready.first.dir);
    widget.settings.setVocalEngine('onnx');
    setState(() {
      _probeOk = true;
      _probeMessage = '已切到 ${ready.first.name} 的 ONNX 歌声';
    });
    _toast('已切到「${ready.first.name}」的 ONNX 歌声');
  }

  /// 切到 SoulX 歌声：需要 ONNX Runtime + 完整九图模型。
  void _selectSoulxEngine() {
    if (_loadingModels) {
      _toast('正在扫描音色包，稍等一下…');
      return;
    }
    if (!_onnxRuntime.available) {
      final hint = _onnxRuntime.hint.isEmpty
          ? '本机没有可用的 ONNX Runtime'
          : _onnxRuntime.hint;
      setState(() {
        _probeOk = false;
        _probeMessage = hint;
      });
      _toast(hint);
      _revealModels();
      return;
    }
    final dl = _soulxDownloader;
    if (dl == null || !dl.installed) {
      final reason = dl == null
          ? '音色包目录不可用'
          : 'SoulX 模型未下载完整：请在下方「SoulX-Singer」面板点“下载模型”';
      setState(() {
        _probeOk = false;
        _probeMessage = reason;
      });
      _toast(reason);
      _revealModels();
      return;
    }
    widget.settings.setTtsEnabled(false);
    widget.settings.setVoiceModel('soulx');
    widget.settings.setVocalEngine('soulx');
    setState(() {
      _probeOk = true;
      _probeMessage = '已切到 SoulX-Singer（${widget.settings.soulxSteps} 步）';
    });
    _toast('已切到 SoulX-Singer 歌声');
  }

  Widget _buildTtsBody() {
    final settings = widget.settings;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (settings.ttsBackend == 'system') _buildSystemTtsPanel(),
        if (settings.ttsBackend == 'cloud') ...<Widget>[
          const SizedBox(height: 14),
          _field(
            controller: _ttsBaseUrlController,
            label: 'TTS 接口地址',
            hint: 'https://api.openai.com/v1',
            icon: Icons.link_rounded,
          ),
          const SizedBox(height: 10),
          _field(
            controller: _ttsApiKeyController,
            label: 'TTS API Key',
            hint: 'sk-…',
            icon: Icons.key_rounded,
            obscure: _obscureTtsKey,
            suffix: IconButton(
              onPressed: () => setState(() => _obscureTtsKey = !_obscureTtsKey),
              icon: Icon(
                _obscureTtsKey
                    ? Icons.visibility_off_rounded
                    : Icons.visibility_rounded,
                size: 18,
              ),
              color: AppColors.muted,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: _field(
                  controller: _ttsModelController,
                  label: 'TTS 模型',
                  hint: 'tts-1 / gpt-4o-mini-tts',
                  icon: Icons.memory_rounded,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _field(
                  controller: _ttsVoiceController,
                  label: '音色',
                  hint: 'alloy',
                  icon: Icons.spatial_audio_off_rounded,
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 14),
        _buildProsodyPanel(),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            const Text(
              '混音增益',
              style: TextStyle(fontSize: 11.5, color: AppColors.muted),
            ),
            const Spacer(),
            Text(
              '${_ttsGain.toStringAsFixed(2)}×',
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.pink,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        Slider(
          value: _ttsGain,
          min: 0.4,
          max: 2.0,
          divisions: 32,
          activeColor: AppColors.pink,
          inactiveColor: Colors.white.withValues(alpha: 0.1),
          onChanged: (double value) => setState(() => _ttsGain = value),
          onChangeEnd: (double value) => settings.setTtsGain(value),
        ),
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton(
                onPressed: _ttsTesting ? null : _saveTts,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.muted,
                  side: const BorderSide(color: AppColors.border),
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(13),
                  ),
                ),
                child: const Text('保存'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: FilledButton.icon(
                onPressed: _ttsTesting ? null : _saveTtsAndTest,
                icon: _ttsTesting
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Color(0xFF2A0418),
                        ),
                      )
                    : const Icon(Icons.record_voice_over_rounded, size: 18),
                label: Text(
                  _ttsTesting
                      ? '合成中…'
                      : (settings.ttsBackend == 'system'
                            ? '保存并试听设备语音'
                            : '保存并试听合成'),
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.pink,
                  foregroundColor: const Color(0xFF2A0418),
                  disabledBackgroundColor: AppColors.pink.withValues(
                    alpha: 0.35,
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(13),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ),
        if (_ttsMessage != null) ...<Widget>[
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: (_ttsOk ? AppColors.mint : AppColors.danger).withValues(
                alpha: 0.1,
              ),
              borderRadius: BorderRadius.circular(11),
              border: Border.all(
                color: (_ttsOk ? AppColors.mint : AppColors.danger).withValues(
                  alpha: 0.3,
                ),
              ),
            ),
            child: Text(
              _ttsMessage!,
              style: TextStyle(
                fontSize: 11,
                height: 1.55,
                color: _ttsOk ? AppColors.mint : AppColors.danger,
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// 朗读韵律：按标点分句停顿 + 按段落能量调语速语调。
  Widget _buildProsodyPanel() {
    final settings = widget.settings;
    final prosody = settings.prosody;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            const Icon(
              Icons.graphic_eq_rounded,
              size: 16,
              color: AppColors.pink,
            ),
            const SizedBox(width: 6),
            const Expanded(
              child: Text(
                '朗读韵律',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ),
            Switch.adaptive(
              value: prosody.enabled,
              activeTrackColor: AppColors.pink,
              onChanged: (bool value) {
                settings.setProsody(prosody.copyWith(enabled: value));
                setState(() {});
              },
            ),
          ],
        ),
        Text(
          prosody.enabled
              ? '一行歌词会按标点拆成若干短语分别合成：逗号处换气、句末收住，'
                    '段间空白就是真正的停顿；语速与音高随段落能量微调。'
              : '关闭时整行一次合成，长句容易赶、逗号处没有停顿。',
          style: const TextStyle(
            fontSize: 10.5,
            height: 1.6,
            color: AppColors.faint,
          ),
        ),
        if (prosody.enabled) ...<Widget>[
          _sliderRow(
            label: '逗号停顿',
            value: prosody.commaMs.toDouble(),
            display: '${prosody.commaMs} ms',
            min: 0,
            max: 600,
            onChanged: (double v) {
              settings.setProsody(prosody.copyWith(commaMs: v.round()));
              setState(() {});
            },
          ),
          _sliderRow(
            label: '句末停顿',
            value: prosody.sentenceMs.toDouble(),
            display: '${prosody.sentenceMs} ms',
            min: 0,
            max: 1000,
            onChanged: (double v) {
              settings.setProsody(prosody.copyWith(sentenceMs: v.round()));
              setState(() {});
            },
          ),
          _toggleRow('按段落能量调语速', '副歌更快更亮，主歌更收', prosody.energyTone, (bool v) {
            settings.setProsody(prosody.copyWith(energyTone: v));
            setState(() {});
          }),
          if (settings.ttsBackend == 'cloud')
            _toggleRow(
              '发送情感指令',
              '仅在支持 instructions 的模型（如 gpt-4o-mini-tts）上开启，'
                  'tts-1 会因未知参数报错',
              prosody.instructions,
              (bool v) {
                settings.setProsody(prosody.copyWith(instructions: v));
                setState(() {});
              },
            ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '当前：${prosody.summary}',
              style: const TextStyle(fontSize: 10, color: AppColors.faint),
            ),
          ),
        ],
      ],
    );
  }

  Widget _toggleRow(
    String title,
    String subtitle,
    bool value,
    ValueChanged<bool> onChanged,
  ) {
    return Row(
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(title, style: const TextStyle(fontSize: 11.5)),
              Text(
                subtitle,
                style: const TextStyle(
                  fontSize: 9.5,
                  height: 1.5,
                  color: AppColors.faint,
                ),
              ),
            ],
          ),
        ),
        Switch.adaptive(
          value: value,
          activeTrackColor: AppColors.pink,
          onChanged: onChanged,
        ),
      ],
    );
  }

  /// 设备语音面板：引擎状态、中文语音选择、语速/音高、试听。
  Widget _buildSystemTtsPanel() {
    final settings = widget.settings;
    final status = _sysStatus;
    final voices = status?.chineseVoices ?? const <SystemTtsVoice>[];
    final accents = <String>[
      for (final v in voices)
        if (v.locale.isNotEmpty) v.locale,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Icon(
              status == null
                  ? Icons.hourglass_empty_rounded
                  : (status.available
                        ? Icons.check_circle_rounded
                        : Icons.error_outline_rounded),
              size: 15,
              color: status == null
                  ? AppColors.faint
                  : (status.available ? AppColors.mint : AppColors.pink),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                _sysLoading
                    ? '正在探测设备语音引擎…'
                    : (status == null
                          ? '未检测'
                          : (status.available
                                ? '引擎 ${status.engine.isEmpty ? '系统默认' : status.engine}'
                                      ' · 中文语音 ${voices.length} 个'
                                : (status.error.isEmpty
                                      ? '设备上没有可用的语音引擎'
                                      : status.error))),
                style: const TextStyle(
                  fontSize: 10.5,
                  height: 1.5,
                  color: AppColors.muted,
                ),
              ),
            ),
            if (!_sysLoading)
              TextButton(
                onPressed: () => _loadSystemTts(refresh: true),
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 28),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  foregroundColor: AppColors.mint,
                ),
                child: const Text('重新检测', style: TextStyle(fontSize: 10.5)),
              ),
          ],
        ),
        // 引擎起不来时，把逐引擎结果和「一键回退」直接摆在面板里，
        // 不用再点「诊断」才知道 status=-1 卡在哪一步。
        if (status != null && !status.available) ...<Widget>[
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.pink.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(11),
              border: Border.all(color: AppColors.pink.withValues(alpha: 0.22)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  status.diagnosis,
                  style: const TextStyle(
                    fontSize: 10,
                    height: 1.5,
                    color: AppColors.pink,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '设备语音起不来时，可以先用本地高保真人声完成创作，装好语音包再切回。',
                  style: TextStyle(
                    fontSize: 10,
                    height: 1.5,
                    color: AppColors.muted.withValues(alpha: 0.95),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _useLocalVoice,
            icon: const Icon(Icons.music_note_rounded, size: 17),
            label: const Text('改用本地高保真人声'),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.mint,
              side: BorderSide(color: AppColors.mint.withValues(alpha: 0.5)),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ],
        // 手动选引擎：默认引擎是空壳/不发声时，换一个装了的引擎往往直接可用。
        if (status != null && status.engines.length > 1) ...<Widget>[
          const SizedBox(height: 8),
          Text(
            '语音引擎（默认引擎不发声时换一个试试）',
            style: TextStyle(
              fontSize: 10,
              height: 1.5,
              color: AppColors.faint.withValues(alpha: 0.95),
            ),
          ),
          const SizedBox(height: 5),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: <Widget>[
              _chip(
                label: '系统默认',
                selected: settings.ttsSystemEngine.isEmpty,
                onTap: () => _pickEngine(''),
              ),
              for (final SystemTtsEngine e in status.engines)
                _chip(
                  label: e.isDefault ? '${e.label}（默认）' : e.label,
                  selected: settings.ttsSystemEngine == e.package,
                  onTap: () => _pickEngine(e.package),
                ),
            ],
          ),
        ],
        if (voices.isNotEmpty) ...<Widget>[
          const SizedBox(height: 8),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: <Widget>[
              _chip(
                label: '自动（中文离线优先）',
                selected: settings.ttsSystemVoice.isEmpty,
                onTap: () {
                  settings.setTtsSystemVoice('');
                  setState(() {});
                },
              ),
              for (final v in voices.take(8))
                _chip(
                  label: v.label,
                  selected: settings.ttsSystemVoice == v.name,
                  onTap: () {
                    settings.setTtsSystemVoice(v.name);
                    setState(() {});
                  },
                ),
            ],
          ),
          if (accents.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                '可用口音：${accents.toSet().join(' / ')}',
                style: const TextStyle(
                  fontSize: 10,
                  height: 1.5,
                  color: AppColors.faint,
                ),
              ),
            ),
        ],
        const SizedBox(height: 6),
        Row(
          children: <Widget>[
            const Expanded(
              child: Text(
                'SSML 韵律（停顿与语调写进音频，仅支持的引擎）',
                style: TextStyle(fontSize: 11, color: AppColors.muted),
              ),
            ),
            Switch.adaptive(
              value: settings.ttsSsml,
              activeTrackColor: AppColors.mint,
              onChanged: (bool value) async {
                await widget.settings.setTtsSsml(value);
                setState(() {});
              },
            ),
          ],
        ),
        _sliderRow(
          label: '语速',
          value: settings.ttsRate,
          display: '${settings.ttsRate.toStringAsFixed(2)}×',
          min: 0.6,
          max: 1.8,
          onChanged: (double v) {
            settings.setTtsRate(v);
            setState(() {});
          },
        ),
        _sliderRow(
          label: '音高',
          value: settings.ttsPitch,
          display: '${settings.ttsPitch.toStringAsFixed(2)}×',
          min: 0.7,
          max: 1.4,
          onChanged: (double v) {
            settings.setTtsPitch(v);
            setState(() {});
          },
        ),
        const SizedBox(height: 2),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: <Widget>[
            OutlinedButton.icon(
              onPressed: _sysTesting ? null : _testSystemVoice,
              icon: _sysTesting
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.play_arrow_rounded, size: 18),
              label: Text(_sysTesting ? '合成中…' : '试听设备语音'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.mint,
                side: const BorderSide(color: AppColors.border),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            const SizedBox(width: 7),
            OutlinedButton.icon(
              onPressed: _sysLoading ? null : _restartSystemTts,
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: const Text('重试引擎'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.muted,
                side: const BorderSide(color: AppColors.border),
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 10,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            const SizedBox(width: 7),
            OutlinedButton.icon(
              onPressed: _showTtsDiagnosis,
              icon: const Icon(Icons.bug_report_outlined, size: 17),
              label: const Text('诊断'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.muted,
                side: const BorderSide(color: AppColors.border),
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 10,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            // 缺中文语音包时给一条可执行的出路：跳系统安装页，装完回来直接试听。
            if (status != null && status.needsData)
              OutlinedButton.icon(
                onPressed: _installVoicePack,
                icon: const Icon(Icons.download_rounded, size: 17),
                label: const Text('安装语音包'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.pink,
                  side: BorderSide(
                    color: AppColors.pink.withValues(alpha: 0.5),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 10,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
          ],
        ),
        if (_ttsMessage != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _ttsMessage!,
              style: TextStyle(
                fontSize: 10.5,
                height: 1.5,
                color: _ttsOk ? AppColors.mint : AppColors.pink,
              ),
            ),
          ),
      ],
    );
  }

  Widget _sliderRow({
    required String label,
    required double value,
    required String display,
    required double min,
    required double max,
    required ValueChanged<double> onChanged,
  }) {
    return Column(
      children: <Widget>[
        Row(
          children: <Widget>[
            Text(
              label,
              style: const TextStyle(fontSize: 11, color: AppColors.muted),
            ),
            const Spacer(),
            Text(
              display,
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.mint,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: ((max - min) * 20).round(),
          activeColor: AppColors.mint,
          inactiveColor: Colors.white.withValues(alpha: 0.1),
          onChanged: onChanged,
        ),
      ],
    );
  }

  /// 免配置离线歌声包：一键下载 MeloTTS 中文模型到音色包目录。
  ///
  /// 170 MB 不适合塞进轻量安装包，所以默认走下载；离线安装包（bundled 变体）
  /// 会把同一份文件打进 assets，首次使用时释放到这里。
  Widget _buildOfflineModelPanel() {
    final dl = _downloader;
    if (dl == null) {
      return const SizedBox.shrink();
    }
    final installed = dl.installed;
    final busy = dl.running;
    final mirrored = OfflineVoiceModel.mirrors;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
      decoration: BoxDecoration(
        color: AppColors.mint.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.mint.withValues(alpha: 0.22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                installed
                    ? Icons.check_circle_rounded
                    : Icons.cloud_download_rounded,
                size: 15,
                color: installed ? AppColors.mint : AppColors.faint,
              ),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  '免配置歌声包 · MeloTTS 中文（MIT）',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
              Text(
                installed
                    ? '已安装 ${(dl.installedBytes / 1048576).toStringAsFixed(1)} MB'
                    : '约 ${(OfflineVoiceModel.totalBytes / 1048576).toStringAsFixed(0)} MB',
                style: TextStyle(
                  fontSize: 10,
                  color: installed ? AppColors.mint : AppColors.faint,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            installed
                ? '已放进 voice_models/${OfflineVoiceModel.dirName}，无需 model.json。'
                      '在创作页把「真实人声」切到「ONNX 歌声模型」即可听到人声。'
                : _bundledModel
                ? '当前安装包已内置该模型，点「释放内置包」即可离线安装（约 170 MB，'
                      '从 assets 流式复制，不联网）。'
                : '下载后自动放入 voice_models/${OfflineVoiceModel.dirName}，'
                      '不用手写 model.json，也不用重新打包 APK。只会下载 model.onnx 与 tokens.txt。',
            style: const TextStyle(
              fontSize: 10.5,
              height: 1.55,
              color: AppColors.muted,
            ),
          ),
          if (busy) ...<Widget>[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: dl.progress == 0 ? null : dl.progress,
                minHeight: 4,
                backgroundColor: AppColors.mint.withValues(alpha: 0.16),
                valueColor: AlwaysStoppedAnimation<Color>(AppColors.mint),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              dl.message.isEmpty ? '处理中…' : dl.message,
              style: const TextStyle(fontSize: 9.5, color: AppColors.faint),
            ),
          ],
          if (dl.error.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              dl.error,
              style: const TextStyle(
                fontSize: 10,
                color: AppColors.danger,
                height: 1.5,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: Container(
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: AppColors.card.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: dl.mirrorKey,
                      isExpanded: true,
                      isDense: true,
                      dropdownColor: AppColors.card,
                      style: const TextStyle(fontSize: 10.5),
                      icon: const Icon(Icons.expand_more_rounded, size: 16),
                      items: <DropdownMenuItem<String>>[
                        for (final m in mirrored)
                          DropdownMenuItem<String>(
                            value: m.key,
                            child: Text(
                              m.label,
                              style: const TextStyle(fontSize: 10.5),
                            ),
                          ),
                      ],
                      onChanged: busy
                          ? null
                          : (String? v) {
                              if (v != null) dl.setMirror(v);
                            },
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _smallButton(
                label: installed ? '重新下载' : '下载模型',
                busy: busy,
                onTap: busy ? null : _downloadOfflineModel,
              ),
              if (_bundledModel && !installed) ...<Widget>[
                const SizedBox(width: 6),
                _smallButton(
                  label: '释放内置包',
                  busy: busy,
                  onTap: busy ? null : _installBundledModel,
                ),
              ],
              if (installed) ...<Widget>[
                const SizedBox(width: 6),
                _smallButton(
                  label: '删除',
                  busy: false,
                  onTap: busy ? null : _removeOfflineModel,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  /// SoulX-Singer 九图模型：16 个文件、约 922 MB，从 ModelScope 断点续传。
  Widget _buildSoulxPanel() {
    final dl = _soulxDownloader;
    if (dl == null) return const SizedBox.shrink();
    final settings = widget.settings;
    final installed = dl.installed;
    final busy = dl.running;
    final mirrored = SoulxVoiceModel.mirrors;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
      decoration: BoxDecoration(
        color: AppColors.pink.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.pink.withValues(alpha: 0.22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                installed
                    ? Icons.check_circle_rounded
                    : Icons.graphic_eq_rounded,
                size: 15,
                color: installed ? AppColors.mint : AppColors.faint,
              ),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'SoulX-Singer INT8 · 九图歌声（Apache-2.0）',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
              Text(
                installed
                    ? '已安装 ${(dl.installedBytes / 1048576).toStringAsFixed(0)} MB'
                    : '约 ${(SoulxVoiceModel.totalBytes / 1048576).toStringAsFixed(0)} MB',
                style: TextStyle(
                  fontSize: 10,
                  color: installed ? AppColors.mint : AppColors.faint,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            installed
                ? '已放进 voice_models/${SoulxVoiceModel.dirName}。'
                      '创作页选「SoulX 歌声」即可；离线扩散推理较慢，建议 8–16 步。'
                : '从 ModelScope 下载 9 张 ONNX 图（含权重）到 '
                      'voice_models/${SoulxVoiceModel.dirName}，支持断点续传。'
                      '需要约 1 GB 存储与 1 GB 运行内存，首次加载会慢一些。',
            style: const TextStyle(
              fontSize: 10.5,
              height: 1.55,
              color: AppColors.muted,
            ),
          ),
          if (busy) ...<Widget>[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: dl.progress == 0 ? null : dl.progress,
                minHeight: 4,
                backgroundColor: AppColors.pink.withValues(alpha: 0.16),
                valueColor: AlwaysStoppedAnimation<Color>(AppColors.pink),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              dl.message.isEmpty ? '处理中…' : dl.message,
              style: const TextStyle(fontSize: 9.5, color: AppColors.faint),
            ),
          ],
          if (dl.error.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              dl.error,
              style: const TextStyle(
                fontSize: 10,
                color: AppColors.danger,
                height: 1.5,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: Container(
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: AppColors.card.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: dl.mirrorKey,
                      isExpanded: true,
                      isDense: true,
                      dropdownColor: AppColors.card,
                      style: const TextStyle(fontSize: 10.5),
                      icon: const Icon(Icons.expand_more_rounded, size: 16),
                      items: <DropdownMenuItem<String>>[
                        for (final m in mirrored)
                          DropdownMenuItem<String>(
                            value: m.key,
                            child: Text(
                              m.label,
                              style: const TextStyle(fontSize: 10.5),
                            ),
                          ),
                      ],
                      onChanged: busy
                          ? null
                          : (String? v) {
                              if (v != null) dl.setMirror(v);
                            },
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _smallButton(
                label: installed ? '重新下载' : '下载模型',
                busy: busy,
                onTap: busy ? null : _downloadSoulxModel,
              ),
              if (installed) ...<Widget>[
                const SizedBox(width: 6),
                _smallButton(
                  label: '删除',
                  busy: false,
                  onTap: busy ? null : _removeSoulxModel,
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              const Text(
                '扩散步数',
                style: TextStyle(fontSize: 11, color: AppColors.muted),
              ),
              const Spacer(),
              Text(
                '${settings.soulxSteps} 步',
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.pink,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          Slider(
            value: settings.soulxSteps.toDouble().clamp(4, 32),
            min: 4,
            max: 32,
            divisions: 28,
            activeColor: AppColors.pink,
            inactiveColor: Colors.white.withValues(alpha: 0.1),
            onChanged: (double v) {
              settings.setSoulxSteps(v.round());
              setState(() {});
            },
          ),
        ],
      ),
    );
  }

  Future<void> _downloadSoulxModel() async {
    final dl = _soulxDownloader;
    if (dl == null || _modelBusy) return;
    setState(() => _modelBusy = true);
    final ok = await dl.download(diffSteps: widget.settings.soulxSteps);
    if (!mounted) return;
    setState(() => _modelBusy = false);
    if (ok) {
      _toast('SoulX 模型已就绪，正在重新扫描音色包…');
      widget.settings.setVoiceModel('soulx');
      widget.settings.setVocalEngine('soulx');
      await _loadVoiceModels();
      _revealModels();
    } else {
      _toast('下载失败：${dl.error}');
    }
  }

  Future<void> _removeSoulxModel() async {
    final dl = _soulxDownloader;
    if (dl == null) return;
    final dir = widget.library.voiceModelsDirPath;
    if (dir == null) return;
    await SoulxVoiceModel.remove(p.dirname(dir));
    if (!mounted) return;
    dl.reset();
    if (widget.settings.vocalEngine == 'soulx') {
      widget.settings.setVocalEngine('hifi');
    }
    _toast('已删除 SoulX 模型');
    await _loadVoiceModels();
  }

  Widget _smallButton({
    required String label,
    required bool busy,
    required VoidCallback? onTap,
  }) {
    return SizedBox(
      height: 32,
      child: TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          backgroundColor: AppColors.mint.withValues(alpha: 0.14),
          foregroundColor: AppColors.mint,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          minimumSize: const Size(0, 32),
        ),
        child: Text(label, style: const TextStyle(fontSize: 10.5)),
      ),
    );
  }

  Future<void> _downloadOfflineModel() async {
    final dl = _downloader;
    if (dl == null || _modelBusy) return;
    setState(() => _modelBusy = true);
    final ok = await dl.download();
    if (!mounted) return;
    setState(() => _modelBusy = false);
    if (ok) {
      _toast('模型已就绪，正在重新扫描音色包…');
      await _loadVoiceModels();
      _revealModels();
    } else {
      _toast('下载失败：${dl.error}');
    }
  }

  Future<void> _removeOfflineModel() async {
    final dl = _downloader;
    if (dl == null) return;
    final dir = widget.library.voiceModelsDirPath;
    if (dir == null) return;
    await OfflineVoiceModel.remove(p.dirname(dir));
    if (!mounted) return;
    dl.reset();
    _toast('已删除离线模型（不占用空间了）');
    await _loadVoiceModels();
  }

  Widget _buildVoiceModelBody() {
    final settings = widget.settings;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          _voiceModels.isEmpty
              ? '内置高保真引擎无需权重，直接可用。把量化 VITS / So-VITS '
                    '导出的音色包放到下面的目录即可启用 ONNX 歌唱：'
                    '每个包一个文件夹，内含 model.json（含 onnx 段）与 model.onnx。'
              : '带「ONNX」标记的音色包会用神经网络直接合成歌声；'
                    '未就绪的包可继续按音色参数走内置高保真引擎。',
          style: const TextStyle(
            fontSize: 11,
            height: 1.6,
            color: AppColors.muted,
          ),
        ),
        const SizedBox(height: 10),
        _buildOfflineModelPanel(),
        const SizedBox(height: 10),
        _buildSoulxPanel(),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Icon(
              _onnxRuntime.available
                  ? Icons.memory_rounded
                  : Icons.memory_outlined,
              size: 14,
              color: _onnxRuntime.available ? AppColors.mint : AppColors.faint,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                _onnxRuntime.available
                    ? 'ONNX Runtime ${_onnxRuntime.version}'
                    : (_onnxRuntime.hint.isEmpty
                          ? 'ONNX Runtime 不可用'
                          : _onnxRuntime.hint),
                style: TextStyle(
                  fontSize: 10.5,
                  height: 1.5,
                  color: _onnxRuntime.available
                      ? AppColors.mint
                      : AppColors.faint,
                ),
              ),
            ),
          ],
        ),
        if (!_licenseList.isEmpty) ...<Widget>[
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              Icon(
                _licenseList.fromFile
                    ? Icons.policy_rounded
                    : Icons.policy_outlined,
                size: 14,
                color: _licenseList.fromFile ? AppColors.mint : AppColors.faint,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '授权清单 v${_licenseList.version}'
                  '（${_licenseList.sourceLabel} · ${_licenseList.entries.length} 条规则）'
                  '${_licenseList.updated.isEmpty ? '' : ' · ${_licenseList.updated}'}',
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.5,
                    color: _licenseList.fromFile
                        ? AppColors.mint
                        : AppColors.faint,
                  ),
                ),
              ),
            ],
          ),
          if (!_licenseList.fromFile)
            Padding(
              padding: const EdgeInsets.only(left: 20, top: 2),
              child: Text(
                '把更新后的 license_list.json 放进模型目录即可扩充授权白名单，无需重新发版。',
                style: TextStyle(
                  fontSize: 9.5,
                  height: 1.5,
                  color: AppColors.faint.withValues(alpha: 0.9),
                ),
              ),
            ),
        ],
        const SizedBox(height: 10),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: <Widget>[
            _chip(
              label: '内置高保真',
              selected: settings.voiceModel.isEmpty,
              onTap: () {
                settings.setVoiceModel('');
                settings.setVocalEngine('hifi');
                setState(() {
                  _probeMessage = null;
                });
              },
            ),
            for (final pack in _voiceModels)
              _chip(
                label: pack.canSing ? '${pack.name} · ONNX' : pack.name,
                selected: settings.voiceModel == pack.dir,
                onTap: () {
                  settings.setVoiceModel(pack.dir);
                  settings.setVocalEngine(pack.canSing ? 'onnx' : 'hifi');
                  setState(() {
                    _probeMessage = pack.canSing
                        ? null
                        : '该包未就绪（${pack.onnx.reason}），已按音色参数渲染';
                    _probeOk = pack.canSing;
                  });
                },
              ),
          ],
        ),
        if (_voiceModels.isEmpty && !_loadingModels) ...<Widget>[
          const SizedBox(height: 8),
          const Text(
            '尚未发现音色包，当前使用内置高保真音色。',
            style: TextStyle(fontSize: 10.5, color: AppColors.faint),
          ),
        ],
        for (final pack in _voiceModels)
          if (pack.onnx.declared) ...<Widget>[
            const SizedBox(height: 10),
            _packStatus(pack),
          ],
        if (_probeMessage != null) ...<Widget>[
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: (_probeOk ? AppColors.mint : AppColors.faint).withValues(
                alpha: 0.10,
              ),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              _probeMessage!,
              style: TextStyle(
                fontSize: 10.5,
                height: 1.55,
                color: _probeOk ? AppColors.mint : AppColors.muted,
              ),
            ),
          ),
        ],
        if (settings.voiceModel.isNotEmpty) ...<Widget>[
          const SizedBox(height: 8),
          Text(
            '已选：${settings.voiceModel}',
            style: const TextStyle(
              fontSize: 10,
              height: 1.5,
              color: AppColors.mint,
            ),
          ),
        ],
        const SizedBox(height: 8),
        const Text(
          '模型目录',
          style: TextStyle(fontSize: 11, color: AppColors.muted),
        ),
        const SizedBox(height: 4),
        SelectableText(
          widget.library.voiceModelsDirPath ?? '正在准备…',
          style: const TextStyle(
            fontSize: 10,
            height: 1.5,
            color: AppColors.faint,
          ),
        ),
      ],
    );
  }

  /// 单个音色包的 ONNX 就绪状态：权重、校验、授权、输入映射。
  Widget _packStatus(VoiceModelPack pack) {
    final onnx = pack.onnx;
    final ok = onnx.ready;
    final rows = <String>[
      '权重 ${onnx.weightsLabel}（${onnx.modelFile}）',
      onnx.frontendLabel,
      onnx.sha256Ok ? 'SHA256 校验通过' : 'SHA256 未校验',
      pack.license.isEmpty
          ? '授权未声明${onnx.licenseListLabel.isEmpty ? '' : ' · ${onnx.licenseListLabel}'}'
          : '授权 ${onnx.licenseLabel.isNotEmpty ? onnx.licenseLabel : pack.license}'
                '${onnx.commercial ? '（可商用）' : '（非商用）'}'
                '${onnx.licenseListLabel.isEmpty ? '' : ' · ${onnx.licenseListLabel}'}',
      if (onnx.inputKinds.isNotEmpty) '输入 ${onnx.inputKinds.join(' / ')}',
      if (onnx.symbols > 0) '自定义符号表 ${onnx.symbols} 个',
      if (onnx.sampleRate > 0) '输出 ${onnx.sampleRate} Hz',
      if (onnx.attribution.isNotEmpty) '署名 ${onnx.attribution}',
    ];
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      decoration: BoxDecoration(
        color: (ok ? AppColors.mint : AppColors.danger).withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: (ok ? AppColors.mint : AppColors.danger).withValues(
            alpha: 0.22,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '${pack.name} · ${ok ? 'ONNX 可用' : 'ONNX 不可用'}',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: ok ? AppColors.mint : AppColors.danger,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => _probeModel(pack),
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 26),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text(
                  '试加载',
                  style: TextStyle(fontSize: 10.5, color: AppColors.mint),
                ),
              ),
            ],
          ),
          if (!ok)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                onnx.reason,
                style: const TextStyle(
                  fontSize: 10,
                  height: 1.5,
                  color: AppColors.danger,
                ),
              ),
            ),
          for (final row in rows)
            Text(
              '· $row',
              style: const TextStyle(
                fontSize: 10,
                height: 1.55,
                color: AppColors.faint,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildMusicBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const Text(
          '默认调性',
          style: TextStyle(fontSize: 11.5, color: AppColors.muted),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: <Widget>[
            for (final key in kKeys)
              _chip(
                label: key,
                selected: widget.settings.defaultKey == key,
                onTap: () {
                  widget.settings.setDefaultKey(key);
                  setState(() {});
                },
              ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: <Widget>[
            const Text(
              '默认速度',
              style: TextStyle(fontSize: 11.5, color: AppColors.muted),
            ),
            const Spacer(),
            Text(
              '$_bpm BPM',
              style: const TextStyle(
                fontSize: 12.5,
                color: AppColors.cyan,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        Slider(
          value: _bpm.toDouble(),
          min: 60,
          max: 160,
          divisions: 100,
          activeColor: AppColors.violet,
          inactiveColor: Colors.white.withValues(alpha: 0.1),
          onChanged: (double value) => setState(() => _bpm = value.round()),
          onChangeEnd: (double value) =>
              widget.settings.setDefaultBpm(value.round()),
        ),
        Text(
          '新建歌曲时会自动带入这些参数，创作页仍可随时调整。',
          style: TextStyle(
            fontSize: 10.5,
            height: 1.55,
            color: AppColors.faint.withValues(alpha: 0.95),
          ),
        ),
      ],
    );
  }

  Widget _buildEngineBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        FutureBuilder<String>(
          future: _versionFuture,
          builder: (BuildContext context, AsyncSnapshot<String> snapshot) {
            final version = snapshot.connectionState == ConnectionState.done
                ? (snapshot.data ?? '不可用')
                : '读取中…';
            return _kv('引擎版本', version);
          },
        ),
        _kv('音频输出', 'MP3 · 44.1 kHz · 192 kbps'),
        _kv('本地能力', '中文押韵词库 · 和声进行 · 旋律生成 · Formant/高保真歌声 · 调音台 · DSP 合成'),
        _kv('导出', 'SMF Type 1 MIDI · 5 组分轨 WAV · TTS 人声分轨 · 工程 JSON'),
        _kv('编码器', 'rusty_mp3（纯 Rust，无 C 依赖）'),
        const SizedBox(height: 10),
        const Text(
          '作品存储位置',
          style: TextStyle(fontSize: 11, color: AppColors.muted),
        ),
        const SizedBox(height: 5),
        SelectableText(
          widget.library.songsDirPath ?? '正在准备…',
          style: const TextStyle(
            fontSize: 10,
            height: 1.5,
            color: AppColors.faint,
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          '导出 / 工程位置',
          style: TextStyle(fontSize: 11, color: AppColors.muted),
        ),
        const SizedBox(height: 5),
        SelectableText(
          '${widget.library.exportsDirPath ?? '…'}\n'
          '${widget.library.projectsDirPath ?? '…'}',
          style: const TextStyle(
            fontSize: 10,
            height: 1.5,
            color: AppColors.faint,
          ),
        ),
      ],
    );
  }

  Widget _buildAboutBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const Text(
          '声澜把作词、作曲、编曲、合成与 MP3 编码全部放在设备本地完成：'
          'Rust 引擎负责乐理、旋律与 DSP 渲染，Flutter 负责界面与播放器。'
          '开启云端写词或云端 TTS 后，只有歌词提示词或歌词文本会发送到'
          '你配置的接口；伴奏、母带和工程文件始终留在设备上。',
          style: TextStyle(fontSize: 11, height: 1.7, color: AppColors.muted),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            for (final tag in <String>[
              'Flutter UI',
              'Rust Core',
              'Dart FFI',
              'rusty_mp3',
              '44.1 kHz',
            ])
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Text(
                  tag,
                  style: const TextStyle(fontSize: 9.5, color: AppColors.muted),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _kv(String key, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 72,
            child: Text(
              key,
              style: const TextStyle(fontSize: 10.5, color: AppColors.faint),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 10.5,
                height: 1.5,
                color: AppColors.muted,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 「人声引擎」模块标题下的状态副标题：一眼看出当前用哪条路径、是否可用。
  String get _voiceSectionSubtitle {
    final settings = widget.settings;
    switch (settings.vocalEngine) {
      case 'tts':
        if (settings.ttsBackend != 'system') {
          return '云端语音 · 逐行合成后由 Rust 对齐混音';
        }
        if (_sysLoading) return '设备语音 · 正在检测…';
        final status = _sysStatus;
        if (status != null && !status.available) {
          return '设备语音不可用 · 点开可诊断或一键回退';
        }
        if (status != null && status.needsData) {
          return '设备语音缺中文语音包 · 点开安装或回退';
        }
        return '设备语音 · 离线真人声（取决于系统语音包）';
      case 'onnx':
        final selected = _voiceModels
            .where((VoiceModelPack pack) => pack.dir == settings.voiceModel)
            .toList();
        return selected.isEmpty
            ? 'ONNX 歌声 · 尚未选择音色包'
            : 'ONNX 歌声 · ${selected.first.name}';
      case 'hifi':
        return settings.voiceModel.isEmpty ? '本地高保真 · 内置音色' : '本地高保真 · 已选音色包';
      case 'soulx':
        final installed = _soulxDownloader?.installed ?? false;
        return installed
            ? 'SoulX-Singer · 九图扩散 · ${settings.soulxSteps} 步'
            : 'SoulX-Singer · 模型未下载完整';
      default:
        return '轻量共振峰 · 最快，无需音色包';
    }
  }

  /// 可折叠的设置模块：标题行常驻，点一下展开内容。
  ///
  /// 设置项越来越多，全部平铺会让人找不到重点；这里按模块收起，
  /// 首屏只留标题和一行状态，需要时再展开。
  Widget _section({
    required String id,
    required String title,
    String? subtitle,
    required IconData icon,
    required Color color,
    Widget? trailing,
    bool initiallyExpanded = false,
    required Widget body,
  }) {
    final bool expanded = _expanded[id] ?? initiallyExpanded;
    return Container(
      decoration: glassDecoration(radius: 22),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          InkWell(
            onTap: () => setState(() => _expanded[id] = !expanded),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(17, 15, 12, 15),
              child: Row(
                children: <Widget>[
                  _iconBadge(icon, color),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          title,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (subtitle != null) ...<Widget>[
                          const SizedBox(height: 2),
                          Text(
                            subtitle,
                            style: const TextStyle(
                              fontSize: 10.5,
                              color: AppColors.faint,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  ?trailing,
                  const SizedBox(width: 2),
                  AnimatedRotation(
                    turns: expanded ? 0.5 : 0,
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    child: const Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 22,
                      color: AppColors.faint,
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: expanded
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(17, 0, 17, 17),
                    child: body,
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }

  Widget _iconBadge(IconData icon, Color color) {
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: color.withValues(alpha: 0.24)),
      ),
      child: Icon(icon, size: 18, color: color),
    );
  }

  Widget _field({
    required TextEditingController controller,
    required String label,
    required String hint,
    required IconData icon,
    bool obscure = false,
    Widget? suffix,
  }) {
    return TextField(
      controller: controller,
      obscureText: obscure,
      autocorrect: false,
      style: const TextStyle(fontSize: 12.5),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        prefixIcon: Icon(icon, size: 17, color: AppColors.muted),
        suffixIcon: suffix,
        filled: true,
        fillColor: const Color(0x0DFFFFFF),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 13,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(13),
          borderSide: const BorderSide(color: AppColors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(13),
          borderSide: const BorderSide(color: AppColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(13),
          borderSide: BorderSide(
            color: AppColors.violet.withValues(alpha: 0.7),
          ),
        ),
        labelStyle: const TextStyle(fontSize: 11.5, color: AppColors.muted),
        hintStyle: const TextStyle(fontSize: 11, color: AppColors.faint),
      ),
    );
  }

  Widget _chip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.violet.withValues(alpha: 0.26)
              : Colors.white.withValues(alpha: 0.045),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? AppColors.violet.withValues(alpha: 0.75)
                : AppColors.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            color: selected ? AppColors.text : AppColors.muted,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
