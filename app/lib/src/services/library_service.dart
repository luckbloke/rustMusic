import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/project.dart';
import '../models/song.dart';

class LibraryService extends ChangeNotifier {
  final List<Song> _songs = [];
  final List<ProjectFile> _projects = [];

  Directory? _dir;
  Directory? _projectsDir;
  Directory? _exportsDir;
  Directory? _ttsDir;
  Directory? _ttsLinesDir;
  Directory? _voiceModelsDir;

  List<Song> get songs => List.unmodifiable(_songs);
  List<ProjectFile> get projects => List.unmodifiable(_projects);

  String? get songsDirPath => _dir?.path;
  String? get projectsDirPath => _projectsDir?.path;
  String? get exportsDirPath => _exportsDir?.path;
  String? get ttsDirPath => _ttsDir?.path;
  String? get ttsLinesDirPath => _ttsLinesDir?.path;
  String? get voiceModelsDirPath => _voiceModelsDir?.path;

  Future<void> init() async {
    final docs = await getApplicationDocumentsDirectory();
    _dir = Directory(p.join(docs.path, 'songs'));
    _projectsDir = Directory(p.join(docs.path, 'projects'));
    _exportsDir = Directory(p.join(docs.path, 'exports'));
    _ttsDir = Directory(p.join(docs.path, 'tts_cache'));
    _ttsLinesDir = Directory(p.join(docs.path, 'tts_lines'));
    _voiceModelsDir = Directory(p.join(docs.path, 'voice_models'));
    await Future.wait<Directory>(<Future<Directory>>[
      _dir!.create(recursive: true),
      _projectsDir!.create(recursive: true),
      _exportsDir!.create(recursive: true),
      _ttsDir!.create(recursive: true),
      _ttsLinesDir!.create(recursive: true),
      _voiceModelsDir!.create(recursive: true),
    ]);

    final index = File(p.join(_dir!.path, 'library.json'));
    if (await index.exists()) {
      try {
        final raw = await index.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is! Map) continue;
            final map = Map<String, dynamic>.from(item);
            final song = Song.fromNative(map);
            if (File(song.filePath).existsSync()) {
              _songs.add(song);
            }
          }
        }
      } catch (_) {
        // A corrupt index should never prevent the app from opening.
      }
    }
    _songs.sort((a, b) => b.createdAt.compareTo(a.createdAt));

    await _loadProjects();
    notifyListeners();
  }

  Future<void> add(Song song) async {
    _songs.removeWhere((s) => s.filePath == song.filePath);
    _songs.insert(0, song);
    notifyListeners();
    await _save();
  }

  Future<void> remove(Song song) async {
    _songs.removeWhere((s) => s.filePath == song.filePath);
    notifyListeners();
    try {
      final file = File(song.filePath);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // The metadata is gone even if the file is locked by a player.
    }
    await removeTtsLines(song.ttsStemDir);
    await _save();
  }

  Future<void> _save() async {
    final dir = _dir;
    if (dir == null) return;
    final index = File(p.join(dir.path, 'library.json'));
    final temp = File('${index.path}.tmp');
    final payload = jsonEncode(_songs.map((s) => s.toJson()).toList());
    await temp.writeAsString(payload, flush: true);
    if (await index.exists()) {
      await index.delete();
    }
    await temp.rename(index.path);
  }

  // ---------------------------------------------------------------- projects

  Future<void> _loadProjects() async {
    final dir = _projectsDir;
    if (dir == null) return;
    _projects.clear();
    try {
      await for (final entity in dir.list()) {
        if (entity is! File || !entity.path.toLowerCase().endsWith('.json')) {
          continue;
        }
        try {
          final raw = await entity.readAsString();
          final decoded = jsonDecode(raw);
          if (decoded is! Map) continue;
          _projects.add(
            ProjectFile.fromJson(
              entity.path,
              Map<String, dynamic>.from(decoded),
            ),
          );
        } catch (_) {
          // Skip broken project files.
        }
      }
    } catch (_) {
      // Listing failure only means no projects are shown.
    }
    _projects.sort((a, b) => b.savedAt.compareTo(a.savedAt));
  }

  /// 工程文件按“标题 + 时间戳”落地；同一个作品重复保存时覆盖原文件。
  Future<ProjectFile> saveProject({
    required String title,
    required Map<String, dynamic> request,
    String songId = '',
  }) async {
    final dir = _projectsDir;
    if (dir == null) {
      throw StateError('工程目录尚未准备好');
    }
    await dir.create(recursive: true);
    final slug = _slug(title);
    final savedAt = DateTime.now();

    ProjectFile? existing;
    if (songId.isNotEmpty) {
      for (final item in _projects) {
        if (item.songId == songId) {
          existing = item;
          break;
        }
      }
    }
    final path = existing?.path ??
        p.join(dir.path, '${slug}_${savedAt.millisecondsSinceEpoch}.json');
    final project = ProjectFile(
      path: path,
      title: title,
      savedAt: savedAt,
      request: request,
      songId: songId,
    );
    await File(path).writeAsString(project.encode(app: '声澜音乐'), flush: true);
    _projects.removeWhere((item) => item.path == path);
    _projects.insert(0, project);
    _projects.sort((a, b) => b.savedAt.compareTo(a.savedAt));
    notifyListeners();
    return project;
  }

  Future<void> deleteProject(ProjectFile project) async {
    _projects.removeWhere((item) => item.path == project.path);
    notifyListeners();
    try {
      final file = File(project.path);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // Metadata is already gone even if the file is locked.
    }
  }

  // ------------------------------------------------------------ tts scratch

  /// 云端 TTS 的逐行音频缓存目录，每次混音前清空，避免残留文件。
  Future<String> prepareTtsScratch() async {
    final dir = _ttsDir;
    if (dir == null) {
      throw StateError('TTS 缓存目录尚未准备好');
    }
    await dir.create(recursive: true);
    await for (final entity in dir.list()) {
      try {
        await entity.delete(recursive: true);
      } catch (_) {
        // Ignore files still held by another process.
      }
    }
    return dir.path;
  }

  /// 作品级 TTS 逐行音频目录。与临时缓存不同，这里会长期保留，
  /// 供「导出云端人声分轨」按时间轴重新拼轨。
  Future<Directory> ttsLineDirectory({
    required String title,
    required int seed,
  }) async {
    final root = _ttsLinesDir;
    if (root == null) {
      throw StateError('TTS 分轨目录尚未准备好');
    }
    final dir = Directory(p.join(root.path, '${_slug(title)}_$seed'));
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
    await dir.create(recursive: true);
    return dir;
  }

  /// 删除某首作品保留的逐行人声（删除作品时调用）。
  Future<void> removeTtsLines(String dirPath) async {
    if (dirPath.trim().isEmpty) return;
    try {
      final dir = Directory(dirPath);
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    } catch (_) {
      // 文件被占用时保留，下次导出仍可尝试。
    }
  }

  static String _slug(String raw) {
    final cleaned = raw
        .replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .trim();
    return cleaned.isEmpty ? 'project' : cleaned;
  }
}
