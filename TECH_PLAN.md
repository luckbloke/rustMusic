# 声澜音乐 · 技术方案

> 一款「AI 写词 + AI 编曲 + 真实人声 + 导出 + 后台播放」的 Android 应用。
> 界面用 Flutter，核心用 Rust，音频在设备本地完成渲染与编码。
> 当前版本：**v1.7.0**

---

## 1. 目标与边界

| 能力 | 说明 |
| --- | --- |
| AI 写词 | 本地中文押韵词库 + 模板引擎；可选云端大模型（OpenAI Chat Completions 兼容，SSE 流式） |
| AI 作曲 / 编曲 | 规则 + 随机生成：调式、和声进行、曲式、旋律、鼓组、贝斯、Pad、Pluck、Lead |
| 曲风 / 情绪 | 8 维 embedding + 情绪偏移；双曲风连续插值后映射回编曲参数 |
| 真实人声 | 五条本地路径：轻量 Formant / 高保真 DSP / ONNX 歌声模型（含 MeloTTS 免配置包、分块推理、两段式声码器）/ **SoulX-Singer 九图扩散管线（INT8，Apache-2.0，可下载）** / 系统离线 TTS（`TextToSpeech`）；可选云端 TTS（`/audio/speech`），逐行合成后交 Rust 对齐混音 |
| 生成 MP3 | Rust DSP 混音 + 纯 Rust `rusty_mp3` 编码，44.1 kHz / 192 kbps 立体声，ID3v2.4 |
| 调音台 | 5 轨音量、混响/延迟发送、总线增益、立体声宽度；逐小节 + 拍内和弦覆盖 |
| 导出 | SMF Type 1 MIDI；5 组分轨 WAV；TTS 人声分轨；乐谱 MusicXML / PDF；工程 JSON v2 |
| 内置播放器 | `just_audio` + `audio_service`：前台/后台/锁屏/通知栏/耳机按键 |
| 乐谱 | 钢琴大谱表：旋律 + 和弦伴奏、调号/拍号、游标跟随、点谱定位、导出 MusicXML/PDF |
| 作品管理 | 本地曲库、工程列表、搜索、分享、删除、文件信息 |
| 隐私 | 伴奏、母带、工程文件不离开设备；只有云端写词/ TTS 才发送歌词提示词或歌词文本 |

非目标：内置第三方神经网络歌声权重（ONNX 运行时与推理链路已接入，但仓库不附带任何权重文件，
须由用户放入音色包）、在线曲库、账号体系、云同步。

---

## 2. 总体架构

```
┌──────────────────────────────────────────────────────────────┐
│                        Flutter UI (Dart)                     │
│  创作页 · 曲库/工程页 · 播放页 · 设置页 · 波形/钢琴卷帘/迷你播放器 │
│                                                              │
│  StudioController ──► NativeEngine ──► dart:ffi / Isolate    │
│         │                    │                               │
│         ├──► LlmService ─────┼──► HTTPS（可选，流式写词）      │
│         ├──► TtsService ─────┼──► HTTPS（可选，云端逐行 TTS）  │
│         ├──► SystemTtsService┼──► MethodChannel shenglan/tts │
│         │                    │     └─► Android TextToSpeech   │
│         ├──► LibraryService  │   SharedPreferences + JSON     │
│         ├──► ScoreExport ────┤   MusicXML / PDF（纯 Dart）     │
│         └──► PlayerService ──┘   just_audio + audio_service   │
└──────────────────────────────┼───────────────────────────────┘
                               │ C ABI（JSON in / JSON out）
┌──────────────────────────────▼───────────────────────────────┐
│                     Rust Core（libmelody_native.so）          │
│                                                              │
│  lyrics.rs   中文韵脚库、意象库、句式模板、hook 生成           │
│  theory.rs   调式、音阶、和弦、和声进行                        │
│  style.rs    曲风/情绪 embedding、连续插值、StyleProfile 映射   │
│  plan.rs     曲式、歌词解析、和弦编辑（含拍内覆盖）、编排         │
│  voice.rs    轻量 Formant / 高保真歌声 / ONNX 歌声 + 音色包     │
│  synth.rs    DSP：振荡器、包络、滤波、混响、乒乓延迟、限幅、分轨   │
│  midi.rs     SMF Type 1：5 轨 + 歌词元事件                        │
│  mix.rs      音频解码、OLA 时间伸缩、TTS 对齐混音、人声分轨拼轨    │
│  encode.rs   rusty_mp3 编码 + ID3v2.4 + WAV 读写（含泛格式嗅探）  │
│  onnx.rs     ONNX Runtime 动态绑定（会话/张量/推理）             │
│  phonemize.rs 拼音与 MeloTTS 两套文本前端 + 符号表               │
│  acoustic.rs Hann STFT / mel 滤波 / log-mel / YIN / 重采样       │
│  text.rs     歌词分段、音节切分、文件名清洗                    │
│  model.rs    Serde 请求/响应模型（snake_case JSON）            │
└──────────────────────────────────────────────────────────────┘
```

### 为什么是 Rust + Flutter + FFI

- **Flutter**：一套代码构建高质量 Android UI，动画、手势、播放器生态成熟。
- **Rust**：DSP、MP3 编解码、时间伸缩对性能与数值稳定性要求高；Rust 无 GC、易做零拷贝与 SIMD 优化，`rusty_mp3` 纯 Rust，无需 FFmpeg / LAME。
- **dart:ffi + JSON C ABI**：比 `flutter_rust_bridge` 依赖更少，ABI 只有一个字符串指针；JSON 让两端模型演进解耦。
- **Isolate.run**：编曲、导出、TTS 混音都是 CPU/IO 任务，放到独立 isolate，避免阻塞 UI。

---

## 3. 关键流程

### 3.1 写词（支持流式）

```
用户输入主题/情绪/曲风/关键词
        │
        ▼
SettingsService.cloudReady ?
        │是                                   │否
        ▼                                     ▼
LlmService.generateLyricsStream()       lyrics::generate()
（SSE /chat/completions, stream:true）   （本地词库 + 模板 + 随机种子）
        │ onPartial：增量 JSON → 可读预览
        │ 失败：普通云端请求 → 本地引擎
        └──────────────► LyricResult ◄────────┘
                              │
                              ▼
                   可编辑歌词 TextField
```

- 云端提示词要求模型只输出 JSON：`{title, rhyme, sections:[{name, kind, lines}]}`。
- 流式预览从增量 JSON 中提取 `"name"` 与 `"lines"` 字符串，实时显示段落与歌词行；用户可随时停止。
- 解析器先尝试 JSON，失败后退化为 `[主歌]` / `[副歌]` 方括号文本解析。
- 本地引擎按「主歌 → 预副歌 → 副歌 → 桥段 → 副歌」组织，随机种子保证可复现。

