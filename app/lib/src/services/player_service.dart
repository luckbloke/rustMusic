import 'dart:async';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import '../models/song.dart';
import 'audio_handler.dart';

enum PlaybackRepeat { off, all, one }

/// 对 just_audio 的轻量封装：维护当前歌曲、队列、播放进度与循环模式，
/// 同时把状态同步给 audio_service（通知栏 / 锁屏 / 耳机按键）。
class PlayerService extends ChangeNotifier {
  PlayerService() {
    _subscriptions.add(
      _player.positionStream.listen((value) {
        _position = value;
        _notify(throttleState: true);
      }),
    );
    _subscriptions.add(
      _player.durationStream.listen((value) {
        if (value != null && value > Duration.zero) {
          _duration = value;
          _notify(throttleState: true);
        }
      }),
    );
    _subscriptions.add(
      _player.playerStateStream.listen((state) {
        _playing = state.playing;
        _processing = state.processingState;
        if (state.processingState == ProcessingState.completed) {
          _handleCompleted();
        }
        _notify();
      }),
    );
    _player.setVolume(1.0);
  }

  final AudioPlayer _player = AudioPlayer();
  final List<StreamSubscription<dynamic>> _subscriptions =
      <StreamSubscription<dynamic>>[];
  ShenglanAudioHandler? _handler;
  DateTime _lastStatePush = DateTime.fromMillisecondsSinceEpoch(0);

  Song? _song;
  List<Song> _queue = <Song>[];
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _playing = false;
  ProcessingState _processing = ProcessingState.idle;
  PlaybackRepeat _repeat = PlaybackRepeat.all;
  bool _shuffle = false;
  bool _handlingCompletion = false;
  String? _error;

  Song? get song => _song;
  List<Song> get queue => List<Song>.unmodifiable(_queue);
  Duration get position => _position;
  Duration get duration => _duration;
  bool get playing => _playing;
  bool get buffering =>
      _processing == ProcessingState.loading ||
      _processing == ProcessingState.buffering;
  bool get hasSong => _song != null;
  PlaybackRepeat get repeat => _repeat;
  bool get shuffle => _shuffle;
  String? get error => _error;

  double get progress {
    final total = _duration.inMilliseconds;
    if (total <= 0) return 0;
    return (_position.inMilliseconds / total).clamp(0.0, 1.0);
  }

  int get queueIndex {
    final current = _song;
    if (current == null) return -1;
    return _queue.indexWhere((s) => s.filePath == current.filePath);
  }

  /// 由 main() 在 AudioService.init 之后注入。
  void attachHandler(ShenglanAudioHandler handler) {
    _handler = handler;
    _publishQueue();
    _publishMediaItem();
    _publishState(force: true);
  }

  void _notify({bool throttleState = false}) {
    if (throttleState) {
      final now = DateTime.now();
      if (now.difference(_lastStatePush).inMilliseconds >= 450) {
        _publishState();
      }
    } else {
      _publishState();
    }
    notifyListeners();
  }

  void _publishMediaItem() {
    final handler = _handler;
    final current = _song;
    if (handler == null || current == null) return;
    handler.mediaItem.add(
      MediaItem(
        id: current.filePath,
        title: current.title,
        artist: '声澜音乐',
        album: current.styleLabel,
        duration: Duration(milliseconds: (current.durationSecs * 1000).round()),
        extras: <String, dynamic>{'path': current.filePath},
      ),
    );
  }

  void _publishQueue() {
    final handler = _handler;
    if (handler == null) return;
    handler.queue.add(
      _queue
          .map(
            (s) => MediaItem(
              id: s.filePath,
              title: s.title,
              artist: '声澜音乐',
              album: s.styleLabel,
              duration:
                  Duration(milliseconds: (s.durationSecs * 1000).round()),
            ),
          )
          .toList(),
    );
  }

  void _publishState({bool force = false}) {
    final handler = _handler;
    if (handler == null) return;
    final now = DateTime.now();
    if (!force && now.difference(_lastStatePush).inMilliseconds < 400) {
      return;
    }
    _lastStatePush = now;
    handler.playbackState.add(
      PlaybackState(
        controls: <MediaControl>[
          MediaControl.skipToPrevious,
          _playing ? MediaControl.pause : MediaControl.play,
          MediaControl.skipToNext,
          MediaControl.stop,
        ],
        systemActions: const <MediaAction>{
          MediaAction.seek,
          MediaAction.skipToNext,
          MediaAction.skipToPrevious,
        },
        androidCompactActionIndices: const <int>[0, 1, 2],
        processingState: _mapProcessing(_processing),
        playing: _playing,
        updatePosition: _position,
        bufferedPosition: _duration,
        speed: 1.0,
        queueIndex: queueIndex >= 0 ? queueIndex : null,
      ),
    );
  }

