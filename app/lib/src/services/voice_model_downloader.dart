import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/services.dart' show MethodChannel, MissingPluginException;
import 'package:path/path.dart' as p;

import 'native_engine.dart';

/// 离线歌声模型（MeloTTS 中文，sherpa-onnx 导出版）。
///
/// 安装位置就是普通的音色包目录 `<documents>/voice_models/melotts-zh/`，
/// 放进去后 `voice.rs::autodetect_timbre` 会自动识别，无需手写 `model.json`。
///
/// 只需要两个文件：`model.onnx`（170 MB）与 `tokens.txt`（符号表）。
/// 上游仓库里的 `lexicon.txt` / `dict/` / `*.fst` 是 sherpa 文本前端用的，
/// 我们自己做音素化，因此不下载——省掉约 25 MB。
class OfflineVoiceModel {
  OfflineVoiceModel._();

  static const String dirName = 'melotts-zh';
  static const String displayName = 'MeloTTS 中文歌声';
  static const String license = 'MIT';
  static const String repo = 'csukuangfj/vits-melo-tts-zh_en';

  /// 已知文件的 SHA256（上游原始文件，用于下载后完整性校验）。
  static const String modelSha256 =
      'BF30582EB1B012250A35B1A4A80E7DFBCF8485E7BB9DE0D95EFBBEEF0E4AD86D';

  static const List<ModelFile> files = <ModelFile>[
    ModelFile(path: 'model.onnx', minBytes: 20 * 1024 * 1024, estBytes: 170429550),
    ModelFile(path: 'tokens.txt', minBytes: 256, estBytes: 655),
  ];

  /// 下载源（auto = 依次尝试，失败自动换下一个）。
  static const List<MirrorOption> mirrors = <MirrorOption>[
    MirrorOption(key: 'auto', label: '自动（依次尝试）', base: ''),
    MirrorOption(
      key: 'hfmirror',
      label: '国内镜像 hf-mirror',
      base: 'https://hf-mirror.com/csukuangfj/vits-melo-tts-zh_en/resolve/main',
    ),
    MirrorOption(
      key: 'hf',
      label: 'HuggingFace 直连',
      base: 'https://huggingface.co/csukuangfj/vits-melo-tts-zh_en/resolve/main',
    ),
  ];

  static List<String> mirrorOrder(String preferred) {
    final all = <String>[
      for (final m in mirrors)
        if (m.base.isNotEmpty) m.base,
    ];
    if (preferred.isEmpty || preferred == 'auto') return all;
    final first = mirrors.firstWhere((m) => m.key == preferred, orElse: () => mirrors.first).base;
    if (first.isEmpty) return all;
    return <String>[first, ...all.where((u) => u != first)];
  }

  static Directory dir(String documentsPath) =>
      Directory(p.join(documentsPath, 'voice_models', dirName));

  /// 文件都在且不小于最小合法字节数。
  static bool isInstalled(String documentsPath) {
    final base = dir(documentsPath);
    if (!base.existsSync()) return false;
    for (final f in files) {
      final file = File(p.join(base.path, f.path));
      if (!file.existsSync() || file.lengthSync() < f.minBytes) return false;
    }
    return true;
  }

  /// 已占用字节数（用于显示「已有 xx MB」）。
  static int installedBytes(String documentsPath) {
    final base = dir(documentsPath);
    if (!base.existsSync()) return 0;
    var total = 0;
    for (final f in files) {
      final file = File(p.join(base.path, f.path));
      if (file.existsSync()) total += file.lengthSync();
    }
    return total;
  }

  static int get totalBytes => files.fold<int>(0, (a, f) => a + f.estBytes);

  /// 删除已下载文件（保留目录）。
  static Future<void> remove(String documentsPath) async {
    for (final f in files) {
      final file = File(p.join(dir(documentsPath).path, f.path));
      if (await file.exists()) await file.delete();
    }
  }
}

class ModelFile {
  const ModelFile({required this.path, required this.minBytes, required this.estBytes});

  final String path;
  final int minBytes;
  final int estBytes;
}