### 3.2 曲风 / 情绪插值

```
primary StyleProfile ──► embedding() ─┐
secondary StyleProfile ► embedding() ─┼─► lerp(mix) + mood_offset
                                      │
                                      ▼
                             blended_profile()
                                      │
                                      ▼
                        StyleProfile（鼓密度/七和弦/四拍/梦幻感…）
```

8 个维度：`energy / brightness / warmth / groove / space / grit / acoustic / density`。
情绪（温柔、思念、治愈、热血、孤独、浪漫）以偏移向量叠加，再 clamp 回有效范围。
主曲风名形如 `流行×电子 65/35`，同时写入 `ComposeResult.style` 与曲库。

### 3.3 编曲与渲染

```
ComposeRequest
  title / lyrics / style / secondary_style / style_mix / mood / key / bpm
  seed / output_dir / vocal / vocal_engine
  mix / chord_edits / voice_model / voice_models_dir
        │
        ▼
plan::build()
  ├─ 解析歌词段落（[主歌]/[副歌]…；无标记则四行一段）
  ├─ 补全前奏/尾声，计算每段小节数
  ├─ 选调式与和弦进行（大调/小调、混合曲风权重）
  ├─ 应用和弦覆盖（小节级落到 start_beat；拍内覆盖把原和弦切段后重排声部）
  ├─ 生成旋律：强拍落和弦音，弱拍级进/辅助音，按音节分配时值
  └─ 生成鼓、贝斯、Pad、Pluck、Arp、Lead 事件
        │
        ▼
synth::render(plan, 44100)
  ├─ 每轨振荡器 + ADSR + 滤波
  ├─ vocal_engine=synth → voice::add_vocal（轻量 Formant）
  ├─ vocal_engine=hifi  → voice::add_vocal_hifi（高保真 + 音色包）
  ├─ vocal_engine=tts   → 低音量引导人声（gain 0.16），留给云端 TTS 叠加
  ├─ 轨道推子（drums/bass/chords/lead/vocal）在写总线前生效
  ├─ 混响发送 × mix.reverb_send，乒乓延迟 × mix.delay_send
  └─ 总线软限幅 + 归一化 + master_gain + 立体声宽度
        │
        ▼
encode::encode_mp3(pcm, 44100, 192) + id3_tag(...)
        │
        ▼
{output_dir}/{歌名}_{时间戳}_{seed}.mp3
```

### 3.4 TTS 人声流水线（设备 / 云端）

```
ComposeRequest(vocal_engine=tts, tts_backend=system|cloud)
        │
        ▼
Rust 渲染伴奏 + 低音量引导人声 → guide.mp3 + timeline[]
        │
        ▼
Dart 逐行合成（后端二选一）
        ├─ system：SystemTtsService.synthesize(text, rate, pitch)
        │     MethodChannel shenglan/tts → TextToSpeech.synthesizeToFile
        │     单线程 worker 等待 UtteranceProgressListener.onDone，
        │     结果用 Handler.post 回主线程（否则主线程自等死锁），120 秒超时
        │     → line_000.wav …
        └─ cloud ：TtsService.synthesize(line.text)
              /audio/speech, response_format=mp3
              → line_000.mp3 …
        │  同时写 lines.json（文本、起止、增益、时长）
        ▼
<documents>/tts_lines/<标题>_<seed>/line_XXX.{wav|mp3}
        │
        ▼
NativeEngine.mixVocals(master_path, lines[{path,start,end}], gain)
        │ Rust:
        │  ├─ decode_audio(master) + decode_audio(line)   ← 按文件头嗅探 WAV/MP3
        │  ├─ OLA 时间伸缩到 [start,end]（ratio clamp 0.6–1.6，窗和归一）
        │  ├─ 电平归一（约 -18 dBFS）+ 淡入淡出 + tanh 软限幅
        │  ├─ 叠加到母带，总线软限幅 + 峰值归一
        │  └─ 重新编码 MP3 + ID3
        ▼
{title}_tts_{stamp}.mp3 → 替换 guide，写入曲库
```

- `decode_audio` 只看文件头：`RIFF/WAVE` 走 `decode_wav_bytes`（PCM 8/16/24/32 与 float32、
  奇数字节对齐、缺 `data` 块报错），其余按 MP3 解码。设备 TTS 的 WAV 与云端的 MP3 因此能共用一条混音路径。
- 任一行失败会跳过；全部失败或混音失败时保留本地引导人声，不会产生“几乎没人声”的半成品。
  `firstError` 会记录首个失败原因并显示在提示里。
- 逐行文件在混音后不再删除，而是随作品保留；播放页可调用 `mn_assemble_tts`
  把逐行音频按同一时间轴拼成 `*_tts_vocal.wav`，并复制逐行音频与 `timeline.json` 到导出目录。
- 重新渲染（调音台/和弦编辑）时，若存在逐行缓存，只重渲染伴奏并复用已有逐行人声，无需再次合成。

### 3.5 ONNX 歌声流水线

```
歌词行 + 音符（midi / 起止 / 音节）
        │
        ▼
phonemize（两套前端，按 spec.frontend 选）
  ├─ ""    ：汉字 → 拼音（pinyin_table）→ 声母/韵母 → 符号 id
  └─ "melo"：汉字 → 拼音 → MeloTTS 声母/韵母（zh ir / z i0 / x ve / y van…）
             声调单独进 tones 张量；零声母补占位音素
        │  add_blank ? 插入 blank_id : 原样
        ▼
自动 length_scale（0.045 秒/音素）→ 目标采样数
        │
        ▼
分块（chunk_tokens，默认 96，回溯到空白音素边界）
        │  逐块 run_chunk：x / x_lengths / tones / sid / noise_scale* / length_scale
        ▼
输出 [1,1,T] 波形 ──────────┐
输出 [1,n_mels,T]（mel 类）─┤ is_mel_output 判定
                            └─► run_vocoder（第二会话，layout nt/tn）→ 波形
        │
        ▼
concat_crossfade（块间线性交叉淡化）→ trim_silence（去首尾静音）
        │  pitch_follow ? pitch_shift 跟随旋律音高
        ▼
ola_mono（hop_in = hop_out × ratio，窗和归一，尾部 1:1 补齐）→ 重采样至 44.1 kHz
        │
        ▼
电平归一 → 与伴奏混音
```

- `Session::run` 先用 `get_dims_count`（`OrtApi` 第 61 号字段）查真实 rank 再读 dims。
  早期版本固定按 8 维读取，导致 3 维输出被误判、两段式声码器永不触发。
