import 'package:audio_service/audio_service.dart';

import 'player_service.dart';

/// 把内置播放器接到 audio_service：锁屏、通知栏、蓝牙/耳机按键都走这里。
class ShenglanAudioHandler extends BaseAudioHandler
    with QueueHandler, SeekHandler {
  ShenglanAudioHandler(this.player);

  final PlayerService player;

  @override
  Future<void> play() => player.resumeFromRemote();

  @override
  Future<void> pause() => player.pause();

  @override
  Future<void> stop() async {
    await player.stop();
    await super.stop();
  }

  @override
  Future<void> skipToNext() => player.next();

  @override
  Future<void> skipToPrevious() => player.previous();

  @override
  Future<void> seek(Duration position) => player.seek(position);

  @override
  Future<void> skipToQueueItem(int index) => player.skipToQueueIndex(index);
}
