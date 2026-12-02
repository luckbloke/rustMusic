import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import '../models/harmony_settings.dart';
import '../models/tts_prosody.dart';
import '../models/mix_settings.dart';
import '../models/song.dart';

class NativeEngineException implements Exception {
  final String message;
  NativeEngineException(this.message);
  @override
  String toString() => message;
}

class ExportFile {
  const ExportFile({
    required this.kind,
    required this.label,
    required this.name,
    required this.path,
    required this.sizeBytes,
    required this.durationSecs,
  });

  final String kind;
  final String label;
  final String name;
  final String path;
  final int sizeBytes;
  final double durationSecs;

  factory ExportFile.fromJson(Map<String, dynamic> json) => ExportFile(
        kind: (json['kind'] ?? '').toString(),
        label: (json['label'] ?? json['kind'] ?? '').toString(),
        name: (json['name'] ?? '').toString(),
        path: (json['path'] ?? '').toString(),
        sizeBytes: (json['size_bytes'] as num?)?.toInt() ?? 0,
        durationSecs: (json['duration_secs'] as num?)?.toDouble() ?? 0,
      );

  String get sizeLabel {
    if (sizeBytes <= 0) return '';
    if (sizeBytes < 1024 * 1024) {
      return '${(sizeBytes / 1024).toStringAsFixed(0)} KB';
    }
    return '${(sizeBytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}

class ExportResult {
  const ExportResult({
    required this.title,
    required this.style,
    required this.bpm,
    required this.seed,
    required this.dir,
    required this.files,
  });

  final String title;
  final String style;
  final int bpm;
  final int seed;
  final String dir;
  final List<ExportFile> files;

  factory ExportResult.fromJson(Map<String, dynamic> json) => ExportResult(
        title: (json['title'] ?? '').toString(),
        style: (json['style'] ?? '').toString(),
        bpm: (json['bpm'] as num?)?.toInt() ?? 0,
        seed: (json['seed'] as num?)?.toInt() ?? 0,
        dir: (json['dir'] ?? '').toString(),
        files: ((json['files'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => ExportFile.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class TtsMixLine {
  const TtsMixLine({
    required this.path,
    required this.start,
    required this.end,
  });

  final String path;
  final double start;
  final double end;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'path': path,
        'start': start,
        'end': end,
      };
}

class TtsMixResult {
  const TtsMixResult({
    required this.path,
    required this.sizeBytes,
    required this.durationSecs,
    required this.lines,
  });

  final String path;
  final int sizeBytes;
  final double durationSecs;
  final int lines;

  factory TtsMixResult.fromJson(Map<String, dynamic> json) => TtsMixResult(
        path: (json['path'] ?? '').toString(),
        sizeBytes: (json['size_bytes'] as num?)?.toInt() ?? 0,
        durationSecs: (json['duration_secs'] as num?)?.toDouble() ?? 0,
        lines: (json['lines'] as num?)?.toInt() ?? 0,
      );
}

/// 本地歌声音色包（`<voice_models>/<pack>/model.json`）。
/// 音色包的 ONNX 侧状态。
class VoiceModelOnnxState {
  const VoiceModelOnnxState({
    required this.declared,
    required this.ready,
    required this.reason,
    required this.runtime,
    required this.hasWeights,
    required this.weightsBytes,
    required this.sha256Ok,
    required this.licenseOk,
    required this.commercial,
    required this.attribution,
    required this.licenseUrl,
    required this.licenseLabel,
    required this.licenseListVersion,
    required this.licenseListSource,
    required this.sampleRate,
    required this.modelFile,
    required this.symbols,
    required this.inputKinds,
    required this.frontend,
  });

  final bool declared;
  final bool ready;
  final String reason;
  final String runtime;
  final bool hasWeights;
  final int weightsBytes;
  final bool sha256Ok;
  final bool licenseOk;
  final bool commercial;
  final String attribution;
  final String licenseUrl;

  /// 授权清单里的规范展示名（如 `CC-BY-NC-4.0`）。清单没收录时为空。
  final String licenseLabel;

  /// 判定用的授权清单版本号。
  final int licenseListVersion;

  /// 清单来源：`builtin`（内置）或文件里声明的 source。
  final String licenseListSource;

  final int sampleRate;
  final String modelFile;
  final int symbols;
  final List<String> inputKinds;

  /// 文本前端类型：`melo`（MeloTTS）/ 空（通用拼音）。
  final String frontend;

  String get frontendLabel {
    if (frontend == 'melo') return 'MeloTTS 前端';
    if (frontend.isEmpty) return '通用拼音前端';
    return frontend;
  }

  /// 清单来源文案，设置页用来区分「内置表」和「外置可更新清单」。
  String get licenseListLabel {
    if (licenseListVersion <= 0) return '';
    final fromFile = licenseListSource.isNotEmpty &&
        licenseListSource != 'builtin';
    return '授权清单 v$licenseListVersion（${fromFile ? '文件' : '内置'}）';
  }

  bool get readyToSing => ready && runtime.isNotEmpty;

  factory VoiceModelOnnxState.fromJson(Map<String, dynamic> json) =>
      VoiceModelOnnxState(
        declared: json['declared'] == true,
        ready: json['ready'] == true,
        reason: (json['reason'] ?? '').toString(),
        runtime: (json['runtime'] ?? '').toString(),
        hasWeights: json['has_weights'] == true,
        weightsBytes: (json['weights_bytes'] as num?)?.toInt() ?? 0,
        sha256Ok: json['sha256_ok'] == true,
        licenseOk: json['license_ok'] == true,
        commercial: json['commercial'] == true,
        attribution: (json['attribution'] ?? '').toString(),
        licenseUrl: (json['license_url'] ?? '').toString(),
        licenseLabel: (json['license_label'] ?? '').toString(),
        licenseListVersion:
            (json['license_list_version'] as num?)?.toInt() ?? 0,
        licenseListSource: (json['license_list_source'] ?? '').toString(),
        sampleRate: (json['sample_rate'] as num?)?.toInt() ?? 0,
        modelFile: (json['model_file'] ?? '').toString(),
        symbols: (json['symbols'] as num?)?.toInt() ?? 0,
        inputKinds: ((json['input_kinds'] as List?) ?? const [])
            .map((e) => e.toString())
            .toList(),
        frontend: (json['frontend'] ?? '').toString(),
      );

  String get weightsLabel {
    if (!hasWeights || weightsBytes <= 0) return '无权重';
    if (weightsBytes < 1024 * 1024) {
      return '${(weightsBytes / 1024).toStringAsFixed(0)} KB';
    }
    return '${(weightsBytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}

class VoiceModelPack {
  const VoiceModelPack({
    required this.name,
    required this.dir,
    required this.valid,
    required this.hasOnnx,
    required this.license,
    required this.description,
    required this.onnx,
  });

  final String name;
  final String dir;
  final bool valid;
  final bool hasOnnx;
  final String license;
  final String description;
  final VoiceModelOnnxState onnx;

  /// 这个包能不能用来跑 ONNX 歌唱。
  bool get canSing => onnx.ready;

  factory VoiceModelPack.fromJson(Map<String, dynamic> json) => VoiceModelPack(
        name: (json['name'] ?? '').toString(),
        dir: (json['dir'] ?? '').toString(),
        valid: json['valid'] == true,
        hasOnnx: json['has_onnx'] == true,
        license: (json['license'] ?? '').toString(),
        description: (json['description'] ?? '').toString(),
        onnx: VoiceModelOnnxState.fromJson(
          Map<String, dynamic>.from(
            (json['onnx'] as Map?) ?? const <String, dynamic>{},
          ),
        ),
      );
}

/// ONNX Runtime 的可用性。
class OnnxRuntimeInfo {
  const OnnxRuntimeInfo({
    required this.available,
    required this.version,
    required this.hint,
  });

  final bool available;
  final String version;
  final String hint;

  factory OnnxRuntimeInfo.fromJson(Map<String, dynamic>? json) =>
      OnnxRuntimeInfo(
        available: json?['available'] == true,
        version: (json?['version'] ?? '').toString(),
        hint: (json?['hint'] ?? '').toString(),
      );
}

/// 授权清单里的一条规则。
class LicenseEntryRecord {
  const LicenseEntryRecord({
    required this.id,
    required this.label,
    required this.allowsCommercial,
    required this.url,
    required this.aliases,
  });

  final String id;
  final String label;
  final bool allowsCommercial;
  final String url;
  final List<String> aliases;

  factory LicenseEntryRecord.fromJson(Map<String, dynamic> json) =>
      LicenseEntryRecord(
        id: (json['id'] ?? '').toString(),
        label: (json['label'] ?? '').toString(),
        allowsCommercial: json['allows_commercial'] == true,
        url: (json['url'] ?? '').toString(),
        aliases: ((json['aliases'] as List?) ?? const [])
            .map((e) => e.toString())
            .toList(),
      );
}

/// 当前生效的授权清单（内置表，或 `voice_models/license_list.json`）。
class LicenseListInfo {
  const LicenseListInfo({
    required this.version,
    required this.updated,
    required this.source,
    required this.fromFile,
    required this.path,
    required this.entries,
  });

  final int version;
  final String updated;
  final String source;
  final bool fromFile;
  final String path;
  final List<LicenseEntryRecord> entries;

  static const LicenseListInfo empty = LicenseListInfo(
    version: 0,
    updated: '',
    source: '',
    fromFile: false,
    path: '',
    entries: <LicenseEntryRecord>[],
  );

  /// 内置表 / 外置文件的短标签。
  String get sourceLabel => fromFile ? '文件' : '内置';

  bool get isEmpty => version <= 0 && entries.isEmpty;

  factory LicenseListInfo.fromJson(Map<String, dynamic> json) =>
      LicenseListInfo(
        version: (json['version'] as num?)?.toInt() ?? 0,
        updated: (json['updated'] ?? '').toString(),
        source: (json['source'] ?? '').toString(),
        fromFile: json['from_file'] == true,
        path: (json['path'] ?? '').toString(),
        entries: ((json['entries'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => LicenseEntryRecord.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class VoiceModelScan {
  const VoiceModelScan({
    required this.packs,
    required this.runtime,
    this.licenseList = LicenseListInfo.empty,
  });

  final List<VoiceModelPack> packs;
  final OnnxRuntimeInfo runtime;

  /// 这次扫描判定用的授权清单。
  final LicenseListInfo licenseList;
}

/// SoulX-Singer 九图管线的安装状态。
class SoulxStatus {
  const SoulxStatus({
    required this.id,
    required this.sampleRate,
    required this.installed,
    required this.missing,
    required this.files,
    required this.defaultSteps,
    required this.mobileSteps,
    required this.note,
  });

  final String id;
  final double sampleRate;
  final bool installed;
  final List<String> missing;
  final int files;
  final int defaultSteps;
  final int mobileSteps;
  final String note;

  factory SoulxStatus.fromJson(Map<String, dynamic> json) => SoulxStatus(
        id: (json['id'] ?? '').toString(),
        sampleRate: (json['sample_rate'] as num?)?.toDouble() ?? 24000,
        installed: json['installed'] == true,
        missing: ((json['missing'] as List?) ?? const [])
            .map((e) => e.toString())
            .toList(),
        files: (json['files'] as num?)?.toInt() ?? 0,
        defaultSteps: (json['default_steps'] as num?)?.toInt() ?? 32,
        mobileSteps: (json['mobile_steps'] as num?)?.toInt() ?? 10,
        note: (json['note'] ?? '').toString(),
      );
}

/// `mn_onnx_probe` 的结果。
/// 文件摘要结果（`mn_sha256`）。
class FileDigest {
  const FileDigest({required this.path, required this.bytes, required this.sha256});

  final String path;
  final int bytes;

  /// 大写十六进制。
  final String sha256;

  bool matches(String expected) => expected.toUpperCase() == sha256;
}

class OnnxProbeResult {
  const OnnxProbeResult({
    required this.ready,
    required this.reason,
    required this.name,
    required this.inputs,
    required this.outputs,
    required this.license,
    required this.licenseLabel,
    required this.licenseUrl,
    required this.licenseListVersion,
    required this.licenseListSource,
    required this.sha256Ok,
    required this.sampleRate,
  });

  final bool ready;
  final String reason;
  final String name;
  final List<String> inputs;
  final List<String> outputs;
  final String license;
  final String licenseLabel;
  final String licenseUrl;
  final int licenseListVersion;
  final String licenseListSource;
  final bool sha256Ok;
  final int sampleRate;

  factory OnnxProbeResult.fromJson(Map<String, dynamic> json) =>
      OnnxProbeResult(
        ready: json['ready'] == true,
        reason: (json['reason'] ?? '').toString(),
        name: (json['name'] ?? '').toString(),
        inputs: ((json['inputs'] as List?) ?? const [])
            .map((e) => e.toString())
            .toList(),
        outputs: ((json['outputs'] as List?) ?? const [])
            .map((e) => e.toString())
            .toList(),
        license: (json['license'] ?? '').toString(),
        licenseLabel: (json['license_label'] ?? '').toString(),
        licenseUrl: (json['license_url'] ?? '').toString(),
        licenseListVersion:
            (json['license_list_version'] as num?)?.toInt() ?? 0,
        licenseListSource: (json['license_list_source'] ?? '').toString(),
        sha256Ok: json['sha256_ok'] == true,
        sampleRate: (json['sample_rate'] as num?)?.toInt() ?? 0,
      );
}

typedef _CallNativeC = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _CallNativeDart = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _FreeNativeC = Void Function(Pointer<Utf8>);
typedef _FreeNativeDart = void Function(Pointer<Utf8>);
typedef _VersionC = Pointer<Utf8> Function();
typedef _VersionDart = Pointer<Utf8> Function();

DynamicLibrary _openLibrary() {
  if (Platform.isAndroid) {
    return DynamicLibrary.open('libmelody_native.so');
  }
  if (Platform.isWindows) {
    for (final path in <String>[
      'native/target/release/melody_native.dll',
      r'..\native\target\release\melody_native.dll',
      r'native\target\release\melody_native.dll',
    ]) {
      try {
        return DynamicLibrary.open(path);
      } catch (_) {
        // Try the next development path.
      }
    }
  }
  return DynamicLibrary.open('libmelody_native.so');
}

Map<String, dynamic> _invoke(String op, Map<String, dynamic> payload) {
  final lib = _openLibrary();
  final call = lib.lookupFunction<_CallNativeC, _CallNativeDart>(op);
  final free = lib.lookupFunction<_FreeNativeC, _FreeNativeDart>('mn_free_string');
  final request = jsonEncode(payload).toNativeUtf8();
  try {
    final result = call(request);
    if (result == nullptr) {
      throw NativeEngineException('native engine returned null');
    }
    try {
      final text = result.toDartString();
      final decoded = jsonDecode(text);
      if (decoded is! Map) {
        throw NativeEngineException('native engine returned malformed json');
      }
      final map = Map<String, dynamic>.from(decoded);
      if (map['ok'] != true) {
        throw NativeEngineException(
          map['error']?.toString() ?? 'native engine failed',
        );
      }
      final data = map['data'];
      if (data is! Map) {
        throw NativeEngineException('native engine returned no data');
      }
      return Map<String, dynamic>.from(data);
    } finally {
      free(result);
    }
  } finally {
    calloc.free(request);
  }
}

String _version() {
  final lib = _openLibrary();
  final version = lib.lookupFunction<_VersionC, _VersionDart>('mn_version');
  final free = lib.lookupFunction<_FreeNativeC, _FreeNativeDart>('mn_free_string');
  final ptr = version();
  try {
    return ptr.toDartString();
  } finally {
    free(ptr);
  }
}

class NativeEngine {
  Future<String> version() => Isolate.run(_version);

  Future<LyricResult> generateLyrics({
    required String topic,
    required String title,
    required String mood,
    required String style,
    required List<String> keywords,
    required int seed,
  }) async {
    final data = await Isolate.run(
      () => _invoke('mn_generate_lyrics', {
        'topic': topic,
        'title': title,
        'mood': mood,
        'style': style,
        'keywords': keywords,
        'seed': seed,
      }),
    );
    return LyricResult.fromNative(data);
  }

  Future<Song> compose({
    required String title,
    required String lyrics,
    required String style,
    required String mood,
    required String key,
    required int bpm,
    required int seed,
    required String outputDir,
    required bool vocal,
    String secondaryStyle = '',
    double styleMix = 0,
    String vocalEngine = 'synth',
    MixSettings mix = const MixSettings(),
    List<ChordEdit> chordEdits = const <ChordEdit>[],
    List<MelodyEdit> melodyEdits = const <MelodyEdit>[],
    String voiceModel = '',
    String voiceModelsDir = '',
    int voiceDiffSteps = 0,
    HarmonySettings harmony = const HarmonySettings(),
  }) async {
    final spb = bpm <= 0 ? 60.0 / 96 : 60.0 / bpm;
    final data = await Isolate.run(
      () => _invoke('mn_compose', {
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
        'vocal': vocal,
        'vocal_engine': vocalEngine,
        'mix': mix.toJson(),
        'chord_edits': chordEdits.map((e) => e.toJson()).toList(),
        'melody_edits': <Map<String, dynamic>>[
          for (final e in melodyEdits)
            <String, dynamic>{'start_beat': e.beatAt(spb), 'midi': e.midi},
        ],
        'voice_model': voiceModel,
        'voice_models_dir': voiceModelsDir,
        'voice_diff_steps': voiceDiffSteps,
        'harmony': harmony.toJson(),
      }),
    );
    return Song.fromNative(data);
  }

  /// 朗读韵律计划：按标点分句、按段落能量调语速/音高。
  ///
  /// [lines] 每项形如 `{text, start, end, section, kind}`；
  /// 返回的每个短语都带自己的时间窗口，逐段合成后自然形成停顿。
  Future<TtsProsodyPlan> ttsPlan({
    required List<Map<String, dynamic>> lines,
    TtsProsodySettings settings = const TtsProsodySettings(),
    String mood = '',
  }) async {
    final data = await Isolate.run(
      () => _invoke('mn_tts_plan', {
        'lines': lines,
        'settings': <String, dynamic>{
          ...settings.toJson(),
          'mood': mood,
        },
      }),
    );
    return TtsProsodyPlan.fromJson(data);
  }

  /// 导出 MIDI 或分轨 WAV。`request` 为完整的编曲请求（可由工程文件还原）。
  Future<ExportResult> export({
    required Map<String, dynamic> request,
    required String kind,
    required String outputDir,
  }) async {
    final data = await Isolate.run(
      () => _invoke('mn_export', {
        'request': request,
        'kind': kind,
        'output_dir': outputDir,
      }),
    );
    return ExportResult.fromJson(data);
  }

  /// 把逐行 TTS 人声混到伴奏母带上，输出新的 MP3。
  Future<TtsMixResult> mixVocals({
    required String masterPath,
    required String outputDir,
    required String title,
    required List<TtsMixLine> lines,
    double gain = 1.0,
  }) async {
    final data = await Isolate.run(
      () => _invoke('mn_mix_vocals', {
        'master_path': masterPath,
        'output_dir': outputDir,
        'title': title,
        'gain': gain,
        'lines': lines.map((e) => e.toJson()).toList(),
      }),
    );
    return TtsMixResult.fromJson(data);
  }

  /// 扫描 `<documents>/voice_models` 下的音色包，并带出 ONNX Runtime 状态。
  Future<VoiceModelScan> voiceModels(String modelsDir) async {
    final data = await Isolate.run(
      () => _invoke('mn_voice_models', {'dir': modelsDir}),
    );
    return VoiceModelScan(
      packs: ((data['models'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => VoiceModelPack.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      runtime: OnnxRuntimeInfo.fromJson(
        data['runtime'] is Map
            ? Map<String, dynamic>.from(data['runtime'] as Map)
            : null,
      ),
      licenseList: data['license_list'] is Map
          ? LicenseListInfo.fromJson(
              Map<String, dynamic>.from(data['license_list'] as Map),
            )
          : LicenseListInfo.empty,
    );
  }

  /// 查询 SoulX-Singer 九图管线是否就绪。
  Future<SoulxStatus> soulxStatus(String dir) async {
    final data = await Isolate.run(
      () => _invoke('mn_soulx_status', {'dir': dir}),
    );
    return SoulxStatus.fromJson(data);
  }

  /// 真正建一次 ORT 会话，确认权重能被加载。
  Future<OnnxProbeResult> probeOnnx(String packDir) async {
    final data = await Isolate.run(
      () => _invoke('mn_onnx_probe', {'dir': packDir}),
    );
    return OnnxProbeResult.fromJson(data);
  }

  /// 计算文件 SHA-256（Rust 流式读盘，170 MB 权重不会进 Dart 堆）。
  Future<FileDigest> sha256File(String path) async {
    final data = await Isolate.run(
      () => _invoke('mn_sha256', {'path': path}),
    );
    return FileDigest(
      path: data['path']?.toString() ?? path,
      bytes: (data['bytes'] as num?)?.toInt() ?? 0,
      sha256: (data['sha256']?.toString() ?? '').toUpperCase(),
    );
  }

  /// 把逐行 TTS 音频按时间轴拼成独立人声分轨（WAV）。
  Future<TtsMixResult> assembleTtsStem({
    required String outputDir,
    required String title,
    required double durationSecs,
    required List<TtsMixLine> lines,
    double gain = 1.0,
  }) async {
    final data = await Isolate.run(
      () => _invoke('mn_assemble_tts', {
        'output_dir': outputDir,
        'title': title,
        'duration_secs': durationSecs,
        'gain': gain,
        'lines': lines.map((e) => e.toJson()).toList(),
      }),
    );
    return TtsMixResult.fromJson(data);
  }
}