class MirrorOption {
  const MirrorOption({required this.key, required this.label, required this.base});

  final String key;
  final String label;
  final String base;
}

/// 下载/安装进度与状态。
enum VoiceModelStage { idle, downloading, verifying, installing, done, failed }

/// 离线歌声模型的下载器：镜像回退 + 断点续传 + 停滞看门狗 + SHA256 校验。
///
/// 170 MB 的权重在移动网络上很容易断，所以：
/// * 已下载的字节数保留在目标文件里，下次发 `Range` 续传（服务器不支持就重来）；
/// * 30 秒没有新字节判定为「源停滞」，保留半成品换下一个镜像；
/// * 下载完用 Rust 侧流式 SHA256 校验，不一致就删掉重下。
class VoiceModelDownloader extends ChangeNotifier {
  VoiceModelDownloader({required this.documentsPath, required this.engine});

  final String documentsPath;
  final NativeEngine engine;

  VoiceModelStage _stage = VoiceModelStage.idle;
  double _progress = 0;
  String _message = '';
  String _error = '';
  String _mirrorKey = 'auto';
  bool _running = false;

  VoiceModelStage get stage => _stage;
  double get progress => _progress;
  String get message => _message;
  String get error => _error;
  String get mirrorKey => _mirrorKey;
  bool get running => _running;

  bool get installed => OfflineVoiceModel.isInstalled(documentsPath);
  int get installedBytes => OfflineVoiceModel.installedBytes(documentsPath);

  /// 清空进度与错误（模型被删除后调用）。
  void reset() {
    _stage = VoiceModelStage.idle;
    _progress = 0;
    _message = '';
    _error = '';
    notifyListeners();
  }

  void setMirror(String key) {
    if (_mirrorKey == key) return;
    _mirrorKey = key;
    notifyListeners();
  }

  void _set(VoiceModelStage stage, {double? progress, String? message, String? error}) {
    _stage = stage;
    if (progress != null) _progress = progress.clamp(0.0, 1.0);
    if (message != null) _message = message;
    if (error != null) _error = error;
    notifyListeners();
  }

