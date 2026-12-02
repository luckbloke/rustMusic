import 'dart:convert';

import 'harmony_settings.dart';
import 'mix_settings.dart';

/// 工程文件：保存一次生成的完整参数，可随时还原到创作页重新出歌。
class ProjectFile {
  const ProjectFile({
    required this.path,
    required this.title,
    required this.savedAt,
    required this.request,
    required this.songId,
  });

  final String path;
  final String title;
  final DateTime savedAt;
  final Map<String, dynamic> request;
  final String songId;

  factory ProjectFile.fromJson(String path, Map<String, dynamic> json) {
    final requestRaw = json['request'];
    return ProjectFile(
      path: path,
      title: (json['title'] ?? '').toString(),
      savedAt: DateTime.tryParse((json['saved_at'] ?? '').toString()) ??
          DateTime.now(),
      request: requestRaw is Map
          ? Map<String, dynamic>.from(requestRaw)
          : <String, dynamic>{},
      songId: (json['song_id'] ?? '').toString(),
    );
  }

  String get style => (request['style'] ?? '').toString();
  String get secondaryStyle => (request['secondary_style'] ?? '').toString();
  double get styleMix => (request['style_mix'] as num?)?.toDouble() ?? 0;
  String get mood => (request['mood'] ?? '').toString();
  String get key => (request['key'] ?? '').toString();
  int get bpm => (request['bpm'] as num?)?.toInt() ?? 92;
  int get seed => (request['seed'] as num?)?.toInt() ?? 0;
  String get lyrics => (request['lyrics'] ?? '').toString();
  String get vocalEngine => (request['vocal_engine'] ?? 'synth').toString();
  bool get vocal => request['vocal'] == true;
  String get voiceModel => (request['voice_model'] ?? '').toString();
  MixSettings get mix => MixSettings.fromJson(
        request['mix'] is Map
            ? Map<String, dynamic>.from(request['mix'] as Map)
            : null,
      );
  HarmonySettings get harmony => HarmonySettings.fromJson(
        request['harmony'] is Map
            ? Map<String, dynamic>.from(request['harmony'] as Map)
            : null,
      );

  List<ChordEdit> get chordEdits =>
      ((request['chord_edits'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => ChordEdit.fromJson(Map<String, dynamic>.from(e)))
          .toList();

  String get styleLabel {
    if (secondaryStyle.isEmpty || styleMix <= 0.02) return style;
    return '$style×$secondaryStyle ${(styleMix * 100).round()}%';
  }

  String get dateLabel =>
      '${savedAt.year}.${savedAt.month.toString().padLeft(2, '0')}.${savedAt.day.toString().padLeft(2, '0')}';

  String encode({required String app}) => const JsonEncoder.withIndent('  ')
      .convert(<String, dynamic>{
    'app': app,
    'version': 2,
    'saved_at': savedAt.toIso8601String(),
    'title': title,
    'song_id': songId,
    'request': request,
  });
}
