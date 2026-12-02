import 'package:flutter/services.dart';

/// 系统 TTS 的一个语音（离线语音包即列在这里）。
class SystemTtsVoice {
  const SystemTtsVoice({
    required this.name,
    required this.locale,
    required this.language,
    required this.quality,
    required this.network,
  });

  final String name;
  final String locale;
  final String language;
  final int quality;
  final bool network;

  bool get chinese => language == 'zh';

  String get label => '${locale.isEmpty ? language : locale}'
      '${quality >= 400 ? ' · 高音质' : ''}'
      '${network ? ' · 需联网' : ' · 离线'}';

  factory SystemTtsVoice.fromMap(Map<dynamic, dynamic> map) => SystemTtsVoice(
        name: (map['name'] ?? '').toString(),
        locale: (map['locale'] ?? '').toString(),
        language: (map['language'] ?? '').toString(),
        quality: (map['quality'] as num?)?.toInt() ?? 0,
        network: map['network'] == true,
      );
}

/// 设备上安装的一个 TTS 引擎（设置页里可以手动选定）。
class SystemTtsEngine {
  const SystemTtsEngine({
    required this.package,
    required this.label,
    required this.isDefault,
  });

  final String package;
  final String label;
  final bool isDefault;

  factory SystemTtsEngine.fromMap(Map<dynamic, dynamic> map) => SystemTtsEngine(
        package: (map['package'] ?? '').toString(),
        label: (map['label'] ?? '').toString(),
        isDefault: map['default'] == true,
      );
}

/// 一次初始化里对某个引擎的探测记录，用来解释「为什么没声音」。
class SystemTtsAttempt {
  const SystemTtsAttempt({
    required this.engine,
    required this.ok,
    required this.reason,
    this.locale = '',
    this.peak = 0,
    this.bytes = 0,
    this.ms = 0,
  });

  final String engine;
  final bool ok;
  final String reason;
  final String locale;
  final int peak;
  final int bytes;
  final int ms;

  factory SystemTtsAttempt.fromMap(Map<dynamic, dynamic> map) => SystemTtsAttempt(
        engine: (map['engine'] ?? '').toString(),
        ok: map['ok'] == true,
        reason: (map['reason'] ?? '').toString(),
        locale: (map['locale'] ?? '').toString(),
        peak: (map['peak'] as num?)?.toInt() ?? 0,
        bytes: (map['bytes'] as num?)?.toInt() ?? 0,
        ms: (map['ms'] as num?)?.toInt() ?? 0,
      );

  String get line => '${ok ? '✓' : '✗'} $engine'
      '${locale.isEmpty ? '' : ' [$locale]'}'
      '${ok ? ' · 峰值 $peak · ${(bytes / 1024).toStringAsFixed(0)} KB · ${ms}ms' : ' · $reason'}';
}

/// 系统语音引擎的整体状态。
class SystemTtsStatus {
  const SystemTtsStatus({
    required this.available,
    required this.engine,
    required this.error,
    required this.voices,
    this.needsData = false,
    this.voice = '',
    this.locale = '',
    this.engines = const <SystemTtsEngine>[],
    this.attempts = const <SystemTtsAttempt>[],
  });

  final bool available;
  final String engine;
  final String error;
  final List<SystemTtsVoice> voices;

  /// 引擎可用但缺中文语音包：界面应引导「安装语音包」，而不是让用户以为引擎坏了。
  final bool needsData;

  /// 引擎当前选中的语音（`name (zh-CN)`）。
  final String voice;

  /// 实际生效的中文 locale（`zh-CN` / `zh` / `zh-TW`）。
  final String locale;

  /// 设备上安装的 TTS 引擎。
  final List<SystemTtsEngine> engines;

  /// 本轮初始化逐个引擎的探测结果，按尝试顺序。
  final List<SystemTtsAttempt> attempts;

  static const SystemTtsStatus unavailable = SystemTtsStatus(
    available: false,
    engine: '',
    error: '当前平台不支持系统语音',
    voices: <SystemTtsVoice>[],
  );

  List<SystemTtsVoice> get chineseVoices =>
      voices.where((SystemTtsVoice v) => v.chinese).toList();

  /// 一条可读的诊断结论：哪个引擎过了、哪个没过、为什么。
  String get diagnosis {
    if (attempts.isEmpty) {
      return available ? '引擎已就绪' : (error.isEmpty ? '没有可用的语音引擎' : error);
    }
    return attempts.map((SystemTtsAttempt a) => a.line).join('\n');
  }

  factory SystemTtsStatus.fromMap(Map<dynamic, dynamic> map) => SystemTtsStatus(
        available: map['available'] == true,
        engine: (map['engine'] ?? '').toString(),
        error: (map['error'] ?? '').toString(),
        voices: ((map['voices'] as List?) ?? const <dynamic>[])
            .whereType<Map>()
            .map(SystemTtsVoice.fromMap)
            .toList(),
        needsData: map['needs_data'] == true,
        voice: (map['voice'] ?? '').toString(),
        locale: (map['locale'] ?? '').toString(),
        engines: ((map['engines'] as List?) ?? const <dynamic>[])
            .whereType<Map>()
            .map(SystemTtsEngine.fromMap)
            .toList(),
        attempts: ((map['attempts'] as List?) ?? const <dynamic>[])
            .whereType<Map>()
            .map(SystemTtsAttempt.fromMap)
            .toList(),
      );
}