  /// 下载 + 校验 + 装到音色包目录。返回是否成功。
  Future<bool> download() async {
    if (_running) return false;
    _running = true;
    _error = '';
    _set(VoiceModelStage.downloading, progress: 0, message: '准备下载');
    HttpClient? client;
    try {
      final base = OfflineVoiceModel.dir(documentsPath);
      await base.create(recursive: true);
      client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 30)
        ..autoUncompress = true;

      final order = OfflineVoiceModel.mirrorOrder(_mirrorKey);
      final totalEst = OfflineVoiceModel.totalBytes;
      var doneBytes = 0;

      for (final f in OfflineVoiceModel.files) {
        final target = File(p.join(base.path, f.path));
        await target.parent.create(recursive: true);
        _set(VoiceModelStage.downloading, message: '下载 ${f.path}');
        await downloadModelFile(
          client,
          order,
          f.path,
          target,
          f.minBytes,
          (received) {
            _set(
              VoiceModelStage.downloading,
              progress: (doneBytes + received) / totalEst,
              message: '下载 ${f.path}（${_mb(doneBytes + received)} / ${_mb(totalEst)}）',
            );
          },
        );
        doneBytes += target.existsSync() ? target.lengthSync() : f.estBytes;
        _set(
          VoiceModelStage.downloading,
          progress: doneBytes / totalEst,
          message: '已下载 ${_mb(doneBytes)} / ${_mb(totalEst)}',
        );
      }
      client.close(force: true);
      client = null;

      _set(VoiceModelStage.verifying, progress: 1, message: '校验权重完整性');
      final digest = await engine.sha256File(p.join(base.path, 'model.onnx'));
      if (!digest.matches(OfflineVoiceModel.modelSha256)) {
        await OfflineVoiceModel.remove(documentsPath);
        throw StateError(
          '权重校验失败（${digest.sha256.substring(0, 12)}…），已删除，请重试或换下载源',
        );
      }

      _set(VoiceModelStage.done, progress: 1, message: '已安装 · ${_mb(installedBytes)}');
      return true;
    } catch (e) {
      _set(VoiceModelStage.failed, error: e.toString(), message: '下载失败');
      return false;
    } finally {
      client?.close(force: true);
      _running = false;
      notifyListeners();
    }
  }

  /// 当前安装包是否内置了模型（bundled 变体）。用最小的 tokens.txt 探测，
  /// 不会把 170 MB 读进内存。
  Future<bool> assetsAvailable() async {
    try {
      await rootBundle.load('assets/tts_model/tokens.txt');
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 从安装包内置 assets 释放（离线安装包 = bundled 变体）。
  ///
  /// 走平台通道流式复制，不把 170 MB 读进 Dart 堆；没有该通道（桌面端）时
  /// 回退到 rootBundle。
  Future<bool> installFromAssets() async {
    if (_running) return false;
    _running = true;
    _error = '';
    _set(VoiceModelStage.installing, progress: 0, message: '释放内置模型');
    try {
      final base = OfflineVoiceModel.dir(documentsPath);
      await base.create(recursive: true);
      const channel = MethodChannel('shenglan/tts');
      var done = 0;
      final totalEst = OfflineVoiceModel.totalBytes;
      for (final f in OfflineVoiceModel.files) {
        final target = File(p.join(base.path, f.path));
        final asset = 'assets/tts_model/${f.path}';
        final existing = await target.exists() ? await target.length() : 0;
        if (existing >= f.minBytes) {
          done += existing;
          continue;
        }
        _set(VoiceModelStage.installing, message: '释放 ${f.path}');
        int copied = 0;
        try {
          final res = await channel.invokeMethod<int>('extractAsset', {
            'asset': asset,
            'target': target.path,
          });
          copied = res ?? 0;
        } on MissingPluginException {
          copied = 0;
        }
        if (copied <= 0) {
          // 桌面端 / 无通道：直接读 assets（小文件没问题，大文件仅作兜底）。
          final data = await rootBundleLoad(asset);
          await target.writeAsBytes(data, flush: true);
          copied = data.length;
        }
        done += copied;
        _set(
          VoiceModelStage.installing,
          progress: done / totalEst,
          message: '已释放 ${_mb(done)} / ${_mb(totalEst)}',
        );
      }
      _set(VoiceModelStage.done, progress: 1, message: '已安装 · ${_mb(installedBytes)}');
      return true;
    } catch (e) {
      _set(VoiceModelStage.failed, error: e.toString(), message: '释放内置模型失败');
      return false;
    } finally {
      _running = false;
      notifyListeners();
    }
  }

  /// 单文件下载：按镜像顺序尝试，支持断点续传与停滞看门狗。
  ///
  /// `remotePath` 会拼到镜像 base 后面；base 里含 `{path}` 时按模板替换
  /// （ModelScope 的 `repo?Revision=...&FilePath={path}` 就是这种）。
  static Future<void> downloadModelFile(
    HttpClient client,
    List<String> order,
    String remotePath,
    File target,
    int minBytes,
    void Function(int received) onChunk,
  ) async {
    const stallTimeout = Duration(seconds: 30);
    Object? lastError;
    for (var attempt = 0; attempt < order.length * 2; attempt++) {
      final mirror = order[attempt % order.length];
      final url = mirror.contains('{path}')
          ? mirror.replaceAll('{path}', remotePath)
          : '$mirror/$remotePath';
      HttpClientRequest? request;
      HttpClientResponse? response;
      StreamSubscription<List<int>>? sub;
      IOSink? sink;
      var stalled = false;
      var received = 0;
      try {
        var partial = target.existsSync() ? target.lengthSync() : 0;
        request = await client
            .getUrl(Uri.parse(url))
            .timeout(const Duration(seconds: 30));
        if (partial > 0) {
          request.headers.set(HttpHeaders.rangeHeader, 'bytes=$partial-');
        }
        response = await request.close().timeout(const Duration(seconds: 60));
        if (partial > 0 && response.statusCode != 206) {
          // 服务器忽略 Range：清掉半成品从头来。
          await response.drain<void>().timeout(const Duration(seconds: 30));
          await target.delete();
          partial = 0;
          attempt -= 1;
          continue;
        }
        if (response.statusCode != 206 && response.statusCode != 200) {
          lastError = 'HTTP ${response.statusCode}';
          await response.drain<void>().timeout(const Duration(seconds: 30));
          continue;
        }

        sink = target.openWrite(mode: partial > 0 ? FileMode.append : FileMode.write);
        received = partial;
        var lastByteAt = DateTime.now();
        final completer = Completer<void>();
        var failed = false;

        sub = response.listen(
          (chunk) {
            received += chunk.length;
            lastByteAt = DateTime.now();
            sink!.add(chunk);
            onChunk(received);
          },
          onDone: () => completer.complete(),
          onError: (Object e) {
            failed = true;
            completer.complete();
          },
          cancelOnError: false,
        );

        // 看门狗：流停滞就断开换镜像。取消后不要等 completer——被取消的
        // HTTP 流可能永远不会派发 done。
        while (!completer.isCompleted) {
          await Future<void>.delayed(const Duration(seconds: 3));
          if (completer.isCompleted) break;
          if (DateTime.now().difference(lastByteAt) > stallTimeout) {
            stalled = true;
            lastError = '源停滞（30 秒无数据）';
            await sub.cancel();
            break;
          }
        }
        await sink.flush();
        await sink.close();
        sink = null;

        final len = target.existsSync() ? target.lengthSync() : 0;
        if (!failed && !stalled && len >= minBytes) {
          onChunk(len);
          return;
        }
        if (failed && !stalled) {
          // 真实网络错误：内容可能损坏，删掉重来。
          if (target.existsSync()) target.deleteSync();
          received = 0;
        }
        lastError ??= '下载中断';
      } catch (e) {
        lastError = e;
      } finally {
        await sub?.cancel();
        if (!stalled) request?.abort();
        try {
          await sink?.close();
        } catch (_) {}
      }
    }
    throw Exception('下载 $remotePath 失败：$lastError（可在设置里换下载源）');
  }

  static String _mb(int bytes) => '${(bytes / 1048576).toStringAsFixed(1)} MB';
}

/// 独立出来便于在测试里替换（测试环境 rootBundle 可用）。
Future<Uint8List> rootBundleLoad(String asset) async {
  final data = await rootBundle.load(asset);
  return data.buffer.asUint8List();
}

/// SoulX-Singer INT8 九图歌声管线（Apache-2.0 权重，约 922 MB）。
///
/// 安装到 `<documents>/voice_models/soulx-singer-int8/`，写入 `model.json`
/// 标记 `engine: "soulx"`，Rust 侧 `soulx.rs` 直接加载这 9 张图。
/// 权重不随 APK 分发，首次使用按文件断点续传下载。
class SoulxVoiceModel {
  SoulxVoiceModel._();

  static const String dirName = 'soulx-singer-int8';
  static const String displayName = 'SoulX-Singer INT8';
  static const String license = 'Apache-2.0';
  static const String licenseUrl = 'https://www.apache.org/licenses/LICENSE-2.0';
  static const String attribution =
      'SoulX-Singer (Apache-2.0), ONNX INT8 by syxppp';
  static const String repo = 'syxppp/SoulX-Singer-onnx-directml-int8';
  static const String revision = 'v4';

  static const List<ModelFile> files = <ModelFile>[
    ModelFile(path: 'note_text_encoder.onnx', minBytes: 472, estBytes: 472),
    ModelFile(
      path: 'note_text_encoder.onnx.data',
      minBytes: 6144000,
      estBytes: 6144000,
    ),
    ModelFile(path: 'note_pitch_encoder.onnx', minBytes: 472, estBytes: 472),
    ModelFile(
      path: 'note_pitch_encoder.onnx.data',
      minBytes: 524288,
      estBytes: 524288,
    ),
    ModelFile(path: 'note_type_encoder.onnx', minBytes: 471, estBytes: 471),
    ModelFile(
      path: 'note_type_encoder.onnx.data',
      minBytes: 524288,
      estBytes: 524288,
    ),
    ModelFile(path: 'f0_encoder.onnx', minBytes: 464, estBytes: 464),
    ModelFile(
      path: 'f0_encoder.onnx.data',
      minBytes: 739328,
      estBytes: 739328,
    ),
    ModelFile(path: 'preflow.onnx', minBytes: 65707, estBytes: 65707),
    ModelFile(
      path: 'preflow.onnx.data',
      minBytes: 16916480,
      estBytes: 16916480,
    ),
    ModelFile(path: 'cond_emb.onnx', minBytes: 8085, estBytes: 8085),
    ModelFile(
      path: 'cond_emb.onnx.data',
      minBytes: 2101248,
      estBytes: 2101248,
    ),
    ModelFile(path: 'mel_transform.onnx', minBytes: 1872, estBytes: 1872),
    ModelFile(
      path: 'mel_transform.onnx.data',
      minBytes: 499712,
      estBytes: 499712,
    ),
    ModelFile(
      path: 'diff_step_dml.onnx',
      minBytes: 615403029,
      estBytes: 615403029,
    ),
    ModelFile(
      path: 'vocoder_dml.onnx',
      minBytes: 280860544,
      estBytes: 280860544,
    ),
  ];

  static const List<MirrorOption> mirrors = <MirrorOption>[
    MirrorOption(
      key: 'modelscope',
      label: 'ModelScope（魔搭）',
      base:
          'https://modelscope.cn/api/v1/models/syxppp/'
          'SoulX-Singer-onnx-directml-int8/repo?Revision=v4&FilePath={path}',
    ),
    MirrorOption(
      key: 'modelscope-www',
      label: 'ModelScope 备用域名',
      base:
          'https://www.modelscope.cn/api/v1/models/syxppp/'
          'SoulX-Singer-onnx-directml-int8/repo?Revision=v4&FilePath={path}',
    ),
  ];

  static List<String> mirrorOrder(String preferred) {
    final all = <String>[for (final m in mirrors) m.base];
    if (preferred.isEmpty || preferred == 'auto') return all;
    final first = mirrors
        .firstWhere((m) => m.key == preferred, orElse: () => mirrors.first)
        .base;
    return <String>[first, ...all.where((u) => u != first)];
  }

  static Directory dir(String documentsPath) =>
      Directory(p.join(documentsPath, 'voice_models', dirName));

  static bool isInstalled(String documentsPath) {
    final base = dir(documentsPath);
    if (!base.existsSync()) return false;
    for (final f in files) {
      final file = File(p.join(base.path, f.path));
      if (!file.existsSync() || file.lengthSync() < f.minBytes) return false;
    }
    return true;
  }

  static int installedBytes(String documentsPath) {
    final base = dir(documentsPath);
    if (!base.existsSync()) return 0;
    var total = 0;
    for (final f in files) {
      final file = File(p.join(base.path, f.path));
      if (file.existsSync()) total += file.lengthSync();
    }
    return total;
  }

  static int get totalBytes => files.fold<int>(0, (a, f) => a + f.estBytes);

  static Future<void> remove(String documentsPath) async {
    for (final f in files) {
      final file = File(p.join(dir(documentsPath).path, f.path));
      if (await file.exists()) await file.delete();
    }
    final manifest = File(p.join(dir(documentsPath).path, 'model.json'));
    if (await manifest.exists()) await manifest.delete();
  }

  /// 写 `model.json`，让 Rust 侧把它当成一个普通音色包加载。
  static Future<void> writeManifest(String documentsPath, {int diffSteps = 10}) async {
    final base = dir(documentsPath);
    await base.create(recursive: true);
    final manifest = <String, dynamic>{
      'name': displayName,
      'description': 'SoulX-Singer 九图 ONNX 歌声管线（24 kHz）',
      'license': license,
      'license_url': licenseUrl,
      'attribution': attribution,
      'onnx': <String, dynamic>{
        'engine': 'soulx',
        'license': license,
        'license_url': licenseUrl,
        'attribution': attribution,
        'allow_commercial': true,
        'diff_steps': diffSteps.clamp(2, 64),
        'sample_rate': 24000,
      },
    };
    await File(p.join(base.path, 'model.json'))
        .writeAsString(const JsonEncoder.withIndent('  ').convert(manifest));
  }
}

/// SoulX 下载器：16 个文件、ModelScope 镜像、断点续传，安装后写 model.json。
class SoulxDownloader extends ChangeNotifier {
  SoulxDownloader({required this.documentsPath, required this.engine});

  final String documentsPath;
  final NativeEngine engine;

  VoiceModelStage _stage = VoiceModelStage.idle;
  double _progress = 0;
  String _message = '';
  String _error = '';
  String _mirrorKey = 'modelscope';
  bool _running = false;

  VoiceModelStage get stage => _stage;
  double get progress => _progress;
  String get message => _message;
  String get error => _error;
  String get mirrorKey => _mirrorKey;
  bool get running => _running;

  bool get installed => SoulxVoiceModel.isInstalled(documentsPath);
  int get installedBytes => SoulxVoiceModel.installedBytes(documentsPath);

  void reset() {
    _stage = VoiceModelStage.idle;
    _progress = 0;
    _message = '';
    _error = '';
    notifyListeners();
  }

  void setMirror(String key) {
    if (_mirrorKey == key) return;
    _mirrorKey = key;
    notifyListeners();
  }

  void _set(VoiceModelStage stage,
      {double? progress, String? message, String? error}) {
    _stage = stage;
    if (progress != null) _progress = progress.clamp(0.0, 1.0);
    if (message != null) _message = message;
    if (error != null) _error = error;
    notifyListeners();
  }

  Future<bool> download({int diffSteps = 10}) async {
    if (_running) return false;
    _running = true;
    _error = '';
    _set(VoiceModelStage.downloading, progress: 0, message: '准备下载 SoulX-Singer');
    HttpClient? client;
    try {
      final base = SoulxVoiceModel.dir(documentsPath);
      await base.create(recursive: true);
      client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 30)
        ..autoUncompress = true;
      final order = SoulxVoiceModel.mirrorOrder(_mirrorKey);
      final totalEst = SoulxVoiceModel.totalBytes;
      var doneBytes = 0;
      for (final f in SoulxVoiceModel.files) {
        final target = File(p.join(base.path, f.path));
        await target.parent.create(recursive: true);
        _set(VoiceModelStage.downloading, message: '下载 ${f.path}');
        await VoiceModelDownloader.downloadModelFile(
          client,
          order,
          f.path,
          target,
          f.minBytes,
          (received) {
            _set(
              VoiceModelStage.downloading,
              progress: (doneBytes + received) / totalEst,
              message:
                  '下载 ${f.path}（${_mb(doneBytes + received)} / ${_mb(totalEst)}）',
            );
          },
        );
        doneBytes += target.existsSync() ? target.lengthSync() : f.estBytes;
        _set(
          VoiceModelStage.downloading,
          progress: doneBytes / totalEst,
          message: '已下载 ${_mb(doneBytes)} / ${_mb(totalEst)}',
        );
      }
      client.close(force: true);
      client = null;
      _set(VoiceModelStage.installing, progress: 1, message: '写入 model.json');
      await SoulxVoiceModel.writeManifest(documentsPath, diffSteps: diffSteps);
      if (!SoulxVoiceModel.isInstalled(documentsPath)) {
        throw StateError('下载完成但文件不完整，请重试');
      }
      _set(VoiceModelStage.done,
          progress: 1, message: '已安装 · ${_mb(installedBytes)}');
      return true;
    } catch (e) {
      _set(VoiceModelStage.failed, error: e.toString(), message: '下载失败');
      return false;
    } finally {
      client?.close(force: true);
      _running = false;
      notifyListeners();
    }
  }

  static String _mb(int bytes) =>
      '${(bytes / 1048576).toStringAsFixed(1)} MB';
}
