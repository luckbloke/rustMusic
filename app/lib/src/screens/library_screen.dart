import 'package:material_ui/material_ui.dart';

import '../models/project.dart';
import '../models/song.dart';
import '../services/library_service.dart';
import '../services/player_service.dart';
import '../services/share_service.dart';
import '../state/studio_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/app_background.dart';
import '../widgets/song_cover.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    required this.library,
    required this.player,
    required this.studio,
    required this.onOpenSong,
    required this.onGoCreate,
  });

  final LibraryService library;
  final PlayerService player;
  final StudioController studio;
  final ValueChanged<Song> onOpenSong;
  final VoidCallback onGoCreate;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  int _view = 0; // 0 = 作品，1 = 工程

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<Song> _filter(List<Song> songs) {
    final query = _query.trim().toLowerCase();
    if (query.isEmpty) return songs;
    return songs.where((Song song) {
      return song.title.toLowerCase().contains(query) ||
          song.style.toLowerCase().contains(query) ||
          song.mood.toLowerCase().contains(query) ||
          song.lyrics.toLowerCase().contains(query);
    }).toList();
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

  Future<bool> _confirmDelete(Song song) async {
    final result = await showDialog<bool>(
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
    return result ?? false;
  }

  Future<void> _delete(Song song) async {
    if (widget.player.song?.filePath == song.filePath) {
      await widget.player.stop();
    }
    await widget.library.remove(song);
  }

  @override
  Widget build(BuildContext context) {
    return AppBackground(
      child: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: widget.library,
          builder: (BuildContext context, Widget? child) {
            final all = widget.library.songs;
            final songs = _filter(all);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 14, 0),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: <Widget>[
                      const Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '曲库',
                            style: TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.2,
                            ),
                          ),
                          SizedBox(height: 3),
                          Text(
                            '你的每一首 AI 作品',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: AppColors.muted,
                            ),
                          ),
                        ],
                      ),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.violet.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: AppColors.violet.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Text(
                          '${all.length} 首',
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppColors.violet,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 14, 18, 2),
                  child: Row(
                    children: <Widget>[
                      _viewChip('作品', all.length, 0),
                      const SizedBox(width: 8),
                      _viewChip('工程', widget.library.projects.length, 1),
                    ],
                  ),
                ),
                if (_view == 0 && all.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 12, 18, 4),
                    child: TextField(
                      controller: _searchController,
                      onChanged: (String value) =>
                          setState(() => _query = value),
                      style: const TextStyle(fontSize: 13),
                      decoration: InputDecoration(
                        hintText: '搜索歌名、曲风或歌词…',
                        hintStyle: const TextStyle(
                          fontSize: 12.5,
                          color: AppColors.faint,
                        ),
                        prefixIcon: const Icon(
                          Icons.search_rounded,
                          size: 19,
                          color: AppColors.muted,
                        ),
                        suffixIcon: _query.isEmpty
                            ? null
                            : IconButton(
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() => _query = '');
                                },
                                icon: const Icon(
                                  Icons.close_rounded,
                                  size: 17,
                                ),
                                color: AppColors.muted,
                              ),
                        filled: true,
                        fillColor: const Color(0x0DFFFFFF),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 12,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: const BorderSide(color: AppColors.border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: const BorderSide(color: AppColors.border),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(
                            color: AppColors.violet.withValues(alpha: 0.7),
                          ),
                        ),
                      ),
                    ),
                  ),
                Expanded(
                  child: _view == 1
                      ? _buildProjects(widget.library.projects)
                      : all.isEmpty
                          ? _buildEmpty()
                          : songs.isEmpty
                              ? _buildNoResult()
                              : ListView.builder(
                                  padding: const EdgeInsets.fromLTRB(
                                    18,
                                    12,
                                    18,
                                    26,
                                  ),
                                  itemCount: songs.length,
                                  itemBuilder:
                                      (BuildContext context, int index) {
                                    return _buildTile(context, songs[index]);
                                  },
                                ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _viewChip(String label, int count, int value) {
    final selected = _view == value;
    return GestureDetector(
      onTap: () => setState(() => _view = value),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.violet.withValues(alpha: 0.24)
              : Colors.white.withValues(alpha: 0.045),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? AppColors.violet.withValues(alpha: 0.7)
                : AppColors.border,
          ),
        ),
        child: Text(
          '$label $count',
          style: TextStyle(
            fontSize: 11.5,
            color: selected ? AppColors.text : AppColors.muted,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  Widget _buildProjects(List<ProjectFile> projects) {
    if (projects.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 36),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 84,
                height: 84,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    colors: <Color>[
                      AppColors.cyan.withValues(alpha: 0.24),
                      AppColors.violet.withValues(alpha: 0.12),
                    ],
                  ),
                  border: Border.all(color: AppColors.border),
                ),
                child: const Icon(
                  Icons.inventory_2_outlined,
                  size: 34,
                  color: AppColors.cyan,
                ),
              ),
              const SizedBox(height: 18),
              const Text(
                '还没有工程文件',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              const Text(
                '在创作页或播放页点「保存工程」，\n就能把曲风、歌词、人声设置完整存下来。',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.7,
                  color: AppColors.muted,
                ),
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: widget.onGoCreate,
                icon: const Icon(Icons.auto_awesome, size: 18),
                label: const Text('去创作'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.cyan,
                  foregroundColor: const Color(0xFF04222A),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 26),
      itemCount: projects.length,
      itemBuilder: (BuildContext context, int index) {
        return _buildProjectTile(projects[index]);
      },
    );
  }

  Widget _buildProjectTile(ProjectFile project) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => _applyProject(project),
          borderRadius: BorderRadius.circular(20),
          child: Ink(
            padding: const EdgeInsets.all(12),
            decoration: glassDecoration(radius: 20),
            child: Row(
              children: <Widget>[
                Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: <Color>[
                        AppColors.cyan.withValues(alpha: 0.28),
                        AppColors.violet.withValues(alpha: 0.16),
                      ],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(15),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: const Icon(
                    Icons.inventory_2_outlined,
                    size: 22,
                    color: AppColors.cyan,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        project.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 5,
                        runSpacing: 4,
                        children: <Widget>[
                          _tag(project.styleLabel, AppColors.violet),
                          if (project.mood.isNotEmpty)
                            _tag(project.mood, AppColors.cyan),
                          if (project.key.isNotEmpty)
                            _tag('${project.key} · ${project.bpm}', AppColors.muted),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${project.dateLabel} · '
                        '${project.vocalEngine == 'tts' ? 'TTS 人声' : '本地人声'}'
                        '${project.songId.isNotEmpty ? ' · 已生成' : ' · 草稿'}',
                        style: const TextStyle(
                          fontSize: 10.5,
                          color: AppColors.faint,
                        ),
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  icon: const Icon(
                    Icons.more_vert_rounded,
                    size: 20,
                    color: AppColors.muted,
                  ),
                  color: const Color(0xFF1A1E33),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  onSelected: (String action) {
                    if (action == 'restore') _applyProject(project);
                    if (action == 'delete') _confirmDeleteProject(project);
                  },
                  itemBuilder: (BuildContext context) =>
                      const <PopupMenuEntry<String>>[
                    PopupMenuItem<String>(
                      value: 'restore',
                      child: Row(
                        children: <Widget>[
                          Icon(Icons.restore_rounded, size: 18),
                          SizedBox(width: 10),
                          Text('载入创作页'),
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
                            '删除工程',
                            style: TextStyle(color: AppColors.danger),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _applyProject(ProjectFile project) {
    widget.studio.applyProject(project);
    widget.onGoCreate();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已载入工程《${project.title}》，可直接重新生成')),
    );
  }

  Future<void> _confirmDeleteProject(ProjectFile project) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        backgroundColor: const Color(0xFF161A2E),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
        ),
        title: const Text('删除工程'),
        content: Text(
          '确定删除工程《${project.title}》吗？\n已生成的 MP3 不会受影响。',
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
    if (ok == true) {
      await widget.library.deleteProject(project);
    }
  }

  Widget _buildEmpty() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  colors: <Color>[
                    AppColors.violet.withValues(alpha: 0.28),
                    AppColors.cyan.withValues(alpha: 0.12),
                  ],
                ),
                border: Border.all(color: AppColors.border),
              ),
              child: const Icon(
                Icons.library_music_rounded,
                size: 40,
                color: AppColors.violet,
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              '还没有作品',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            const Text(
              '去创作页写下第一句灵感，\n声澜会把它变成一首完整的歌。',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                height: 1.7,
                color: AppColors.muted,
              ),
            ),
            const SizedBox(height: 22),
            FilledButton.icon(
              onPressed: widget.onGoCreate,
              icon: const Icon(Icons.auto_awesome, size: 18),
              label: const Text('开始创作'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.violet,
                foregroundColor: const Color(0xFF0A0C18),
                padding: const EdgeInsets.symmetric(
                  horizontal: 22,
                  vertical: 13,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNoResult() {
    return const Center(
      child: Text(
        '没有匹配的作品',
        style: TextStyle(fontSize: 12.5, color: AppColors.muted),
      ),
    );
  }

  Widget _buildTile(BuildContext context, Song song) {
    final isCurrent = widget.player.song?.filePath == song.filePath;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => widget.onOpenSong(song),
          borderRadius: BorderRadius.circular(20),
          child: Ink(
            padding: const EdgeInsets.all(12),
            decoration: glassDecoration(radius: 20),
            child: Row(
              children: <Widget>[
                SongCover(
                  seed: song.title,
                  style: song.style,
                  size: 58,
                  playing: isCurrent && widget.player.playing,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              song.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (isCurrent) ...<Widget>[
                            const SizedBox(width: 6),
                            Container(
                              width: 5,
                              height: 5,
                              decoration: const BoxDecoration(
                                color: AppColors.mint,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 5,
                        runSpacing: 4,
                        children: <Widget>[
                          _tag(song.styleLabel, AppColors.violet),
                          _tag(song.mood, AppColors.cyan),
                          _tag(song.key, AppColors.muted),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${song.dateLabel} · ${song.durationLabel}'
                        '${song.sizeBytes > 0 ? ' · ${formatSize(song.sizeBytes)}' : ''}',
                        style: const TextStyle(
                          fontSize: 10.5,
                          color: AppColors.faint,
                        ),
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  icon: const Icon(
                    Icons.more_vert_rounded,
                    size: 20,
                    color: AppColors.muted,
                  ),
                  color: const Color(0xFF1A1E33),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  onSelected: (String action) {
                    switch (action) {
                      case 'play':
                        widget.player.playSong(song, queue: widget.library.songs);
                        widget.onOpenSong(song);
                        break;
                      case 'share':
                        _share(song);
                        break;
                      case 'delete':
                        _confirmDelete(song).then((bool ok) {
                          if (ok) _delete(song);
                        });
                        break;
                    }
                  },
                  itemBuilder: (BuildContext context) =>
                      const <PopupMenuEntry<String>>[
                    PopupMenuItem<String>(
                      value: 'play',
                      child: Row(
                        children: <Widget>[
                          Icon(Icons.play_arrow_rounded, size: 18),
                          SizedBox(width: 10),
                          Text('播放'),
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
          ),
        ),
      ),
    );
  }

  Widget _tag(String text, Color color) {
    if (text.trim().isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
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
}