/// 单行合成结果。
class SystemTtsResult {
  const SystemTtsResult({
    required this.ok,
    required this.error,
    required this.bytes,
    required this.voice,
    this.peak = 0,
    this.needsData = false,
  });

  final bool ok;
  final String error;
  final int bytes;
  final String voice;

  /// 合成结果的最大振幅（16-bit）。`<= 24` 说明引擎只写了静音。
  final int peak;

  /// 失败原因是缺中文语音包。
  final bool needsData;

  static const SystemTtsResult failed = SystemTtsResult(
    ok: false,
    error: '未知错误',
    bytes: 0,
    voice: '',
  );
}

/// Android `TextToSpeech` 的 Dart 封装。
///
/// 逐行把歌词合成成 WAV（设备上的真实人声，离线可用），再由 Rust 按时间轴拼轨。
/// 非 Android 平台会返回 [SystemTtsStatus.unavailable]，调用方据此回退云端 TTS。
class SystemTtsService {
  static const MethodChannel _channel = MethodChannel('shenglan/tts');

  SystemTtsStatus? _cached;

  /// 缓存对应的是哪一个引擎选择；用户换了引擎就必须重新探测。
  String _cachedEngine = '';

  Future<SystemTtsStatus> status({
    bool refresh = false,
    String engine = '',
  }) async {
    // 失败结果不缓存：用户装完语音包再进来，必须重新探测，
    // 否则界面会一直挂着上一次的「初始化失败」。
    final bool sameEngine = engine == _cachedEngine;
    if (!refresh && sameEngine && _cached != null && _cached!.available) {
      return _cached!;
    }
    try {
      final data = await _channel.invokeMethod<dynamic>('status', <String, dynamic>{
        'force': refresh,
        'engine': engine,
      });
      if (data is Map) {
        _cached = SystemTtsStatus.fromMap(data);
      } else {
        _cached = SystemTtsStatus.unavailable;
      }
    } on MissingPluginException {
      _cached = SystemTtsStatus.unavailable;
    } on PlatformException catch (e) {
      _cached = SystemTtsStatus(
        available: false,
        engine: '',
        error: e.message ?? '系统语音不可用',
        voices: const <SystemTtsVoice>[],
      );
    } catch (e) {
      _cached = SystemTtsStatus(
        available: false,
        engine: '',
        error: '系统语音不可用：$e',
        voices: const <SystemTtsVoice>[],
      );
    }
    _cachedEngine = engine;
    return _cached!;
  }

  /// 合成一行到 [path]（WAV）。返回成功与否 + 错误原因。
  Future<SystemTtsResult> synthesize({
    required String text,
    required String path,
    double rate = 1.0,
    double pitch = 1.0,
    String voice = '',
    String language = 'zh-CN',
    String engine = '',
  }) async {
    try {
      final data = await _channel.invokeMethod<dynamic>('synthesize', <String, dynamic>{
        'text': text,
        'path': path,
        'rate': rate,
        'pitch': pitch,
        'voice': voice,
        'language': language,
        'engine': engine,
      });
      if (data is! Map) return SystemTtsResult.failed;
      return SystemTtsResult(
        ok: data['ok'] == true,
        error: (data['error'] ?? '').toString(),
        bytes: (data['bytes'] as num?)?.toInt() ?? 0,
        voice: (data['voice'] ?? '').toString(),
        peak: (data['peak'] as num?)?.toInt() ?? 0,
        needsData: data['needs_data'] == true,
      );
    } on MissingPluginException {
      return const SystemTtsResult(
        ok: false,
        error: '当前平台不支持系统语音',
        bytes: 0,
        voice: '',
      );
    } on PlatformException catch (e) {
      return SystemTtsResult(
        ok: false,
        error: e.message ?? '系统语音合成失败',
        bytes: 0,
        voice: '',
      );
    } catch (e) {
      return SystemTtsResult(
        ok: false,
        error: '系统语音合成失败：$e',
        bytes: 0,
        voice: '',
      );
    }
  }

  /// 丢掉当前引擎重建（用户在「初始化失败」后点重试）。
  Future<SystemTtsStatus> restart({String engine = ''}) async {
    try {
      final data = await _channel.invokeMethod<dynamic>('restart', <String, dynamic>{
        'engine': engine,
      });
      if (data is Map) {
        _cached = SystemTtsStatus.fromMap(data);
        _cachedEngine = engine;
        return _cached!;
      }
    } catch (_) {
      // 落到下面的重新探测。
    }
    _cached = null;
    return status(refresh: true, engine: engine);
  }

  /// 拉起系统的「安装语音数据」页面。返回错误文案，空串表示已跳转。
  Future<String> installVoiceData({String engine = ''}) async {
    try {
      final data = await _channel.invokeMethod<dynamic>('installData', <String, dynamic>{
        'engine': engine,
      });
      if (data is Map && data['ok'] != true) {
        return (data['error'] ?? '无法打开语音包安装页').toString();
      }
      return '';
    } on MissingPluginException {
      return '当前平台不支持系统语音';
    } catch (e) {
      return '无法打开语音包安装页：$e';
    }
  }

  Future<void> stop() async {
    try {
      await _channel.invokeMethod<void>('stop');
    } catch (_) {
      // 引擎没起来时停止失败无所谓。
    }
  }
}