- 会话按权重路径缓存复用，线程数 `available_parallelism().clamp(2,4)`。
- `spec.frontend`、`add_blank`、`sample_rate`、`license` 可由 `model.json` 显式给出，
  也可从 ONNX 元数据自动识别（`model_metadata_contains` 只读文件头尾各 256 KB，不整文件加载）。

#### 3.5.1 SoulX-Singer 九图管线（v1.7.0）

```
音符（拍）→ 序列化：token / pitch / type / F0 id / mel2token
        │
        ├─ note_text_encoder  ─┐
        ├─ note_pitch_encoder ─┤ 四张静态 [1,2048] 编码器 → 取前 L 个 512 维
        ├─ note_type_encoder  ─┤
        └─ f0_encoder         ─┘ 帧级 F0（361 bin，20 cent/step）
        ▼
   三者相加 → preflow（静态 2048）→ 按 mel2token 展开到帧 → + f0
        ▼
   cond_emb（静态 2048 → 1024 维条件）
        ▼
   Euler flow-matching：diff_step_dml × steps × 2（条件 / 无条件 CFG=3.0）
        │  每步 rescale 0.7，t = (step+0.5)/steps
        ▼
   vocoder_dml（mel [1,T,128] → 24 kHz 波形，1024 帧分块 + 32 帧交叉淡化）
        ▼
   按段拼回时间轴 → 峰值归一 0.891 → 重采样到 44.1 kHz 混音
```

- 九张图来自 ModelScope `syxppp/SoulX-Singer-onnx-directml-int8`（tag `v4`，
  Apache-2.0），不随 APK 分发，由设置页下载到 `voice_models/soulx-singer-int8/`。
- INT8 编码器是**静态 2048**：`soulx.rs` 自动读输入形状，补齐后切片；动态形状仓库也兼容。
- `diff_step` 同时支持 legacy `xt_input/t/cond/xt_mask` 与 QDIT `x/diffusion_step/cond/x_mask`。
- 参考音色：目录内有 `reference.wav` / `reference.mp3` 时自动取 10 秒 mel；
  没有则用 32 帧零 mel，相当于模型内置平均音色。
- RTF 实测（桌面 CPU / ORT 1.32）：16 步约 120 秒渲染 4 秒音频（RTF≈30），
  因此移动端默认 10 步、区间 4–32；失败逐句回退高保真 DSP，`voice_status` 记录原因。

### 3.6 导出

```
Song.toComposeRequest()
        │
        ├─ kind=midi  → midi::build_midi()
        │     SMF Type 1, PPQ=480, 5 tracks:
        │     conductor / melody+lyric meta / chords / bass / drums
        │
        ├─ kind=stems → synth::RenderMask::only(group)
        │     drums / bass / chords / lead / vocal
        │     每组独立渲染 → 套用轨道推子与发送 → 峰值归一到 0.7（-3 dBFS）→ WAV
        │
        ├─ kind=tts_stem → mn_assemble_tts(lines, duration, gain)
        │     逐行解码 → OLA 对齐 → 叠加到空白时间轴 → 整轨 WAV
        │     + 逐行音频 + timeline.json
        │
        ├─ kind=score_xml → ScoreExportService.musicXml(song)
        │     MusicXML 3.1 partwise，divisions=8
        │     调号 fifths / 速度 / <harmony>+<offset> / 休止补齐 / 连音 / <lyric>
        │
        ├─ kind=score_pdf → ScoreExportService.imagePdf(rgba)
        │     RepaintBoundary.toImage(pixelRatio: 2.5) → RGB24
        │     ZLib 压缩 → PDF 1.4 图像对象 + 手写 xref → A4 居中
        │
        └─ project    → ProjectFile JSON v2
              {app, version, saved_at, title, song_id, request{mix, chord_edits, voice_model}}
```

分轨导出时若人声引擎是 `tts`，会改用 `hifi` 本地人声，保证 WAV 分轨本身完整可用；
TTS 人声请使用单独的「导出 TTS 人声分轨」。

### 3.7 播放与后台控制

```
LibraryService.songs ──► PlayerService.playSong(song, queue)
                              │
                              ├─ just_audio.setFilePath()
                              ├─ positionStream → 进度/歌词高亮/波形
                              ├─ playerStateStream → 播放态/缓冲态
                              ├─ completed → 单曲 / 列表 / 顺序
                              └─ publish MediaItem / queue / PlaybackState
                                        │
                                        ▼
                              audio_service（通知栏/锁屏/耳机按键）
```

- `ShenglanAudioHandler extends BaseAudioHandler with QueueHandler, SeekHandler` 包装 `PlayerService`。
- 播放状态推送做 400–450 ms 节流，避免高频 position 更新压垮 MethodChannel。
- `MainActivity` 继承 `AudioServiceActivity`，与 audio_service 共享 FlutterEngine。
- `AudioSessionConfiguration.music()` 处理音频焦点与耳机拔出。

### 3.8 多声部与朗读韵律（v1.5.0）

```
plan.rs notes ──► harmony::build(notes, chords, sections, key, settings)
                    │  ① 调内音阶走 N 个音级（三度=2 / 六度=5 / 八度=7）
                    │  ② 吸附到当前和弦音（顺方向优先，其次反向）
                    │  ③ voice_lead：±2 半音内挑最贴近上一颗和声音的和弦音
                    │  ④ 音域 F2–C6、跨度 ≤14 半音、不许撞同度
                    ▼
              SongPlan.harmony ──► synth::add_harmony
                    ├─ engine=voice + hifi/synth → 同引擎同音节演唱（pan 反向）
                    ├─ engine=voice + onnx      → render_onnx_voice(harmony, gain×0.9)
                    ├─ vocal_engine=tts/off     → 自动退成器乐声部
                    └─ engine=instrument        → add_lead
```

- 副歌里原先硬编码的 `midi - 3/4` 老和声只在「和声关闭」时保留，避免与新分配撞音。
- 和声同时进入三处输出：`ComposeResult.harmony`（五线谱小符头）、MusicXML `<part id="P2">`、
  MIDI 独立轨（channel 4 / GM 54）。

