import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../models/song.dart';
import '../services/library_service.dart';
import '../services/native_engine.dart';
import '../services/player_service.dart';
import '../services/score_export_service.dart';
import '../services/share_service.dart';
import '../state/studio_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/app_background.dart';
import '../widgets/mix_editor_sheet.dart';
import '../widgets/piano_roll_view.dart';
import '../widgets/score_view.dart';
import '../widgets/waveform_view.dart';

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({
    super.key,
    required this.song,
    required this.player,
    required this.library,
    required this.studio,
  });

  final Song song;
  final PlayerService player;
  final LibraryService library;
  final StudioController studio;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  final Map<int, GlobalKey> _lineKeys = <int, GlobalKey>{};
  int _tab = 0;
  int? _lastLine;
  String? _trackedPath;
  String? _busyExport;

  @override
  void initState() {
    super.initState();
    _trackedPath = widget.player.song?.filePath ?? widget.song.filePath;
    widget.player.addListener(_handlePlayerTick);
    widget.studio.addListener(_handleStudioTick);
  }

  @override
  void dispose() {
    widget.player.removeListener(_handlePlayerTick);
    widget.studio.removeListener(_handleStudioTick);
    super.dispose();
  }

  void _handleStudioTick() {
    if (!mounted) return;
    if (_busyExport != null) setState(() {});
  }

  void _handlePlayerTick() {
    if (!mounted) return;
    final song = widget.player.song;
    if (song == null) return;
    if (song.filePath != _trackedPath) {
      _trackedPath = song.filePath;
      _lineKeys.clear();
      _lastLine = null;
      return;
    }
    final seconds = widget.player.position.inMilliseconds / 1000;
    final index = song.lineIndexAt(seconds);
    if (index == null || index == _lastLine) return;
    _lastLine = index;
    if (_tab != 0) return;
    final key = _lineKeys[index];
    if (key?.currentContext == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = key?.currentContext;
      if (target != null && target.mounted) {
        Scrollable.ensureVisible(
          target,
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
          alignment: 0.38,
        );
      }
    });
  }

  bool _isCurrent(Song song) =>
      widget.player.song?.filePath == song.filePath;

  Future<void> _toggle(Song song) async {
    if (_isCurrent(song)) {
      await widget.player.toggle();
    } else {
      await widget.player.playSong(song, queue: widget.library.songs);
    }
  }

  Future<void> _seek(Song song, double fraction) async {
    if (!_isCurrent(song)) {
      await widget.player.playSong(song, queue: widget.library.songs);
    }
    await widget.player.seekFraction(fraction);
  }

  Future<void> _share(Song song) async {
    final box = context.findRenderObject() as RenderBox?;
    try {
      await shareSong(
        song,
        origin: box == null
            ? null
            : box.localToGlobal(Offset.zero) & box.size,
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('分享失败：$error')),
      );
    }
  }

  Future<void> _export(Song song, String kind) async {
    setState(() => _busyExport = kind);
    final result = kind == 'midi'
        ? await widget.studio.exportMidi(song)
        : kind == 'ttsstem'
            ? await widget.studio.exportTtsStem(song)
            : await widget.studio.exportStems(song);
    if (!mounted) return;
    setState(() => _busyExport = null);
    if (result == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(widget.studio.error ?? '导出失败')),
      );
      return;
    }
    _showExport(result);
  }

  Future<void> _openMixEditor(Song song) async {
    final result = await showMixEditor(
      context,
      song: song,
      mix: song.mix,
      edits: song.chordEdits,
      harmony: song.harmonySettings,
    );
    if (!mounted || result == null) return;
    setState(() => _busyExport = 'remix');
    final fresh = await widget.studio.rerender(
      song,
      nextMix: result.mix,
      nextEdits: result.edits,
      nextHarmony: result.harmony,
    );
    if (!mounted) return;
    setState(() => _busyExport = null);
    if (fresh == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(widget.studio.error ?? '重新渲染失败')),
      );
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已生成新版本《${fresh.title}》')),
    );
  }

  Future<void> _saveProject(Song song) async {
    final project = await widget.studio.saveProject(song: song);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          project == null
              ? (widget.studio.error ?? '保存工程失败')
              : '工程已保存到 ${project.path}',
        ),
      ),
    );
  }

  Future<void> _shareExport(ExportResult result) async {
    final box = context.findRenderObject() as RenderBox?;
    try {
      await shareExport(
        result,
        origin: box == null
            ? null
            : box.localToGlobal(Offset.zero) & box.size,
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('分享失败：$error')),
      );
    }
  }

  void _showExport(ExportResult result) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF12152A),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (BuildContext context) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  '《${result.title}》导出完成',
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${result.style} · ${result.bpm} BPM · ${result.files.length} 个文件',
                  style: const TextStyle(fontSize: 11, color: AppColors.muted),
                ),
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 280),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: result.files.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (BuildContext context, int index) {
                      final file = result.files[index];
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.04),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Row(
                          children: <Widget>[
                            Icon(
                              file.kind == 'midi'
                                  ? Icons.piano_rounded
                                  : Icons.graphic_eq_rounded,
                              size: 17,
                              color: AppColors.cyan,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                file.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11.5),
                              ),
                            ),
                            Text(
                              file.sizeLabel,
                              style: const TextStyle(
                                fontSize: 10,
                                color: AppColors.faint,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 8),
                SelectableText(
                  result.dir,
                  style: const TextStyle(
                    fontSize: 9.5,
                    height: 1.5,
                    color: AppColors.faint,
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(context).pop(),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.muted,
                          side: const BorderSide(color: AppColors.border),
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(13),
                          ),
                        ),
                        child: const Text('完成'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: FilledButton.icon(
                        onPressed: () {
                          Navigator.of(context).pop();
                          _shareExport(result);
                        },
                        icon: const Icon(Icons.ios_share_rounded, size: 18),
                        label: const Text('分享全部文件'),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.cyan,
                          foregroundColor: const Color(0xFF04222A),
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
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _delete(Song song) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        backgroundColor: const Color(0xFF161A2E),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
        ),
        title: const Text('删除作品'),
        content: Text(
          '确定删除《${song.title}》吗？\nMP3 文件会从设备中一并移除。',
          style: const TextStyle(fontSize: 13, height: 1.6),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: Colors.white,
            ),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (_isCurrent(song)) {
      await widget.player.stop();
    }
    await widget.library.remove(song);
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  void _showInfo(Song song) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF12152A),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (BuildContext context) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  song.title,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 14),
                _infoRow('文件', song.fileName),
                _infoRow(
                  '大小',
                  '${formatSize(song.sizeBytes)} · ${song.bitrateKbps} kbps',
                ),
                _infoRow('采样率', '${song.sampleRate} Hz · 立体声'),
                _infoRow('时长', song.durationLabel),
                _infoRow('曲风', song.styleLabel),
                _infoRow('情绪', song.mood),
                _infoRow(
                  '人声',
                  song.vocalEngine == 'tts' ? '真人语音 TTS' : '本地共振峰合成',
                ),
                _infoRow('调性 / 速度', '${song.key} · ${song.bpm} BPM'),
                if (song.harmony.isNotEmpty)
                  _infoRow(
                    '和声',
                    '${song.harmonySettings.summary} · ${song.harmony.length} 音',
                  ),
                _infoRow('随机种子', '${song.seed}'),
                _infoRow('引擎', song.engine),
                _infoRow('生成时间', song.createdAt.toLocal().toString()),
                const SizedBox(height: 8),
                const Text(
                  '文件路径',
                  style: TextStyle(fontSize: 10.5, color: AppColors.faint),
                ),
                const SizedBox(height: 4),
                SelectableText(
                  song.filePath,
                  style: const TextStyle(
                    fontSize: 10,
                    height: 1.5,
                    color: AppColors.muted,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 78,
            child: Text(
              label,
              style: const TextStyle(fontSize: 11, color: AppColors.faint),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 11,
                height: 1.45,
                color: AppColors.muted,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.player,
      builder: (BuildContext context, Widget? child) {
        final song = widget.player.song ?? widget.song;
        final colors = coverGradient('${song.title}${song.style}');
        return Stack(
          children: <Widget>[
            AppBackground(
              accent: colors.first,
              child: SafeArea(
                child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                final height = constraints.maxHeight;
                final hideCover = height < 620;
                final compact = height < 730;
                final coverSize = compact ? 108.0 : 148.0;
                return Column(
                  children: <Widget>[
                    _buildHeader(song),
                    if (!hideCover) ...<Widget>[
                      const SizedBox(height: 6),
                      _buildCover(song, coverSize, colors),
                      const SizedBox(height: 12),
                    ] else
                      const SizedBox(height: 4),
                    _buildTitle(song),
                    SizedBox(height: compact ? 8 : 14),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 22),
                      child: WaveformView(
                        samples: song.waveform,
                        progress: _isCurrent(song) ? widget.player.progress : 0,
                        height: compact ? 48 : 60,
                        activeColor: colors.first,
                        activeColorEnd: colors.last,
                        onSeek: (double value) => _seek(song, value),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Row(
                        children: <Widget>[
                          Text(
                            formatClock(
                              _isCurrent(song)
                                  ? widget.player.position.inMilliseconds / 1000
                                  : 0,
                            ),
                            style: const TextStyle(
                              fontSize: 10,
                              color: AppColors.muted,
                              fontFeatures: <FontFeature>[
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          const Spacer(),
                          Text(
                            formatClock(song.durationSecs),
                            style: const TextStyle(
                              fontSize: 10,
                              color: AppColors.muted,
                              fontFeatures: <FontFeature>[
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 2),
                    _buildControls(song, colors),
                    const SizedBox(height: 6),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: _buildTabs(),
                    ),
                    const SizedBox(height: 6),
                    Expanded(child: _buildTabBody(song)),
                  ],
                );
              },
            ),
          ),
            ),
            if (_busyExport != null) _buildExportOverlay(song),
          ],
        );
      },
    );
  }

  Widget _buildExportOverlay(Song song) {
    final label = switch (_busyExport) {
      'midi' => '正在导出 MIDI',
      'ttsstem' => '正在拼装人声分轨',
      'remix' => '正在按新混音重新渲染',
      _ => '正在导出分轨',
    };
    return Positioned.fill(
      child: ColoredBox(
        color: Colors.black.withValues(alpha: 0.72),
        child: Center(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 36),
            padding: const EdgeInsets.fromLTRB(22, 22, 22, 20),
            decoration: BoxDecoration(
              color: const Color(0xFF171B30),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const SizedBox(
                  width: 34,
                  height: 34,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.6,
                    color: AppColors.cyan,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  widget.studio.status.isEmpty ? '正在准备…' : widget.studio.status,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 11.5,
                    height: 1.6,
                    color: AppColors.muted,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '《${song.title}》',
                  style: const TextStyle(
                    fontSize: 10.5,
                    color: AppColors.faint,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(Song song) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 4, 6, 0),
      child: Row(
        children: <Widget>[
          IconButton(
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 28),
            color: AppColors.text,
            tooltip: '收起',
          ),
          const Expanded(
            child: Column(
              children: <Widget>[
                Text(
                  '正在播放',
                  style: TextStyle(
                    fontSize: 10,
                    letterSpacing: 2,
                    color: AppColors.faint,
                  ),
                ),
                SizedBox(height: 1),
                Text(
                  '声澜音乐',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: () => _share(song),
            icon: const Icon(Icons.ios_share_rounded, size: 20),
            color: AppColors.muted,
            tooltip: '分享 MP3',
          ),
          PopupMenuButton<String>(
            icon: const Icon(
              Icons.more_horiz_rounded,
              size: 22,
              color: AppColors.muted,
            ),
            color: const Color(0xFF1A1E33),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            onSelected: (String value) {
              if (value == 'info') _showInfo(song);
              if (value == 'share') _share(song);
              if (value == 'midi') _export(song, 'midi');
              if (value == 'stems') _export(song, 'stems');
              if (value == 'ttsstem') _export(song, 'ttsstem');
              if (value == 'musicxml') _exportScoreXml(song);
              if (value == 'scorepdf') _exportScorePdf(song);
              if (value == 'mix') _openMixEditor(song);
              if (value == 'project') _saveProject(song);
              if (value == 'delete') _delete(song);
            },
            itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
              PopupMenuItem<String>(
                value: 'info',
                child: Row(
                  children: <Widget>[
                    Icon(Icons.info_outline_rounded, size: 18),
                    SizedBox(width: 10),
                    Text('文件信息'),
                  ],
                ),
              ),
              PopupMenuItem<String>(
                value: 'share',
                child: Row(
                  children: <Widget>[
                    Icon(Icons.ios_share_rounded, size: 18),
                    SizedBox(width: 10),
                    Text('分享 MP3'),
                  ],
                ),
              ),
              PopupMenuDivider(),
              PopupMenuItem<String>(
                value: 'midi',
                child: Row(
                  children: <Widget>[
                    Icon(Icons.piano_rounded, size: 18),
                    SizedBox(width: 10),
                    Text('导出 MIDI'),
                  ],
                ),
              ),
              PopupMenuItem<String>(
                value: 'stems',
                child: Row(
                  children: <Widget>[
                    Icon(Icons.graphic_eq_rounded, size: 18),
                    SizedBox(width: 10),
                    Text('导出分轨 WAV'),
                  ],
                ),
              ),
              if (song.ttsStemDir.isNotEmpty)
                const PopupMenuItem<String>(
                  value: 'ttsstem',
                  child: Row(
                    children: <Widget>[
                      Icon(Icons.record_voice_over_rounded, size: 18),
                      SizedBox(width: 10),
                      Text('导出人声分轨'),
                    ],
                  ),
                ),
              const PopupMenuItem<String>(
                value: 'musicxml',
                child: Row(
                  children: <Widget>[
                    Icon(Icons.description_outlined, size: 18),
                    SizedBox(width: 10),
                    Text('导出乐谱 MusicXML'),
                  ],
                ),
              ),
              const PopupMenuItem<String>(
                value: 'scorepdf',
                child: Row(
                  children: <Widget>[
                    Icon(Icons.picture_as_pdf_outlined, size: 18),
                    SizedBox(width: 10),
                    Text('导出乐谱 PDF'),
                  ],
                ),
              ),
              const PopupMenuItem<String>(
                value: 'mix',
                child: Row(
                  children: <Widget>[
                    Icon(Icons.tune_rounded, size: 18),
                    SizedBox(width: 10),
                    Text('调音台 / 和弦编辑'),
                  ],
                ),
              ),
              const PopupMenuItem<String>(
                value: 'project',
                child: Row(
                  children: <Widget>[
                    Icon(Icons.save_outlined, size: 18),
                    SizedBox(width: 10),
                    Text('保存工程文件'),
                  ],
                ),
              ),
              PopupMenuDivider(),
              PopupMenuItem<String>(
                value: 'delete',
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.delete_outline_rounded,
                      size: 18,
                      color: AppColors.danger,
                    ),
                    SizedBox(width: 10),
                    Text(
                      '删除',
                      style: TextStyle(color: AppColors.danger),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCover(Song song, double size, List<Color> colors) {
    final playing = _isCurrent(song) && widget.player.playing;
    return Center(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(size * 0.26),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: colors,
          ),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: colors.first.withValues(alpha: 0.45),
              blurRadius: 42,
              offset: const Offset(0, 18),
            ),
          ],
        ),
        child: Stack(
          children: <Widget>[
            Positioned(
              top: -size * 0.2,
              right: -size * 0.15,
              child: Container(
                width: size * 0.7,
                height: size * 0.7,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: 0.16),
                ),
              ),
            ),
            Positioned(
              bottom: size * 0.12,
              left: size * 0.12,
              child: Text(
                styleIcon(song.style),
                style: TextStyle(fontSize: size * 0.3),
              ),
            ),
            Center(
              child: Icon(
                playing ? Icons.graphic_eq_rounded : Icons.music_note_rounded,
                size: size * 0.32,
                color: Colors.white.withValues(alpha: 0.9),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTitle(Song song) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        children: <Widget>[
          Text(
            song.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 6,
            runSpacing: 5,
            children: <Widget>[
              _tag(song.styleLabel, AppColors.violet),
              _tag(song.mood, AppColors.cyan),
              _tag('${song.key} · ${song.bpm} BPM', AppColors.muted),
              _tag(
                song.vocalEngine == 'tts' ? 'TTS 真人声' : '共振峰人声',
                AppColors.mint,
              ),
              if (song.engine.startsWith('shenglan'))
                _tag('本地渲染', AppColors.mint),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildControls(Song song, List<Color> colors) {
    final isCurrent = _isCurrent(song);
    final playing = isCurrent && widget.player.playing;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: <Widget>[
        IconButton(
          onPressed: widget.player.toggleShuffle,
          icon: Icon(
            Icons.shuffle_rounded,
            size: 20,
            color: widget.player.shuffle ? AppColors.violet : AppColors.faint,
          ),
          tooltip: '随机播放',
        ),
        IconButton(
          onPressed: widget.player.previous,
          icon: const Icon(Icons.skip_previous_rounded, size: 32),
          color: AppColors.text,
          tooltip: '上一首',
        ),
        _playButton(song, playing, colors),
        IconButton(
          onPressed: widget.player.next,
          icon: const Icon(Icons.skip_next_rounded, size: 32),
          color: AppColors.text,
          tooltip: '下一首',
        ),
        IconButton(
          onPressed: widget.player.cycleRepeat,
          icon: Icon(
            widget.player.repeat == PlaybackRepeat.one
                ? Icons.repeat_one_rounded
                : Icons.repeat_rounded,
            size: 20,
            color: widget.player.repeat == PlaybackRepeat.off
                ? AppColors.faint
                : AppColors.violet,
          ),
          tooltip: '循环模式',
        ),
      ],
    );
  }

  Widget _playButton(Song song, bool playing, List<Color> colors) {
    final isCurrent = _isCurrent(song);
    final buffering = isCurrent && widget.player.buffering;
    return GestureDetector(
      onTap: () => _toggle(song),
      child: Container(
        width: 66,
        height: 66,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: colors,
          ),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: colors.first.withValues(alpha: 0.5),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: buffering
            ? const Padding(
                padding: EdgeInsets.all(20),
                child: CircularProgressIndicator(
                  strokeWidth: 2.4,
                  color: Color(0xFF0A0C18),
                ),
              )
            : Icon(
                playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                size: 38,
                color: const Color(0xFF0A0C18),
              ),
      ),
    );
  }

  Widget _buildTabs() {
    const labels = <String>['歌词', '和弦', '旋律', '乐谱'];
    return Container(
      height: 38,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: <Widget>[
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: GestureDetector(
                onTap: () => setState(() => _tab = i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _tab == i
                        ? AppColors.violet.withValues(alpha: 0.26)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Text(
                    labels[i],
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight:
                          _tab == i ? FontWeight.w700 : FontWeight.w500,
                      color: _tab == i ? AppColors.text : AppColors.muted,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTabBody(Song song) {
    switch (_tab) {
      case 1:
        return _buildChords(song);
      case 2:
        return _buildMelody(song);
      case 3:
        return _buildScore(song);
      default:
        return _buildLyrics(song);
    }
  }

  Widget _buildScore(Song song) {
    final position = _isCurrent(song) ? widget.player.position : Duration.zero;
    // 谱面编辑只对「刚生成/当前工程」的歌开放：拖拽改的是旋律数据，
    // 音频要重新渲染才会重唱。
    final editable = song == widget.studio.latest;
    return ScoreView(
      song: song,
      position: position,
      onSeek: (double fraction) => _seek(song, fraction),
      onEditPitch: editable
          ? (double startSecs, int midi) =>
              widget.studio.editMelodyPitch(startSecs, midi)
          : null,
    );
  }

  /// 导出 MusicXML：MuseScore / Sibelius / Dorico 都能直接打开。
  Future<void> _exportScoreXml(Song song) async {
    try {
      final xml = ScoreExportService.musicXml(song);
      final dir = widget.library.exportsDirPath;
      if (dir == null) throw StateError('导出目录尚未准备好');
      final safe = song.title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final file = File(p.join(dir, '${safe}_${song.seed}.musicxml'));
      await file.writeAsString(xml, flush: true);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('乐谱已导出：${p.basename(file.path)}')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('导出 MusicXML 失败：$e')),
      );
    }
  }

  /// 导出矢量 PDF：与屏幕共用同一套排版，输出路径与文字（非位图），
  /// 自动分页，可无损缩放、可选中文字。
  Future<void> _exportScorePdf(Song song) async {
    try {
      final result = await ScoreExportService.vectorPdf(song, title: song.title);
      final dir = widget.library.exportsDirPath;
      if (dir == null) throw StateError('导出目录尚未准备好');
      final safe = song.title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final file = File(p.join(dir, '${safe}_${song.seed}.pdf'));
      await file.writeAsBytes(result.bytes, flush: true);
      if (!mounted) return;
      final hint = result.missingGlyphs > 0
          ? '；${result.missingGlyphs} 个生僻字未收录，显示为方框'
          : '';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'PDF 已导出：${p.basename(file.path)}'
            '（${result.pages} 页 · ${(result.bytes.length / 1024).toStringAsFixed(0)} KB$hint）',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('导出 PDF 失败：$e')),
      );
    }
  }

  Widget _buildLyrics(Song song) {
    final timeline = song.timeline;
    if (timeline.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(24, 10, 24, 30),
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(16),
            decoration: glassDecoration(radius: 18),
            child: SelectableText(
              song.lyrics.isEmpty ? '这是一首纯器乐作品。' : song.lyrics,
              style: const TextStyle(fontSize: 13.5, height: 2.0),
            ),
          ),
        ],
      );
    }

    final currentSeconds =
        _isCurrent(song) ? widget.player.position.inMilliseconds / 1000 : -1.0;
    final currentIndex = song.lineIndexAt(currentSeconds);
    final children = <Widget>[];
    String? lastSection;
    for (var i = 0; i < timeline.length; i++) {
      final line = timeline[i];
      if (line.section != lastSection) {
        if (lastSection != null) {
          children.add(const SizedBox(height: 6));
        }
        children.add(_sectionHeader(line.section));
        lastSection = line.section;
      }
      final key = _lineKeys.putIfAbsent(i, () => GlobalKey());
      children.add(
        _lyricLine(
          key: key,
          line: line,
          active: i == currentIndex,
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 34),
      children: children,
    );
  }

  Widget _sectionHeader(String name) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 4),
      child: Row(
        children: <Widget>[
          Container(
            width: 3,
            height: 12,
            decoration: BoxDecoration(
              color: AppColors.violet,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 7),
          Text(
            name,
            style: const TextStyle(
              fontSize: 10.5,
              color: AppColors.violet,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
            ),
          ),
        ],
      ),
    );
  }

  Widget _lyricLine({
    required GlobalKey key,
    required LineTiming line,
    required bool active,
  }) {
    return AnimatedContainer(
      key: key,
      duration: const Duration(milliseconds: 260),
      margin: const EdgeInsets.symmetric(vertical: 1.5),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: active
            ? AppColors.violet.withValues(alpha: 0.13)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          AnimatedContainer(
            duration: const Duration(milliseconds: 260),
            width: 2.4,
            height: 20,
            decoration: BoxDecoration(
              color: active ? AppColors.cyan : Colors.transparent,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              line.text,
              style: TextStyle(
                fontSize: active ? 15.5 : 14,
                height: 1.6,
                color: active ? AppColors.text : AppColors.muted,
                fontWeight: active ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
          ),
          if (active)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(
                formatClock(line.start),
                style: const TextStyle(
                  fontSize: 9.5,
                  color: AppColors.cyan,
                  fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildChords(Song song) {
    final sections = song.sections;
    final chords = song.chords;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 34),
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(14),
          decoration: glassDecoration(radius: 18),
          child: Row(
            children: <Widget>[
              _stat('调性', song.key),
              _divider(),
              _stat('速度', '${song.bpm}'),
              _divider(),
              _stat('拍号', '4/4'),
              _divider(),
              _stat('和弦', '${chords.length}'),
            ],
          ),
        ),
        const SizedBox(height: 12),
        for (final section in sections)
          _buildSectionChords(
            section,
            chords.where((ChordEvent c) => c.section == section.name).toList(),
          ),
        if (sections.isEmpty)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: glassDecoration(radius: 18),
            child: const Text(
              '暂无和弦数据',
              style: TextStyle(fontSize: 12, color: AppColors.muted),
            ),
          ),
      ],
    );
  }

  Widget _buildSectionChords(SectionInfo section, List<ChordEvent> chords) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        decoration: glassDecoration(radius: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Text(
                  section.name,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  _kindLabel(section.kind),
                  style: const TextStyle(
                    fontSize: 9.5,
                    color: AppColors.faint,
                  ),
                ),
                const Spacer(),
                Text(
                  '${section.bars} 小节 · ${formatClock(section.start)}',
                  style: const TextStyle(
                    fontSize: 9.5,
                    color: AppColors.faint,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 9),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: <Widget>[
                for (final chord in chords)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.violet.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(
                        color: AppColors.violet.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          chord.name,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (chord.degree.isNotEmpty)
                          Text(
                            chord.degree,
                            style: const TextStyle(
                              fontSize: 8.5,
                              color: AppColors.muted,
                            ),
                          ),
                      ],
                    ),
                  ),
                if (chords.isEmpty)
                  const Text(
                    '纯音乐段落',
                    style: TextStyle(fontSize: 10.5, color: AppColors.faint),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMelody(Song song) {
    final notes = song.melody;
    final low = notes.isEmpty
        ? '-'
        : _midiName(notes.map((NoteEvent n) => n.midi).reduce(math.min));
    final high = notes.isEmpty
        ? '-'
        : _midiName(notes.map((NoteEvent n) => n.midi).reduce(math.max));
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 34),
      children: <Widget>[
        Container(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
          decoration: glassDecoration(radius: 20),
          child: PianoRollView(
            notes: notes,
            chords: song.chords,
            duration: song.durationSecs,
            progress: _isCurrent(song) ? widget.player.progress : 0,
            onSeek: (double value) => _seek(song, value),
            height: 186,
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(13),
                decoration: glassDecoration(radius: 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: <Widget>[
                    _stat('音域', '$low – $high'),
                    _stat('音符', '${notes.length}'),
                    _stat('段落', '${song.sections.length}'),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        for (final section in song.sections)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 13,
                vertical: 11,
              ),
              decoration: glassDecoration(radius: 14),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: _sectionColor(section.kind),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 9),
                  Text(
                    section.name,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${formatClock(section.start)} – ${formatClock(section.end)}',
                    style: const TextStyle(
                      fontSize: 10,
                      color: AppColors.faint,
                      fontFeatures: <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _stat(String label, String value) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          value,
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: const TextStyle(fontSize: 9, color: AppColors.faint),
        ),
      ],
    );
  }

  Widget _divider() {
    return Container(
      width: 1,
      height: 22,
      color: Colors.white.withValues(alpha: 0.08),
    );
  }

  Widget _tag(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 9.5,
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Color _sectionColor(String kind) {
    switch (kind) {
      case 'chorus':
        return AppColors.pink;
      case 'pre':
        return AppColors.amber;
      case 'bridge':
        return AppColors.cyan;
      case 'intro':
      case 'outro':
        return AppColors.mint;
      default:
        return AppColors.violet;
    }
  }

  String _kindLabel(String kind) {
    switch (kind) {
      case 'chorus':
        return '副歌';
      case 'pre':
        return '预副歌';
      case 'bridge':
        return '桥段';
      case 'intro':
        return '前奏';
      case 'outro':
        return '尾声';
      case 'instrumental':
        return '纯音乐';
      default:
        return '主歌';
    }
  }

  String _midiName(int midi) {
    const names = <String>[
      'C', 'C#', 'D', 'D#', 'E', 'F',
      'F#', 'G', 'G#', 'A', 'A#', 'B',
    ];
    final octave = midi ~/ 12 - 1;
    return '${names[midi % 12]}$octave';
  }
}
