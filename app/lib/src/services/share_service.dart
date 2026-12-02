import 'dart:ui' show Rect;

import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../models/song.dart';
import 'native_engine.dart';

String _mimeFor(String path) {
  final lower = path.toLowerCase();
  if (lower.endsWith('.mid') || lower.endsWith('.midi')) return 'audio/midi';
  if (lower.endsWith('.wav')) return 'audio/wav';
  if (lower.endsWith('.json')) return 'application/json';
  return 'audio/mpeg';
}

Future<ShareResult> shareSong(Song song, {Rect? origin}) {
  return shareFiles(
    <String>[song.filePath],
    subject: '《${song.title}》· 声澜音乐',
    text: '《${song.title}》—— ${song.styleLabel} · ${song.mood} · '
        '${song.key}，由声澜音乐 AI 写词编曲并渲染。',
    origin: origin,
  );
}

/// 一次分享多个文件（MIDI、5 组分轨 WAV、工程 JSON 等）。
Future<ShareResult> shareFiles(
  List<String> paths, {
  String subject = '',
  String text = '',
  Rect? origin,
}) {
  final files = <XFile>[
    for (final path in paths)
      if (path.trim().isNotEmpty)
        XFile(path, mimeType: _mimeFor(path), name: p.basename(path)),
  ];
  return SharePlus.instance.share(
    ShareParams(
      files: files,
      subject: subject,
      text: text,
      sharePositionOrigin: origin,
    ),
  );
}

Future<ShareResult> shareExport(ExportResult result, {Rect? origin}) {
  final files = result.files.where((f) => f.path.isNotEmpty).toList();
  return shareFiles(
    files.map((f) => f.path).toList(),
    subject: '《${result.title}》导出文件 · 声澜音乐',
    text: '《${result.title}》—— ${result.style} · ${result.bpm} BPM\n'
        '共 ${files.length} 个文件：'
        '${files.map((f) => f.name).join('、')}',
    origin: origin,
  );
}