```
timeline(LineTiming) ──► mn_tts_plan ──► prosody::plan
   text/start/end/kind      │  ① 标点分句（，、；： / 。！？…），标点跟在前短语
                            │  ② 停顿取默认值再从行长里扣：内部停顿 ≤ 35% 行长
                            │  ③ 语音预算按字数权重分配 → 每段自己的窗口
                            │  ④ 语速/音高按段落能量（副歌 +16% 速、+3% 高）
                            ▼
              phrases[{text,start,end,speed,pitch,pause_after_ms,instruction}]
                            │
        ┌───────────────────┴────────────────────┐
        ▼                                        ▼
  设备 TTS：逐段 setSpeechRate/setPitch     云端 TTS：/audio/speech 带 speed（可选 instructions）
        └───────────────► mn_mix_vocals（每段按 OLA 拟合进自己的窗口）◄───────────────┘
                                     │
                          段间空白 = 真正的换气停顿
```

- 停顿不写进音频，而是靠「每段只占说话时间」自然产生；`lines.json` v2 记录每段的文本/窗口/语速/停顿，
  重渲染与「导出人声分轨」复用同一份分句结果。
- `ola_fit` 的伸缩比夹在 0.6–1.6：TTS 音频明显短于窗口时尾部留白（即停顿），明显长于窗口时压缩，
  不会为了填满而把语音拉成机械音。

---

## 4. Rust 核心模块

| 文件 | 职责 | 关键点 |
| --- | --- | --- |
| `model.rs` | 请求/响应结构 | `serde` + `snake_case`，与 Dart 模型一一对应 |
| `rng.rs` | 可复现随机数 | xorshift/SplitMix 风格，seed 决定整首歌 |
| `text.rs` | 歌词解析/音节/文件名 | 中文按字切分，英文按词；`sanitize_filename` 过滤非法字符 |
| `lyrics.rs` | 本地写词 | 多套韵脚库、意象库、句式模板、hook 复现、标题生成 |
| `theory.rs` | 乐理 | 12 调、大小调音阶、三/七/九和弦、常用进行、和弦符号解析、级数标记 |
| `style.rs` | 风格插值 | 8 维 embedding、情绪偏移、`blended_profile()`、单测 |
| `plan.rs` | 编曲 | 曲式、段落能量、旋律节奏型、和弦音约束、和弦覆盖（小节/拍内切段）、鼓组 pattern |
| `voice.rs` | 人声 | 轻量 Formant + 高保真歌声 + ONNX 歌声；音色包读取、授权与 SHA256 校验、元音过渡、颤音/气声/双声部、分块推理、交叉淡化、去静音、mel 声码器链 |
| `synth.rs` | 合成/分轨 | 多种音色、ADSR、滤波、混响/乒乓延迟、推子、`RenderMask` |
| `midi.rs` | MIDI 导出 | VLQ、tempo/拍号/调号、歌词元事件、GM 鼓轨 |
| `mix.rs` | TTS 混音 | 音频解码、OLA 时间伸缩、电平归一、软限幅、重新编码、人声分轨拼轨 |
| `onnx.rs` | ONNX Runtime 绑定 | `dlopen`/`LoadLibraryA` 动态加载，按 `OrtApi` 字段序号取函数；会话、张量（f32/f16/i64/bool）、多输出、`get_dims_count` 动态 rank、输入 dtype/形状探测 |
| `phonemize.rs` | 文本前端 | 汉字 → 拼音（含声调）→ 声母/韵母音素 → 符号 id；通用拼音与 MeloTTS 两套前端、多音字覆盖、自定义符号表 |
| `pinyin_table.rs` | 拼音表 | 由 `pypinyin` 生成的 20k+ 汉字读音分组（脚本生成，勿手改） |
| `acoustic.rs` | 声学前端 | Hann STFT、mel 滤波器组、log-mel 归一化、YIN 基频、线性重采样 |
| `soulx.rs` | SoulX-Singer 九图管线 | 3033 音素表 + 带调拼音前端、序列/F0/mel2token、静态 2048 补齐与切片、legacy/QDIT diff 签名、Euler+CFG、分段、进程级 Runner 缓存、参考音色 mel |
| `hash.rs` | 摘要 | 增量式纯 Rust SHA-256（`Sha256` + `update`/`finalize`），用于权重下载后流式校验 |
| `harmony.rs` | 多声部 | 调内音级 → 和弦音吸附 → 级进声部进行 → 音域/跨度约束；三度/六度/八度、上下方、1–2 声部 |
| `prosody.rs` | 朗读韵律 | 标点分句、停顿预算（不超过行长 35%）、段落能量调语速/音高、情感指令生成 |
| `license_list.rs` | 授权清单 | 内置 13 条 + 外部 `license_list.json`；精确匹配 → 最长别名；损坏自动回退内置表 |
| `encode.rs` | MP3/WAV | `rusty_mp3::Encoder/Decoder`、ID3v2.4、WAV 读写、`decode_audio` 按文件头嗅探格式 |
| `lib.rs` | C ABI | `mn_version` / `mn_generate_lyrics` / `mn_compose` / `mn_export` / `mn_mix_vocals` / `mn_voice_models` / `mn_soulx_status` / `mn_assemble_tts` / `mn_tts_plan` / `mn_onnx_probe` / `mn_analyze` / `mn_sha256` / `mn_free_string` |

### C ABI

```c
char* mn_version(void);
char* mn_generate_lyrics(const char* request_json);
char* mn_compose(const char* request_json);
char* mn_export(const char* request_json);       // {request, kind, output_dir}
char* mn_mix_vocals(const char* request_json);   // {master_path, output_dir, title, gain, lines[]}
char* mn_assemble_tts(const char* request_json); // {output_dir, title, duration_secs, gain, lines[]}
char* mn_voice_models(const char* request_json); // {dir} → 音色包列表 + ORT 状态
char* mn_soulx_status(const char* request_json);  // {dir} → SoulX 九图文件齐全/步数/说明
char* mn_onnx_probe(const char* request_json);   // {dir} → 真建一次 ORT 会话并报告输入/输出
char* mn_tts_plan(const char* request_json);     // {lines[], settings} → 短语窗口 + 语速/音高 + 停顿
char* mn_analyze(const char* request_json);      // {path} → f0/mel 统计（声学前端自检）
char* mn_sha256(const char* request_json);       // {path} → 流式 SHA256（170 MB 权重不进内存）
void  mn_free_string(char* ptr);
```

返回统一信封：

```json
{ "ok": true,  "data": { ... } }
{ "ok": false, "error": "..." }
```

Dart 侧用 `DynamicLibrary.open('libmelody_native.so')` 加载，`lookupFunction` 绑定，`toNativeUtf8()` 传参，`mn_free_string` 释放。

> 所有入口都包了 `catch_unwind`，Rust panic 不会跨 FFI 边界导致进程崩溃。

---

## 5. 数据结构