  static AudioProcessingState _mapProcessing(ProcessingState state) {
    switch (state) {
      case ProcessingState.idle:
        return AudioProcessingState.idle;
      case ProcessingState.loading:
        return AudioProcessingState.loading;
      case ProcessingState.buffering:
        return AudioProcessingState.buffering;
      case ProcessingState.ready:
        return AudioProcessingState.ready;
      case ProcessingState.completed:
        return AudioProcessingState.completed;
    }
  }

  Future<void> playSong(Song song, {List<Song>? queue}) async {
    if (queue != null) {
      _queue = List<Song>.of(queue);
      _publishQueue();
    } else if (!_queue.any((s) => s.filePath == song.filePath)) {
      _queue = <Song>[..._queue, song];
      _publishQueue();
    }
    _error = null;
    final changed = _song?.filePath != song.filePath;
    _song = song;
    _publishMediaItem();
    if (changed) {
      _position = Duration.zero;
      _duration = Duration(seconds: song.durationSecs.round());
      notifyListeners();
      _publishState(force: true);
      try {
        await _player.setFilePath(song.filePath);
      } catch (error) {
        _error = '无法播放该音频：$error';
        _playing = false;
        _notify();
        return;
      }
    } else if (_processing == ProcessingState.completed) {
      await _player.seek(Duration.zero);
    }
    try {
      await _player.play();
    } catch (error) {
      _error = '播放失败：$error';
      _notify();
    }
  }

  Future<void> toggle() async {
    if (_song == null) return;
    if (_player.playing) {
      await _player.pause();
    } else {
      if (_processing == ProcessingState.completed) {
        await _player.seek(Duration.zero);
      }
      await _player.play();
    }
  }

  Future<void> pause() => _player.pause();

  /// 通知栏“播放”按钮：没有当前歌曲时直接返回。
  Future<void> resumeFromRemote() async {
    if (_song == null) return;
    if (_processing == ProcessingState.completed) {
      await _player.seek(Duration.zero);
    }
    await _player.play();
  }

  Future<void> seek(Duration value) async {
    final total = _duration;
    var target = value;
    if (target < Duration.zero) target = Duration.zero;
    if (total > Duration.zero && target > total) target = total;
    await _player.seek(target);
    _position = target;
    _notify();
  }

  Future<void> seekFraction(double fraction) {
    final total = _duration.inMilliseconds;
    if (total <= 0) return Future<void>.value();
    return seek(
      Duration(milliseconds: (total * fraction.clamp(0.0, 1.0)).round()),
    );
  }

  Future<void> next() async {
    if (_queue.isEmpty) return;
    final index = queueIndex;
    if (index < 0) {
      await playSong(_queue.first);
      return;
    }
    final target = _shuffle && _queue.length > 1
        ? _randomOther(index)
        : (index + 1) % _queue.length;
    await playSong(_queue[target]);
  }

  Future<void> previous() async {
    if (_queue.isEmpty) return;
    if (_position.inSeconds > 4) {
      await seek(Duration.zero);
      return;
    }
    final index = queueIndex;
    if (index < 0) {
      await playSong(_queue.first);
      return;
    }
    final target = _shuffle && _queue.length > 1
        ? _randomOther(index)
        : (index - 1 + _queue.length) % _queue.length;
    await playSong(_queue[target]);
  }

  /// 通知栏点击队列项。
  Future<void> skipToQueueIndex(int index) async {
    if (index < 0 || index >= _queue.length) return;
    await playSong(_queue[index]);
  }

  Future<void> cycleRepeat() async {
    switch (_repeat) {
      case PlaybackRepeat.off:
        _repeat = PlaybackRepeat.all;
        break;
      case PlaybackRepeat.all:
        _repeat = PlaybackRepeat.one;
        break;
      case PlaybackRepeat.one:
        _repeat = PlaybackRepeat.off;
        break;
    }
    _notify();
  }

  void toggleShuffle() {
    _shuffle = !_shuffle;
    notifyListeners();
  }

  Future<void> stop() async {
    await _player.stop();
    _playing = false;
    _position = Duration.zero;
    _notify();
  }

  void _handleCompleted() {
    if (_handlingCompletion) return;
    _handlingCompletion = true;
    Future<void>.microtask(() async {
      try {
        if (_repeat == PlaybackRepeat.one) {
          await _player.seek(Duration.zero);
          await _player.play();
        } else if (_repeat == PlaybackRepeat.all && _queue.length > 1) {
          await next();
        } else if (_repeat == PlaybackRepeat.all) {
          await _player.seek(Duration.zero);
          await _player.play();
        } else if (_repeat == PlaybackRepeat.off) {
          await _player.pause();
          await _player.seek(Duration.zero);
        }
      } finally {
        _handlingCompletion = false;
      }
    });
  }

  int _randomOther(int index) {
    if (_queue.length <= 1) return index;
    final random = Random();
    var target = index;
    while (target == index) {
      target = random.nextInt(_queue.length);
    }
    return target;
  }

  @override
  void dispose() {
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    _player.dispose();
    super.dispose();
  }
}
