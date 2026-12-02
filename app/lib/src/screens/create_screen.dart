import 'package:material_ui/material_ui.dart';

import '../models/song.dart';
import '../state/studio_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/app_background.dart';
import '../widgets/equalizer_bars.dart';
import '../widgets/song_cover.dart';

class CreateScreen extends StatefulWidget {
  const CreateScreen({
    super.key,
    required this.studio,
    required this.onOpenSong,
  });

  final StudioController studio;
  final ValueChanged<Song> onOpenSong;

  @override
  State<CreateScreen> createState() => _CreateScreenState();
}

class _CreateScreenState extends State<CreateScreen> {
  final TextEditingController _keywordController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  /// 创作页各模块的展开状态：曲风 / 音乐参数 / 歌词默认收起，
  /// hero、灵感输入和最新作品保持常开。
  final Map<String, bool> _expanded = <String, bool>{};

  /// 歌词模块的位置，生成完成后展开并滚动到这里。
  final GlobalKey _lyricsKey = GlobalKey();

  static const List<String> _quickTopics = <String>[
    '夏夜的天台',
    '城市雨夜',
    '末班地铁',
    '海边的告别',
    '旧时光来信',
  ];

  @override
  void dispose() {
    _keywordController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _generateLyrics() async {
    FocusScope.of(context).unfocus();
    await widget.studio.generateLyrics();
    if (!mounted) return;
    final notice = widget.studio.notice;
    if (notice != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(notice), duration: const Duration(seconds: 4)),
      );
    }
    if (widget.studio.lyrics != null) {
      if (mounted) setState(() => _expanded['lyrics'] = true);
      // 等折叠动画把歌词模块撑开后再滚动，否则会停在收起时的高度。
      await Future<void>.delayed(const Duration(milliseconds: 260));
      if (!mounted) return;
      final lyricsContext = _lyricsKey.currentContext;
      if (lyricsContext != null && lyricsContext.mounted) {
        await Scrollable.ensureVisible(
          lyricsContext,
          duration: const Duration(milliseconds: 380),
          curve: Curves.easeOutCubic,
          alignment: 0.15,
        );
      } else if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 420),
          curve: Curves.easeOutCubic,
        );
      }
    }
  }

  void _stopLyrics() {
    widget.studio.cancelStreamingLyrics();
  }

  Future<void> _compose() async {
    FocusScope.of(context).unfocus();
    final song = await widget.studio.compose();
    if (!mounted) return;
    if (song != null) {
      widget.onOpenSong(song);
    }
  }

  void _useTopic(String topic) {
    widget.studio.topicController.text = topic;
    widget.studio.clearMessages();
  }

  @override
  Widget build(BuildContext context) {
    return AppBackground(
      child: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: widget.studio,
          builder: (BuildContext context, Widget? child) {
            final studio = widget.studio;
            return ListView(
              controller: _scrollController,
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 30),
              children: <Widget>[
                _buildHeader(studio),
                const SizedBox(height: 18),
                _buildHero(),
                const SizedBox(height: 14),
                _buildInspiration(studio),
                const SizedBox(height: 14),
                _buildStyle(studio),
                const SizedBox(height: 14),
                _buildMusicSettings(studio),
                const SizedBox(height: 18),
                _buildActions(studio),
                const SizedBox(height: 16),
                if (studio.composing || studio.exporting) ...<Widget>[
                  _buildProgress(studio),
                  const SizedBox(height: 14),
                ],
                if (studio.error != null) ...<Widget>[
                  _buildMessage(
                    text: studio.error!,
                    color: AppColors.danger,
                    icon: Icons.error_outline_rounded,
                    onClose: studio.clearMessages,
                  ),
                  const SizedBox(height: 14),
                ],
                if (studio.notice != null) ...<Widget>[
                  _buildMessage(
                    text: studio.notice!,
                    color: AppColors.amber,
                    icon: Icons.cloud_off_rounded,
                    onClose: studio.clearMessages,
                  ),
                  const SizedBox(height: 14),
                ],
                _buildLyrics(studio),
                if (studio.latest != null && !studio.busy) ...<Widget>[
                  const SizedBox(height: 14),
                  _buildLatest(studio, studio.latest!),
                ],
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildHeader(StudioController studio) {
    final accent = studio.composing
        ? AppColors.amber
        : (studio.usedCloud ? AppColors.cyan : AppColors.violet);
    return Row(
      children: <Widget>[
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: <Color>[AppColors.violet, AppColors.cyan],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(14),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: AppColors.violet.withValues(alpha: 0.45),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: const Icon(
            Icons.graphic_eq_rounded,
            color: Color(0xFF090B16),
            size: 26,
          ),
        ),
        const SizedBox(width: 12),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '声澜音乐',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 2.4,
                ),
              ),
              SizedBox(height: 2),
              Text(
                'AI 写词 · 编曲 · 成歌',
                style: TextStyle(
                  fontSize: 10.5,
                  color: AppColors.muted,
                  letterSpacing: 1.4,
                ),
              ),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: accent.withValues(alpha: 0.35)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: accent,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                studio.engineBadge,
                style: TextStyle(
                  fontSize: 10.5,
                  color: accent,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildHero() {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: AppColors.border),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            AppColors.violet.withValues(alpha: 0.26),
            AppColors.pink.withValues(alpha: 0.08),
            AppColors.cyan.withValues(alpha: 0.05),
          ],
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: AppColors.violet.withValues(alpha: 0.16),
            blurRadius: 32,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Text(
                  '✦  AI STUDIO',
                  style: TextStyle(
                    fontSize: 9.5,
                    letterSpacing: 1.8,
                    color: AppColors.cyan,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const Spacer(),
              const Text(
                'Rust DSP · 44.1 kHz',
                style: TextStyle(fontSize: 9.5, color: AppColors.faint),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Text(
            '把此刻的心情\n写成一首歌',
            style: TextStyle(
              fontSize: 26,
              height: 1.32,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.6,
            ),
          ),
          const SizedBox(height: 9),
          Text(
            '一句灵感交给声澜：自动写词、编排和声与鼓组，\n'
            '合成人声旋律，并渲染成可播放、可分享的 MP3。',
            style: TextStyle(
              fontSize: 12.5,
              height: 1.75,
              color: AppColors.muted.withValues(alpha: 0.95),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInspiration(StudioController studio) {
    return _glass(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _label('灵感主题', icon: Icons.lightbulb_outline_rounded),
          const SizedBox(height: 12),
          TextField(
            controller: studio.topicController,
            maxLines: 2,
            minLines: 1,
            maxLength: 40,
            style: const TextStyle(fontSize: 14, height: 1.5),
            decoration: _inputDecoration(
              hint: '例如：夏夜的天台、末班地铁、海边的告别…',
              counterText: '',
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final topic in _quickTopics)
                ActionChip(
                  label: Text(topic),
                  onPressed: () => _useTopic(topic),
                  backgroundColor: Colors.white.withValues(alpha: 0.05),
                  side: const BorderSide(color: AppColors.border),
                  labelStyle: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.muted,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  visualDensity: VisualDensity.compact,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              const Text(
                '意象关键词',
                style: TextStyle(fontSize: 11.5, color: AppColors.muted),
              ),
              const Spacer(),
              Text(
                '${studio.keywords.length}/6',
                style: const TextStyle(fontSize: 10.5, color: AppColors.faint),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              for (final keyword in studio.keywords)
                InputChip(
                  label: Text(keyword),
                  onDeleted: () => studio.removeKeyword(keyword),
                  deleteIconColor: AppColors.muted,
                  backgroundColor: AppColors.violet.withValues(alpha: 0.16),
                  side: BorderSide(
                    color: AppColors.violet.withValues(alpha: 0.3),
                  ),
                  labelStyle: const TextStyle(
                    fontSize: 12,
                    color: AppColors.text,
                  ),
                  visualDensity: VisualDensity.compact,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              SizedBox(
                width: 118,
                height: 36,
                child: TextField(
                  controller: _keywordController,
                  style: const TextStyle(fontSize: 12),
                  textInputAction: TextInputAction.done,
                  onSubmitted: (String value) {
                    studio.addKeyword(value);
                    _keywordController.clear();
                  },
                  decoration: _inputDecoration(
                    hint: '+ 添加意象',
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStyle(StudioController studio) {
    return _fold(
      id: 'style',
      title: '曲风与情绪',
      subtitle: '${studio.styleLabel} · ${studio.mood}',
      icon: Icons.palette_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final style in kStyles)
                _choice(
                  label: '${styleIcon(style)}  $style',
                  selected: studio.style == style,
                  onTap: () => studio.setStyle(style),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final mood in kMoods)
                _choice(
                  label: mood,
                  selected: studio.mood == mood,
                  onTap: () => studio.setMood(mood),
                ),
            ],
          ),
          const SizedBox(height: 14),
          const Divider(color: Color(0x14FFFFFF), height: 4),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              const Icon(
                Icons.join_inner_rounded,
                size: 16,
                color: AppColors.cyan,
              ),
              const SizedBox(width: 7),
              const Text(
                '曲风融合',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              Text(
                studio.styleLabel,
                style: const TextStyle(
                  fontSize: 10.5,
                  color: AppColors.cyan,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '在 8 维曲风/情绪 embedding 之间连续插值，得到更细腻的混合风格。',
            style: TextStyle(
              fontSize: 10.5,
              height: 1.55,
              color: AppColors.faint.withValues(alpha: 0.95),
            ),
          ),
          const SizedBox(height: 9),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: <Widget>[
              _choice(
                label: '不融合',
                selected: studio.styleSecond.isEmpty,
                onTap: () => studio.setStyleSecond(''),
                compact: true,
              ),
              for (final style in kStyles)
                if (style != studio.style)
                  _choice(
                    label: style,
                    selected: studio.styleSecond == style,
                    onTap: () => studio.setStyleSecond(style),
                    compact: true,
                  ),
            ],
          ),
          if (studio.styleSecond.isNotEmpty) ...<Widget>[
            const SizedBox(height: 4),
            Slider(
              value: studio.styleMix.clamp(0.05, 0.95),
              min: 0.05,
              max: 0.95,
              divisions: 18,
              activeColor: AppColors.cyan,
              inactiveColor: Colors.white.withValues(alpha: 0.1),
              onChanged: studio.busy
                  ? null
                  : (double value) => studio.setStyleMix(value),
            ),
            Row(
              children: <Widget>[
                Text(
                  '${studio.style} ${((1 - studio.styleMix) * 100).round()}%',
                  style: const TextStyle(
                    fontSize: 10.5,
                    color: AppColors.violet,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                Text(
                  '${studio.styleSecond} ${(studio.styleMix * 100).round()}%',
                  style: const TextStyle(
                    fontSize: 10.5,
                    color: AppColors.cyan,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMusicSettings(StudioController studio) {
    return _fold(
      id: 'music',
      title: '音乐参数',
      subtitle:
          '${studio.key.contains('m') ? '${studio.key} 小调' : '${studio.key} 大调'}'
          ' · ${studio.bpm} BPM · ${studio.vocalEngineLabel}',
      icon: Icons.tune_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Text(
                '调性',
                style: TextStyle(fontSize: 12, color: AppColors.muted),
              ),
              const Spacer(),
              Text(
                studio.key.contains('m')
                    ? '${studio.key} 小调'
                    : '${studio.key} 大调',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.cyan,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 38,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: kKeys.length,
              separatorBuilder: (_, _) => const SizedBox(width: 7),
              itemBuilder: (BuildContext context, int index) {
                final key = kKeys[index];
                return _choice(
                  label: key,
                  selected: studio.key == key,
                  onTap: () => studio.setKey(key),
                  compact: true,
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              const Icon(Icons.speed_rounded, size: 16, color: AppColors.muted),
              const SizedBox(width: 6),
              const Text(
                '速度',
                style: TextStyle(fontSize: 12, color: AppColors.muted),
              ),
              const Spacer(),
              Text(
                '${studio.bpm} BPM',
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AppColors.cyan,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          Slider(
            value: studio.bpm.toDouble(),
            min: 60,
            max: 160,
            divisions: 100,
            activeColor: AppColors.violet,
            inactiveColor: Colors.white.withValues(alpha: 0.1),
            onChanged: studio.busy
                ? null
                : (double value) => studio.setBpm(value.round()),
          ),
          Row(
            children: <Widget>[
              const Icon(
                Icons.record_voice_over_outlined,
                size: 17,
                color: AppColors.muted,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Text(
                      '真实人声',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      studio.vocal ? studio.vocalEngineLabel : '只生成纯器乐版本',
                      style: const TextStyle(
                        fontSize: 10.5,
                        color: AppColors.faint,
                      ),
                    ),
                  ],
                ),
              ),
              Switch.adaptive(
                value: studio.vocal,
                activeTrackColor: AppColors.violet,
                onChanged: studio.busy ? null : studio.setVocal,
              ),
            ],
          ),
          if (studio.vocal) ...<Widget>[
            const SizedBox(height: 8),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: <Widget>[
                _choice(
                  label: '轻量共振峰',
                  selected: studio.vocalEngine == 'synth',
                  onTap: () => studio.setVocalEngine('synth'),
                  compact: true,
                ),
                _choice(
                  label: '高保真本地',
                  selected: studio.vocalEngine == 'hifi',
                  onTap: () => studio.setVocalEngine('hifi'),
                  compact: true,
                ),
                _choice(
                  label: 'ONNX 歌声',
                  selected: studio.vocalEngine == 'onnx',
                  onTap: () => studio.setVocalEngine('onnx'),
                  compact: true,
                ),
                _choice(
                  label: 'SoulX 歌声',
                  selected: studio.vocalEngine == 'soulx',
                  onTap: () => studio.setVocalEngine('soulx'),
                  compact: true,
                ),
                if (studio.vocalEngine == 'onnx' &&
                    studio.settings.voiceModel.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(left: 2, top: 6),
                    child: Text(
                      '未选音色包 · 回退高保真',
                      style: TextStyle(fontSize: 10, color: AppColors.amber),
                    ),
                  ),
                _choice(
                  label: studio.settings.ttsBackend == 'system'
                      ? '设备语音'
                      : '云端 TTS',
                  selected: studio.vocalEngine == 'tts',
                  onTap: () => studio.setVocalEngine('tts'),
                  compact: true,
                ),
                if (studio.ttsSelected && !studio.ttsReady)
                  const Padding(
                    padding: EdgeInsets.only(left: 2, top: 6),
                    child: Text(
                      '未配置 · 将回退本地',
                      style: TextStyle(fontSize: 10, color: AppColors.amber),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              studio.ttsSelected
                  ? (studio.ttsReady
                        ? '逐行请求 /audio/speech，再由 Rust 做时间对齐、混音与重新编码；'
                              '逐行音频会保留，可单独导出人声分轨。'
                        : '请到设置页填写 TTS 接口、Key 与音色；否则自动使用本地人声。')
                  : studio.vocalEngine == 'hifi'
                  ? '高保真本地引擎：声门脉冲 + 四组共振峰 + 气声/颤音/双声部；'
                        '可在设置中加载音色包，无需联网。'
                  : studio.vocalEngine == 'onnx'
                  ? 'ONNX 歌声引擎：拼音音素化 → 音高/声调张量 → 量化 VITS/'
                        'So-VITS 推理 → 时间对齐混音；需在设置中启用就绪的音色包。'
                  : studio.vocalEngine == 'soulx'
                  ? 'SoulX-Singer：九图扩散管线，音高跟随旋律，24 kHz 输出；'
                        '需要在设置页下载约 922 MB 的 INT8 权重，离线渲染较慢。'
                  : '轻量 Formant 合成：元音、辅音、颤音与滑音全部由 Rust DSP 生成，'
                        '渲染速度最快。',
              style: const TextStyle(
                fontSize: 10.5,
                height: 1.55,
                color: AppColors.faint,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                const Icon(
                  Icons.library_music_outlined,
                  size: 16,
                  color: AppColors.muted,
                ),
                const SizedBox(width: 7),
                const Text(
                  '和声声部',
                  style: TextStyle(fontSize: 12, color: AppColors.muted),
                ),
                const Spacer(),
                Text(
                  studio.harmony.summary,
                  style: const TextStyle(
                    fontSize: 10.5,
                    color: AppColors.faint,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: <Widget>[
                for (final entry in <List<String>>[
                  <String>['off', '关闭'],
                  <String>['third', '三度'],
                  <String>['sixth', '六度'],
                  <String>['octave', '八度'],
                ])
                  _choice(
                    label: entry[1],
                    selected: studio.harmony.mode == entry[0],
                    onTap: studio.busy
                        ? null
                        : () => studio.setHarmony(
                            studio.harmony.copyWith(mode: entry[0]),
                          ),
                    compact: true,
                  ),
                _choice(
                  label: '仅副歌',
                  selected: studio.harmony.chorusOnly,
                  onTap: studio.busy
                      ? null
                      : () => studio.setHarmony(
                          studio.harmony.copyWith(
                            chorusOnly: !studio.harmony.chorusOnly,
                          ),
                        ),
                  compact: true,
                ),
                _choice(
                  label: '经过音',
                  selected: studio.harmony.passing,
                  onTap: studio.busy
                      ? null
                      : () => studio.setHarmony(
                          studio.harmony.copyWith(
                            passing: !studio.harmony.passing,
                          ),
                        ),
                  compact: true,
                ),
                _choice(
                  label: '延留音',
                  selected: studio.harmony.suspension,
                  onTap: studio.busy
                      ? null
                      : () => studio.setHarmony(
                          studio.harmony.copyWith(
                            suspension: !studio.harmony.suspension,
                          ),
                        ),
                  compact: true,
                ),
                _choice(
                  label: '跟和弦切分',
                  selected: studio.harmony.rhythm == 'chord',
                  onTap: studio.busy
                      ? null
                      : () => studio.setHarmony(
                          studio.harmony.copyWith(
                            rhythm: studio.harmony.rhythm == 'chord'
                                ? 'melody'
                                : 'chord',
                          ),
                        ),
                  compact: true,
                ),
                for (final n in <int>[1, 2, 3, 4])
                  _choice(
                    label: '$n 声部',
                    selected: studio.harmony.voices == n,
                    onTap: studio.busy
                        ? null
                        : () => studio.setHarmony(
                            studio.harmony.copyWith(voices: n),
                          ),
                    compact: true,
                  ),
              ],
            ),
          ],
          const Divider(color: Color(0x14FFFFFF), height: 22),
          Row(
            children: <Widget>[
              const Icon(
                Icons.casino_outlined,
                size: 17,
                color: AppColors.muted,
              ),
              const SizedBox(width: 8),
              const Text(
                '随机种子',
                style: TextStyle(fontSize: 12, color: AppColors.muted),
              ),
              const Spacer(),
              Text(
                '${studio.seed}',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.text,
                  fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                onPressed: studio.busy ? null : studio.randomizeSeed,
                icon: const Icon(Icons.casino_rounded, size: 18),
                color: AppColors.violet,
                visualDensity: VisualDensity.compact,
                tooltip: '换一个种子',
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildActions(StudioController studio) {
    return Row(
      children: <Widget>[
        Expanded(
          child: OutlinedButton.icon(
            onPressed: studio.generatingLyrics
                ? (studio.streaming ? _stopLyrics : null)
                : (studio.busy ? null : _generateLyrics),
            icon: studio.generatingLyrics
                ? const Icon(Icons.stop_circle_outlined, size: 18)
                : const Icon(Icons.auto_awesome, size: 18),
            label: Text(
              studio.generatingLyrics
                  ? (studio.streaming ? '停止流式' : '写词中…')
                  : 'AI 写词',
            ),
            style: OutlinedButton.styleFrom(
              foregroundColor: studio.generatingLyrics
                  ? AppColors.amber
                  : AppColors.cyan,
              disabledForegroundColor: AppColors.faint,
              side: BorderSide(
                color:
                    (studio.generatingLyrics ? AppColors.amber : AppColors.cyan)
                        .withValues(alpha: 0.42),
              ),
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              textStyle: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          flex: 2,
          child: _GradientButton(
            onPressed: studio.busy ? null : _compose,
            busy: studio.composing,
            label: studio.composing ? '正在编曲…' : '生成歌曲',
            icon: Icons.play_arrow_rounded,
          ),
        ),
      ],
    );
  }

  Widget _buildProgress(StudioController studio) {
    return _glass(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      child: Row(
        children: <Widget>[
          const EqualizerBars(barCount: 6, height: 30),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  studio.status,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  studio.progressHint,
                  style: const TextStyle(
                    fontSize: 10.5,
                    color: AppColors.faint,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMessage({
    required String text,
    required Color color,
    required IconData icon,
    required VoidCallback onClose,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 17, color: color),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 11.5, height: 1.55, color: color),
            ),
          ),
          IconButton(
            onPressed: onClose,
            icon: const Icon(Icons.close_rounded, size: 16),
            color: color,
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }

  Widget _buildLyrics(StudioController studio) {
    final result = studio.lyrics;
    return KeyedSubtree(
      key: _lyricsKey,
      child: _fold(
        id: 'lyrics',
        title: '歌词草稿',
        subtitle: result == null
            ? '尚未生成 · 可先写一句灵感'
            : '${result.engine.startsWith('cloud') ? '云端' : '本地'}'
                  ' · ${result.sections.length} 段'
                  '${result.rhyme.isEmpty ? '' : ' · 韵脚 ${result.rhyme}'}',
        icon: Icons.edit_note_rounded,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Spacer(),
                if (result != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color:
                          (result.engine.startsWith('cloud')
                                  ? AppColors.cyan
                                  : AppColors.violet)
                              .withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      result.engine.startsWith('cloud') ? '云端' : '本地',
                      style: TextStyle(
                        fontSize: 9.5,
                        color: result.engine.startsWith('cloud')
                            ? AppColors.cyan
                            : AppColors.violet,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                IconButton(
                  onPressed: studio.busy ? null : _generateLyrics,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  color: AppColors.muted,
                  visualDensity: VisualDensity.compact,
                  tooltip: '换一版歌词',
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: studio.titleController,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              decoration: _inputDecoration(
                label: '歌名',
                hint: '留空则由 AI 命名',
                prefixIcon: const Icon(
                  Icons.music_note_rounded,
                  size: 18,
                  color: AppColors.muted,
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
              ),
            ),
            const SizedBox(height: 10),
            if (studio.streaming ||
                studio.streamingLyrics.isNotEmpty) ...<Widget>[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(13, 11, 13, 12),
                decoration: BoxDecoration(
                  color: AppColors.cyan.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: AppColors.cyan.withValues(alpha: 0.28),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppColors.cyan,
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Text(
                          '云端实时生成',
                          style: TextStyle(
                            fontSize: 11,
                            color: AppColors.cyan,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.6,
                          ),
                        ),
                        const Spacer(),
                        TextButton(
                          onPressed: studio.cancelStreamingLyrics,
                          style: TextButton.styleFrom(
                            foregroundColor: AppColors.amber,
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          child: const Text('停止'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 190),
                      child: SingleChildScrollView(
                        child: SelectableText(
                          studio.streamingLyrics.isEmpty
                              ? '正在接收第一行…'
                              : studio.streamingLyrics,
                          style: const TextStyle(
                            fontSize: 12.5,
                            height: 1.8,
                            color: AppColors.text,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
            Container(
              decoration: BoxDecoration(
                color: const Color(0x33000000),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0x14FFFFFF)),
              ),
              child: TextField(
                controller: studio.lyricsController,
                minLines: 9,
                maxLines: null,
                keyboardType: TextInputType.multiline,
                style: const TextStyle(fontSize: 14, height: 1.9),
                decoration: const InputDecoration(
                  hintText: '歌词会出现在这里，也可以直接手写…',
                  hintStyle: TextStyle(fontSize: 13, color: AppColors.faint),
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.all(14),
                ),
              ),
            ),
            const SizedBox(height: 9),
            const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(
                  Icons.info_outline_rounded,
                  size: 13,
                  color: AppColors.faint,
                ),
                SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '用 [主歌] / [副歌] 标记段落，编曲会按段落安排结构与情绪；'
                    '不带标记时会自动按四行一段划分。',
                    style: TextStyle(
                      fontSize: 10.5,
                      height: 1.55,
                      color: AppColors.faint,
                    ),
                  ),
                ),
              ],
            ),
            if (result != null) ...<Widget>[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  for (final section in result.sections)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: Text(
                        '${section.name} · ${section.lines.length} 行',
                        style: const TextStyle(
                          fontSize: 10,
                          color: AppColors.muted,
                        ),
                      ),
                    ),
                ],
              ),
              if (result.rhyme.isNotEmpty) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  '韵脚：${result.rhyme}',
                  style: const TextStyle(fontSize: 10.5, color: AppColors.mint),
                ),
              ],
              const SizedBox(height: 8),
              Text(
                '编曲配置：${studio.styleLabel} · ${studio.vocalEngineLabel}',
                style: const TextStyle(fontSize: 10.5, color: AppColors.faint),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildLatest(StudioController studio, Song song) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => widget.onOpenSong(song),
        borderRadius: BorderRadius.circular(20),
        child: Ink(
          padding: const EdgeInsets.all(14),
          decoration: glassDecoration(radius: 20),
          child: Row(
            children: <Widget>[
              SongCover(seed: song.title, style: song.style, size: 48),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Text(
                      '最近生成',
                      style: TextStyle(
                        fontSize: 9.5,
                        color: AppColors.cyan,
                        letterSpacing: 1.2,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      song.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${song.styleLabel} · ${song.key} · ${song.durationLabel}',
                      style: const TextStyle(
                        fontSize: 10.5,
                        color: AppColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: AppColors.muted),
            ],
          ),
        ),
      ),
    );
  }

  /// 创作页可折叠模块：标题行常驻，点一下展开/收起内容。
  ///
  /// 第一节（hero + 灵感）和最后一节（最新作品）保持常开，
  /// 中间的曲风、音乐参数、歌词收起后，首屏就不会被长表单淹没。
  Widget _fold({
    required String id,
    required String title,
    String? subtitle,
    required IconData icon,
    required Widget child,
    bool initiallyExpanded = false,
  }) {
    final bool expanded = _expanded[id] ?? initiallyExpanded;
    return Container(
      decoration: glassDecoration(radius: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(24),
              onTap: () => setState(() => _expanded[id] = !expanded),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 15, 14, 15),
                child: Row(
                  children: <Widget>[
                    Icon(icon, size: 17, color: AppColors.violet),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            title,
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.4,
                            ),
                          ),
                          if (subtitle != null &&
                              subtitle.isNotEmpty) ...<Widget>[
                            const SizedBox(height: 2),
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 10.5,
                                color: AppColors.faint,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    AnimatedRotation(
                      turns: expanded ? 0.5 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: const Icon(
                        Icons.expand_more_rounded,
                        size: 20,
                        color: AppColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          ClipRect(
            child: AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: expanded
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
                      child: child,
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ),
        ],
      ),
    );
  }

  Widget _glass({
    required Widget child,
    EdgeInsetsGeometry padding = const EdgeInsets.all(18),
    double radius = 24,
  }) {
    return Container(
      padding: padding,
      decoration: glassDecoration(radius: radius),
      child: child,
    );
  }

  Widget _label(String text, {IconData? icon}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (icon != null) ...<Widget>[
          Icon(icon, size: 16, color: AppColors.violet),
          const SizedBox(width: 7),
        ],
        Text(
          text,
          style: const TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.4,
          ),
        ),
      ],
    );
  }

  Widget _choice({
    required String label,
    required bool selected,
    required VoidCallback? onTap,
    bool compact = false,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 12 : 13,
          vertical: compact ? 7 : 9,
        ),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.violet.withValues(alpha: 0.26)
              : Colors.white.withValues(alpha: 0.045),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? AppColors.violet.withValues(alpha: 0.75)
                : AppColors.border,
          ),
          boxShadow: selected
              ? <BoxShadow>[
                  BoxShadow(
                    color: AppColors.violet.withValues(alpha: 0.22),
                    blurRadius: 14,
                    offset: const Offset(0, 4),
                  ),
                ]
              : null,
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: compact ? 11.5 : 12.5,
            color: selected ? AppColors.text : AppColors.muted,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  InputDecoration _inputDecoration({
    String? label,
    String? hint,
    Widget? prefixIcon,
    String? counterText,
    bool isDense = false,
    EdgeInsetsGeometry? contentPadding,
  }) {
    OutlineInputBorder border(Color color) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: color),
    );
    return InputDecoration(
      labelText: label,
      hintText: hint,
      prefixIcon: prefixIcon,
      counterText: counterText,
      filled: true,
      fillColor: const Color(0x0DFFFFFF),
      isDense: isDense,
      contentPadding:
          contentPadding ??
          const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: border(AppColors.border),
      enabledBorder: border(AppColors.border),
      focusedBorder: border(AppColors.violet.withValues(alpha: 0.7)),
      labelStyle: const TextStyle(fontSize: 12, color: AppColors.muted),
      hintStyle: const TextStyle(fontSize: 12.5, color: AppColors.faint),
    );
  }
}

class _GradientButton extends StatelessWidget {
  const _GradientButton({
    required this.onPressed,
    required this.busy,
    required this.label,
    required this.icon,
  });

  final VoidCallback? onPressed;
  final bool busy;
  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: onPressed == null ? 0.55 : 1,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: <Color>[AppColors.violet, Color(0xFF5FA8FF)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(16),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: AppColors.violet.withValues(alpha: 0.4),
              blurRadius: 20,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: FilledButton.icon(
          onPressed: onPressed,
          icon: busy
              ? const SizedBox(
                  width: 17,
                  height: 17,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Color(0xFF0A0C18),
                  ),
                )
              : Icon(icon, size: 20),
          label: Text(label),
          style: FilledButton.styleFrom(
            backgroundColor: Colors.transparent,
            disabledBackgroundColor: Colors.transparent,
            foregroundColor: const Color(0xFF0A0C18),
            disabledForegroundColor: const Color(0xFF0A0C18),
            shadowColor: Colors.transparent,
            elevation: 0,
            padding: const EdgeInsets.symmetric(vertical: 16),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            textStyle: const TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.6,
            ),
          ),
        ),
      ),
    );
  }
}