### ComposeResult（节选）

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `path` / `file_name` | string | 绝对路径 / 文件名 |
| `duration_secs` | f64 | 时长 |
| `sample_rate` / `bitrate_kbps` | int | 44100 / 192 |
| `size_bytes` | u64 | 文件大小 |
| `style` | string | 主名或 `A×B 65/35` |
| `secondary_style` / `style_mix` | string / f64 | 第二曲风与比例 |
| `vocal_engine` | string | `synth` / `hifi` / `onnx` / `soulx` / `tts` |
| `voice_status` | string | 人声实际走的路径与回退原因（如「onnx→hifi: 权重校验失败」） |
| `mix` | MixSettings | 5 轨推子、混响/延迟发送、总线增益、宽度 |
| `chord_edits[]` | ChordEdit | 实际生效的和弦覆盖（`{bar, beat, name}`，`beat` 0–3 为拍内位置） |
| `voice_model` | string | 命中的音色包名称，空表示内置 |
| `chords[]` | ChordEvent | 和弦名、级数、起止、小节、段落 |
| `sections[]` | SectionInfo | 段落名、类型、起止、小节数 |
| `melody[]` | NoteEvent | MIDI 音高、起止、音节、段落、力度 |
| `harmony[]` | NoteEvent | 自动分配的和声声部（与 `melody` 同结构，音节相同） |
| `harmony_settings` | HarmonySettings | `mode` / `direction` / `chorus_only` / `gain` / `engine` / `voices` |
| `harmony_status` | string | 和声音数与音程方向（如「和声 25 音 · 三度下方」） |
| `timeline[]` | LineTiming | 歌词行、起止、段落（TTS 对齐依据） |
| `waveform[]` | f32[] | 归一化波形包络（约 600 点） |
| `lyrics` | string | 实际使用的歌词全文 |
| `engine` | string | `shenglan-rust-dsp-v4`（+ `+tts` 表示叠加过云端人声） |

### 工程文件

```json
{
  "app": "声澜音乐",
  "version": 2,
  "saved_at": "2026-11-30T12:00:00.000",
  "title": "夏夜入梦",
  "song_id": "<songs>/夏夜入梦_....mp3",
  "request": {
    "title": "夏夜入梦",
    "lyrics": "[主歌]\n晚风吹过天台",
    "style": "流行",
    "secondary_style": "电子",
    "style_mix": 0.35,
    "mood": "温柔",
    "key": "C",
    "bpm": 96,
    "seed": 42,
    "output_dir": "",
    "vocal": true,
    "vocal_engine": "onnx",
    "voice_model": "<app documents>/voice_models/warm-female",
    "harmony": {
      "mode": "third", "direction": "below", "chorus_only": true,
      "gain": 0.55, "engine": "voice", "voices": 1
    },
    "mix": {
      "drums": 0.92, "bass": 1.0, "chords": 1.08,
      "lead": 0.95, "vocal": 1.15,
      "reverb_send": 1.2, "delay_send": 0.9,
      "master_gain": 0.98, "width": 1.15
    },
    "chord_edits": [
      {"bar": 4, "beat": 0, "name": "Am7"},
      {"bar": 8, "beat": 2, "name": "G"}
    ]
  }
}
```

`chord_edits` 的 `beat` 缺省为 0（小节头）。`beat > 0` 时，`plan::apply_chord_edits` 会把该小节
原和弦按 `start_beat + beat` 切成两段，逐段重算 `voicing / name / degree / root_pc / bass_midi`
（`bass_midi` clamp 28–55），段长小于 0.08 拍则丢弃。

### 本地存储

```
<app documents>/
  ├─ songs/
  │   ├─ library.json                 // 曲库索引（Song.toJson 数组）
  │   └─ 夏夜入梦_1796015176_61130.mp3
  ├─ projects/                        // 工程 JSON v2，创作参数 + 调音台 + 和弦编辑可还原
  │   └─ 夏夜入梦_1796015176000.json
  ├─ exports/
  │   ├─ 夏夜入梦_midi/夏夜入梦.mid
  │   ├─ 夏夜入梦_stems/夏夜入梦_{drums,bass,chords,lead,vocal}.wav
  │   ├─ 夏夜入梦_tts_stem/
  │   │   ├─ 夏夜入梦_tts_vocal.wav
  │   │   ├─ line_000.mp3 …（云端）/ line_000.wav …（设备）
  │   │   └─ timeline.json
  │   ├─ 夏夜入梦_score/夏夜入梦.musicxml
  │   └─ 夏夜入梦_score/夏夜入梦.pdf
  ├─ tts_lines/                       // 作品级逐行 TTS 音频（长期保留）
  │   └─ 夏夜入梦_42/
  │       ├─ line_000.wav …           // tts_backend=system
  │       └─ lines.json
  ├─ voice_models/                    // 本地音色包（参数包 / ONNX 包 / MeloTTS 免配置包）
  │   ├─ warm-female/
  │   │   ├─ model.json               // 音色参数 + onnx 段
  │   │   └─ model.onnx               // 量化 VITS/So-VITS 权重（需自行提供）
  │   └─ melotts-zh/                  // 只需两个文件，无需 model.json
  │       ├─ model.onnx
  │       └─ tokens.txt
  └─ tts_cache/                       // 旧版临时缓存，仅保留清理逻辑
```

`library.json` 采用「写临时文件 → 删除旧文件 → 重命名」的原子替换，损坏时静默忽略，不影响应用启动。
工程文件各自独立，目录列表即索引；损坏的单个工程会被跳过。

---

## 6. Flutter 模块

