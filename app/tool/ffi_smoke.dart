import 'dart:io';

import 'package:shenglan_music/src/services/native_engine.dart';

/// Host-side smoke test for the exact Dart FFI layer used by the app.
///
/// Run from `app/` after `cargo build --release` in `native/`:
///   dart run tool/ffi_smoke.dart
Future<void> main() async {
  final engine = NativeEngine();
  final version = await engine.version();
  stdout.writeln('engine: $version');

  final lyrics = await engine.generateLyrics(
    topic: '夏夜的天台',
    title: '',
    mood: '温柔',
    style: '流行',
    keywords: const <String>['晚风', '星光', '汽水'],
    seed: 20261130,
  );
  stdout.writeln(
    'lyrics: 《${lyrics.title}》 ${lyrics.sections.length} 段 '
    '${lyrics.sections.map((s) => s.name).join(' / ')}',
  );
  stdout.writeln('rhyme: ${lyrics.rhyme}');

  final dir = Directory.systemTemp.createTempSync('shenglan_smoke').path;
  final song = await engine.compose(
    title: lyrics.title,
    lyrics: lyrics.fullText,
    style: '流行',
    mood: '温柔',
    key: 'C',
    bpm: 92,
    seed: 20261130,
    outputDir: dir,
    vocal: true,
  );

  stdout.writeln('mp3: ${song.filePath}');
  stdout.writeln(
    'size=${song.sizeBytes} duration=${song.durationLabel} '
    'chords=${song.chords.length} notes=${song.melody.length} '
    'timeline=${song.timeline.length} waveform=${song.waveform.length}',
  );

  final exists = File(song.filePath).existsSync();
  stdout.writeln(exists ? 'SMOKE OK' : 'SMOKE FAILED: file missing');
  if (!exists) exitCode = 1;
}