| 文件 | 职责 |
| --- | --- |
| `main.dart` | 初始化服务、`AudioService.init`、AudioSession、主题、HomeShell |
| `theme/app_theme.dart` | 深空紫青配色、玻璃卡片、封面渐变、时间格式化 |
| `models/song.dart` | `Song`、`ChordEvent`、`NoteEvent`、`SectionInfo`、`LineTiming`、`LyricResult` |
| `models/mix_settings.dart` | `MixSettings`（5 轨推子/发送/总线）、`ChordEdit`（`bar/beat/name`） |
| `models/project.dart` | `ProjectFile` 工程模型（v2）与 JSON 编解码 |
| `services/native_engine.dart` | FFI 绑定；`Isolate.run` 调用写词/编曲/导出/TTS 混音/人声拼轨/音色包扫描/ONNX 试加载/声学分析 |
| `services/llm_service.dart` | OpenAI 兼容接口、SSE 流式歌词、JSON 歌词解析 |
| `services/tts_service.dart` | OpenAI `/audio/speech` 兼容客户端 |
| `services/system_tts_service.dart` | 设备离线 TTS：`MethodChannel shenglan/tts` 的 `status/voices/synthesize/stop`，`MissingPluginException` 时降级为 `unavailable` |
| `services/score_export_service.dart` | 乐谱导出：MusicXML 3.1 partwise（主旋律 + 和声声部）与矢量 PDF（`ScorePrintLayout` + `VectorCanvas`） |
| `services/pdf/ttf_font.dart` | 最小 TrueType 解析：cmap 4/12/6、hmtx 宽度、head/hhea/OS2/post/name、`measureEm` |
| `services/pdf/pdf_doc.dart` | PDF 1.4 写入器：对象表、FlateDecode 流、xref、Info（中文走 UTF-16BE 十六进制）、`PdfEmbeddedFont`（CIDFontType2 + Identity-H + ToUnicode） |
| `services/pdf/vector_canvas.dart` | 实现 `ui.Canvas` 的录制式画布：坐标翻转、`q/Q` 配对、alpha → ExtGState、文本按基线定位；`drawPath` 故意抛错以强制走 `VPath` |
| `services/pdf/vpath.dart` | 与 `ui.Path` 解耦的路径指令集（M/L/C/Q/Z），可同时转 `ui.Path` 与 PDF 算子 |
| `services/voice_model_downloader.dart` | 离线歌声包：镜像回退、断点续传、停滞看门狗、Rust 流式 SHA256 校验、从 assets 释放 |
| `services/player_service.dart` | just_audio 封装、队列、循环/随机、进度、audio_service 同步 |
| `services/audio_handler.dart` | `ShenglanAudioHandler`：通知栏/锁屏/耳机按键 |
| `services/library_service.dart` | 曲库索引、工程列表、导出/TTS 分轨目录、音色包目录、持久化 |
| `services/settings_service.dart` | SharedPreferences：云端写词、TTS（后端/语速/音高/系统语音/朗读韵律）、默认引擎/调性/BPM、音色包 |
| `services/share_service.dart` | share_plus 分享单曲/多文件/整套导出 |
| `state/studio_controller.dart` | 创作状态机：流式写词、风格插值、编曲、TTS（设备/云端）、混音重渲染、导出、工程、自动播放 |
| `screens/create_screen.dart` | 灵感/关键词、主/副曲风、插值滑杆、人声引擎、流式预览、歌词编辑、生成 |
| `screens/library_screen.dart` | 作品/工程双视图、搜索、播放、分享、删除、载入工程 |
| `screens/player_screen.dart` | 波形、播放控制、歌词/和弦/旋律/乐谱四视图、调音台入口、导出菜单（含乐谱 MusicXML/PDF）与进度浮层 |
| `screens/settings_screen.dart` | 云端写词、真人语音 TTS（设备/云端切换、语音选择、语速/音高、试听）、音色包管理（ONNX 就绪状态/试加载/授权/前端）、默认参数、引擎信息、关于 |
| `widgets/mix_editor_sheet.dart` | 轨道推子、混响/延迟发送、副旋律/和声（模式/方向/声部/引擎/仅副歌/音量）、和弦编辑（小节 + 拍位）、应用并重新渲染 |
| `widgets/score_view.dart` | 钢琴大谱表：谱号/调号/拍号/加线/符干符尾/临时记号/歌词/游标，点谱定位；和声声部小一号符头；`ScorePrintLayout` 供矢量 PDF 复用 |
| `widgets/*` | 背景光晕、封面、波形、钢琴卷帘、律动条、迷你播放器 |

---

## 7. Android 打包

| 项 | 值 |
| --- | --- |
| applicationId / namespace | `com.shenglan.shenglan_music` |
| versionName / versionCode | 1.5.0 / 6 |
| minSdk / targetSdk / compileSdk | 24 / 36 / 36 |
| NDK | 28.2.13676358 |
| ABI | `arm64-v8a`（v1.7.0 起只保留 arm64；ORT 1.22.0 也只随 arm64 分发） |
| Rust targets | `aarch64-linux-android`、`armv7-linux-androideabi`、`x86_64-linux-android` |
| 16 KB 页对齐 | 链接参数 `-Wl,-z,max-page-size=16384`（Android 15+ 要求） |
| 签名 | Release 暂用 debug 签名，正式发布需替换 keystore |
| 权限 | `INTERNET`、`WAKE_LOCK`、`FOREGROUND_SERVICE`、`FOREGROUND_SERVICE_MEDIA_PLAYBACK`、`POST_NOTIFICATIONS` |
| 组件 | `MainActivity : AudioServiceActivity`（含 `MethodChannel shenglan/tts`）、`com.ryanheise.audioservice.AudioService`、`MediaButtonReceiver` |
| 清单 queries | `<intent><action android:name="android.intent.action.TTS_SERVICE"/></intent>`（Android 11+ 包可见性，否则绑不到系统 TTS） |
| 其他 | `android:largeHeap="true"`（长音频 PCM 缓冲）、`usesCleartextTraffic="true"`（允许自建 HTTP 网关） |

`.so` 放入 `app/android/app/src/main/jniLibs/<abi>/libmelody_native.so`，Gradle 自动打包。

---

## 8. 性能与内存

- 44.1 kHz 立体声 f32 PCM，3 分钟歌曲约 63 MB；Rust 侧按轨渲染后混入总线，避免保留大量轨道缓冲。
- 编码结果直接写文件，Dart 只接收元数据与波形，不传 PCM，避免跨 isolate 复制。
- 编曲/导出/TTS 混音在 `Isolate.run` 中执行，UI 不卡顿；生成期间显示分阶段状态文案。
- 分轨导出会顺序渲染 5 次，耗时约为整曲渲染的 5 倍；每次只保留一组 PCM。
- TTS 逐行请求顺序执行，避免触发服务商并发限流；失败行跳过，最后统一混音。
- 播放状态推送做 400–450 ms 节流，降低通知栏同步开销。
- `largeHeap` + 3G Gradle 堆，兼顾低端机运行与构建（8 GB 物理内存机器上堆过大会在 R8 阶段换页假死）。
- ONNX 会话按权重路径缓存复用，线程数 `available_parallelism().clamp(2,4)`；ORT 首次 `dlopen` 约有 100–200 ms 开销，
  MeloTTS 首次建会话约 9 秒（安卓上主要是权重页入 + 图优化），之后单句 1.4–1.8× 实时。
- 长句按音素分块推理（默认 96 音素/块），峰值内存只与单块长度相关，不随句子长度线性增长。
- 设备 TTS 每行一次 `synthesizeToFile`，每行内部有 120 秒超时；等待在单线程池 + `Handler.post`，
  不占用主线程，也不阻塞其他行的顺序合成。
- 开启朗读韵律后请求数按短语增加（示例 6 行 → 12 段），但每段更短、失败影响面更小，
  且仍是顺序执行；`lines.json` 记下分句结果，重渲染不重新分句。
- 和声复用主旋律的 ONNX 会话与音素张量构造，只多一轮「同词不同音高」的推理；
  器乐模式下和声走 `add_lead` 合成器，几乎不增加耗时。
- 矢量 PDF 用同一个 `ScorePrintLayout` 驱动屏幕与输出，不截图、不做位图编码；
  96 音符谱面导出 3 页约 1.15 MB，内存峰值只与单页指令数相关。

---

## 9. 测试与验证

- `cargo check` / `cargo test`：Rust 编译通过；**47 个单测**通过（风格 2、和弦解析/级数 2、编曲和弦覆盖与推子清洗 2、
  拍内和弦切段 1、声学前端 5、拼音音素化 5、MeloTTS 前端 5、ONNX 加载容错 1、SHA-256 2（一次性 + 增量分块）、
  WAV 编解码 3、OLA/交叉淡化/去静音/mel 判定 4、**和声分配 5**、**朗读韵律 4**、**授权清单 3**、
  **OLA 定长补齐 2**）。
  - `harmony`：三度/六度/八度、上方/下方、双声部、音域约束、和声跟随和弦变化（同一旋律音在 C 与 Am 下得到不同和声音）。
  - `prosody`：标点分句、停顿预算不超过行长 35%、疑问句/陈述句的语调差、短语窗口不重叠不留空洞。
  - `license_list`：13 条常见授权、`lgpl-3.0` 与 `gpl-3.0` 的最长别名匹配、文件覆盖内置表与损坏回退。
  - `mix::ola_fit`：定长补齐后尾部电平不塌（曾经漏补尾部，表现为「TTS 不短、成品末尾却多一截空白」）。
- `examples/generate_demo.rs`：生成示例 MP3。
- `examples/engine_check.rs`：端到端验证风格插值 → 和弦覆盖 → 调音台 → 编曲 → MIDI → 5 分轨 → TTS 混音 → 人声分轨拼轨 → 解码回读。
  - 输出 `style=流行×电子 65/35 bpm=96 beats=56 notes=25 chords=14`，`voice=hifi`，第 4 小节 `Am7`
  - 渲染 36.60 s，peak 0.863
  - MIDI 2104 字节，5 个 `MTrk`
  - 5 个 stem WAV：drums 0.876 / bass 0.415 / chords 0.104 / lead 0.119 / vocal 0.434
  - TTS 混音 36.68 s、880328 字节；人声分轨 36.60 s、6456284 字节
- `examples/onnx_check.rs`：主机上用最小 ONNX 模型跑通「拼音音素化 → 组张量 → ORT 会话 → 推理 → OLA 对齐 → 混音写盘」，
  输出 2 行共 6.4 MB 波形，验证 `mn_onnx_probe` 与 `render_onnx_phrase` 的完整链路。
- `examples/chain_check.rs`：用 `native/testdata/chain/` 的两段式最小模型验证
  `vocoder_file / vocoder_input / vocoder_layout` 链路，输出 8000 样本、有效 7990。
- `examples/melo_check.rs`：加载真实 MeloTTS 权重（按绝对路径），打印 frontend / sample_rate / add_blank /
  license / symbols，跑两轮推理对比首次与稳态速度：`ready = true`；第 1 轮 10.7 s（含建会话），
  第 2 轮 **1.66 s / 2.4 s 音频**；F0 轮廓验证声调正确（3 声下探、4 声下行、1 声高平）。
- `examples/harmony_check.rs`：同一份编曲各渲染一次（和声开 / 关），对比 vocal 分轨能量与
  `harmony[]` 音数；打开和声后 vocal RMS 比值明显大于 1，和声音全部落在和弦音上。
- `examples/prosody_check.rs`：把 `ProsodyPlan` 的短语窗口当作合成夹具（每段填正弦、按窗口写 WAV），
  经 `mn_assemble_tts` 拼轨后回读成品，逐段核对「短语结束点之后确实跟着静音」；
  同时验证 `ola_fit` 不会把段尾吃掉。
- Flutter：`flutter analyze` 无问题；`flutter test` **7 项**通过（含调音台/和弦工程往返、乐谱调号解析、
  MusicXML `fifths`/`alter`/`<lyric>`/`offset` 与双声部、PDF 头尾结构 + `Type0`/`CIDFontType2`/`FontFile2`/
  `Identity-H` 嵌入校验、和声与韵律 ABI 字段往返）。
- 矢量 PDF：96 音符 / 48 秒谱面导出 **3 页 1,154,973 字节**，`missingGlyphs = 0`；用 PyMuPDF 渲染三段
  PNG 与文本抽取，中文可选中（`夏夜入梦 · 天台上的晚风 | D 大调 · 96 BPM · 0:48`），
  同内容位图 PDF 约 5–8 MB。同一 `ScorePrintLayout` 用原生 `Canvas` 与 `VectorCanvas` 各画一遍，
  几何完全一致。
- Android：3 个 ABI 交叉编译成功（arm64 1,540,680 / v7a 1,071,960 / x86_64 1,775,448 字节），
  三个 ABI 的 `libmelody_native.so` 均导出 **12 个** `mn_*` 符号（新增 `mn_tts_plan`、`mn_sha256`）。
- `flutter build apk --release` 成功（705.5 s）：`app-release.apk` 90,157,906 字节（85.98 MB），
  `versionCode=6` / `versionName=1.5.0`。APK 内 `lib/arm64-v8a` 与 `lib/armeabi-v7a` 各含
  `libmelody_native.so`（12 个 `mn_*` 符号）与 `libonnxruntime.so`，`lib/x86_64` 只有前者；
  `assets/flutter_assets/assets/fonts/ShenglanScore.ttf` 1,805,228 字节随包（矢量 PDF 用），
  lite 包不含 `assets/tts_model/`。
  交付件 `dist/声澜音乐-v1.5.0.apk`，SHA256 `E0901975338A3A94885F7509D151039D6EBDAD23CDBBB44C89FC4D05C13511A7`。
  体积较 v1.4.0（88,014,386 字节）增加 2,143,520 字节，主要是子集字体 1.72 MB。
- 构建环境提示：本机 8 GB 内存下 Gradle 堆必须压到 `-Xmx3G`（`app/android/gradle.properties`），
  否则 R8/dex 阶段会因换页长时间无输出；release 全量构建约 18 分钟，增量（仅改 Dart/Kotlin）约 15 分钟。
- 当前环境无 Android 真机/模拟器，通知栏、锁屏控制、设备 TTS 音色与 ONNX 真机速度尚需真机验收。

---

## 10. 后续演进

v1.3.0 已完成：

- ~~接入量化 VITS/So-VITS 的 ONNX 推理：ONNX Runtime 动态加载、拼音音素化、F0/mel 前端、权重授权校验~~
- ~~播放页新增乐谱视图（钢琴大谱表，可点击定位）~~

v1.4.0 已完成：

- ~~半小节/拍内和弦覆盖：`ChordEdit.beat` + `plan.rs` 按覆盖点切段重算声部~~
- ~~ONNX 长句流式推理：按音素分块 + 交叉淡化拼接 + 去首尾静音~~
- ~~声码器链（mel 类模型）：第二 ONNX 会话 + mel 布局转换（`nt`/`tn`）~~
- ~~乐谱导出 PDF / MusicXML：`ScoreExportService` 输出 MusicXML 3.1 与位图 PDF~~
- ~~系统离线 TTS 与 MeloTTS 免配置包（真实人声）~~
- ~~修复设置页 ONNX 模型 chip 点击无反馈~~

v1.5.0 已完成：

- ~~乐谱矢量 PDF：`score_view.dart` 抽出 `ScorePrintLayout` 版面模型，新增 `pdf/` 子模块
  （TTF 解析 + 手写 PDF 1.4 写入器 + 录制式 `VectorCanvas`），把绘制指令直接写成 PDF 内容流，
  嵌入 `ShenglanScore` 子集字体（CIDFontType2 + Identity-H + ToUnicode），同一份谱面从 5–8 MB 位图降到 1.16 MB 矢量~~
- ~~音色包在线校验：授权白名单外置为 `license_list.json`（内置 13 条 + 文件覆盖 + 最长别名匹配），
  文件损坏自动回退内置表，设置页显示清单版本与来源~~
- ~~多声部 / 和声：新增 `harmony.rs`，按当前和弦给旋律配三度/六度/八度，吸附和弦音 + 级进声部进行 + 可唱音域约束；
  支持 1–2 个声部、上下方、仅副歌、人声/器乐两种渲染，和声写进乐谱、MusicXML 第二声部与 MIDI 独立轨~~
- ~~TTS 情感与停顿控制：新增 `prosody.rs`（标点分句 + 停顿预算 + 段落能量语速/音高 + 情感指令），
  云端 TTS 支持 `speed`/`instructions`，设备 TTS 逐段调速调音~~
- ~~离线歌声包双轨：构建变体 `lite`（默认，首次使用时下载，带 SHA256 校验/镜像回退/断点续传）
  / `bundled`（打进 APK），`build_android.sh|ps1 -TtsModel` 切换~~

v1.6.4 已完成：

- ~~创作页中间模块可折叠：曲风与情绪 / 音乐参数 / 歌词草稿默认收起，标题行显示
  当前选择，点标题展开；hero、灵感输入、生成按钮和最新作品保持常开，
  折叠状态各自独立；写词完成后自动展开歌词并滚动到该模块~~
- ~~交付件 `dist/声澜音乐-v1.6.4.apk`（90,416,578 字节，versionCode 11 / 1.6.4，
  SHA256 `874EA5BD8614E4A43185010F65E689F609630CE2E874F8DAE854358AFB1BBF3D`）~~

v1.6.3 已完成：

- ~~设置页把「真人语音 TTS」与「本地歌声模型」合并为「人声引擎」：一个选择器管
  轻量共振峰 / 高保真本地 / ONNX 歌声 / 设备语音 / 云端语音，选中后只显示该引擎
  需要的设置；`useTts` 跟随引擎自动同步，消除两个模块同时改 `vocalEngine` 的错位~~
- ~~模块标题直接显示当前路径与可用状态（如「ONNX 歌声 · 音色名」「设备语音不可用」）~~

v1.6.0 / v1.6.1 已完成：

- ~~谱面编辑：播放页长按旋律音符上下拖动改音高（每半谱线一个半音），松手写入
  `MelodyEdit {startSecs, midi}`；重新渲染按新音高重唱，仅最新作品可编辑，历史歌曲只读~~
- ~~设备语音真出声校验：8 s 初始化超时、静音检测、多中文 locale、逐引擎诊断与自动回退~~
- ~~ONNX XNNPACK / NNAPI EP 与音色包 `accel` 策略~~
- ~~和声进阶：1–4 声部、经过音 / 延留音 / 跟和弦切分~~

v1.6.2 已完成：

- ~~设置页按模块折叠：云端写词 / 设备语音 / 本地歌声模型 / 默认音乐参数 / 本地引擎 / 关于，
  标题常驻、点击展开；设备语音异常时自动展开并显示逐引擎诊断~~
- ~~设备语音自动回退：编曲前探测系统 TTS，引擎不可用或缺中文语音包时直接用 `hifi`
  完成整首歌，设置页提供「改用本地高保真人声」一键回退；状态徽标与进度文案同步区分~~
- ~~Chiaki 声库评估：`acoustic.onnx` 的 log-mel 谐波得分 ≈ 0.03（真实人声 0.068–0.14），
  f0 单位/SP 前后缀/depth/steps/电平/per-bin 校准均无法恢复基频，判定为声库导出缺陷，
  不交付；`onnx` 音色包槽位保留给可用的歌声权重~~

下一步候选：

- **SoulX-Singer / SXSEditor 集成评估**：MIT 应用 + Apache-2.0 权重，但它是
  9 个 ONNX 的完整管线（FP16 ≈ 1.5 GB / INT8 ≈ 1 GB），需要零样本 30 秒参考音色、
  带调拼音 + CMUdict 文本前端、32 步扩散 × CFG 双分支。当前 ORT 1.17.1 不支持
  opset 20，需先升到 ≥ 1.18 并只保留 arm64。建议先做 INT8 真机 RTF 基准，
  达标后再复用 `onnx` 音色包/下载链路；否则先用桌面 SXSEditor 预渲染人声分轨。
  细节见 `docs/voice-model-pack.md`。
- **可用歌声权重**：Chiaki / LogiAI10 / OpenCpop 均已排除或受限，继续寻找授权清晰、
  移动端可实时、导出无缺陷的 DiffSinger / VITS 歌声 ONNX，并复用现有 `onnx` 音色包链路。
- **真机验收**：当前工作区没有 Android 真机/模拟器，设置页人声引擎合并、创作页折叠、
  设备语音、通知栏与后台播放仍需真机走一遍；ONNX 的 XNNPACK/NNAPI 也需实测耗时。

> ONNX 真机加速、和声进阶、朗读韵律进阶、谱面编辑已在 v1.6.0 交付（见上），
> 不再列为待开发候选；这里只保留真机验收事项。


