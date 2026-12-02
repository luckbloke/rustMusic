# 声澜音乐（Shenglan Music）

> 用一句灵感，生成一首完整的歌。  
> **Flutter UI + Rust 音频引擎 + 本地 MP3 渲染 + 设备/云端 TTS + 后台播放**，打包为 Android APK。

声澜音乐把「AI 写词 → AI 编曲 → 人声合成 → DSP 混音 → MP3 编码 → 播放/分享」整条链路放在设备本地完成。
默认使用本地中文写词、编曲与 Formant 人声引擎；也可以在设置中接入任意 OpenAI 兼容的 Chat Completions
与 `/audio/speech` 接口，获得流式云端歌词和更自然的云端 TTS 人声；或者直接调用系统离线 TTS 与
MeloTTS 这类本地歌声模型拿到真实人声。

当前版本：**v1.7.0（versionCode 12）**。APK 位于 `dist/声澜音乐-v1.7.0.apk`。

---

## v1.7.0 新增：SoulX-Singer 九图歌声 + 可用歌声权重

- **SoulX-Singer INT8 集成**：把 ModelScope 上 Apache-2.0 的
  `syxppp/SoulX-Singer-onnx-directml-int8` 九张 ONNX 图接进 Rust 引擎——
  文本/音高/音符类型/F0 四个编码器 → `preflow` → `cond_emb` → Euler
  flow-matching 扩散（CFG 双分支）→ `vocoder`，24 kHz 单声道输出。
  支持中文（带调拼音）与英文基础音节，音高严格跟随旋律。
- **可下载的歌声权重**：设置页新增「SoulX-Singer INT8」面板，从 ModelScope
  下载 16 个文件（约 922 MB，含 `diff_step` 与 `vocoder`），支持镜像回退、
  断点续传、停滞看门狗；装好后自动写 `model.json`，复用现有 `onnx` 音色包链路。
- **扩散步数可调**：设置页提供 4–32 步滑杆，默认 10 步。INT8 管线在桌面 CPU
  （ORT 1.32）实测 16 步约 120 秒 / 4 秒音频（RTF≈30），定位为「高质量离线渲染」，
  手机端建议 8–16 步；渲染失败会逐句回退内置高保真 DSP，不会留下半首歌。
- **ONNX Runtime 升级**：Android 侧从 1.17.1 升到 **1.22.0**（arm64-v8a），
  以支持 opset 20 与 INT8 `MatMulNBits`；二进制只保留 arm64，减少包体。
- **零样本参考音色**：模型目录里放 `reference.wav` / `reference.mp3` 会自动
  提取 10 秒 mel 作为参考；没有则用 32 帧零 mel（模型内置平均音色）。
- **兼容性**：原有 Formant / 高保真 / 单图 ONNX / 设备/云端 TTS、创作、分轨导出、
  工程保存与后台播放全部保留；`soulx` 与 `onnx` 共用音色包目录与授权清单。

> 说明：SoulX 的日语路径来自 SXSEditor 的实验性 LoRA，本版不作为稳定卖点；
> 当前交付以中文/英文为主。INT8 权重在真机上的 RTF 与峰值内存尚未实测，
> 建议在 8 GB 以上内存的设备使用。

---

## v1.6.4 新增：创作页中间模块可折叠

- **创作页按模块折叠**：曲风与情绪 / 音乐参数 / 歌词草稿默认收起，标题行常驻并显示
  当前选择（如「城市流行 · 温柔」「C 大调 · 92 BPM」），点标题展开。
  首屏保留 hero + 灵感输入，末尾保留最新作品，生成按钮始终可见。
- **折叠状态独立记忆**：三个模块各自展开/收起，不影响彼此；切换曲风或生成歌词时
  不会把整页弹回顶部。
- **生成歌词后自动展开**：写词完成会自动展开「歌词草稿」并滚动到该模块，
  不会因为默认收起而看不到结果。
- **文档修正**：`谱面编辑` 确认是 v1.6.0 已交付功能（长按拖拽改音高），
  从 `TECH_PLAN.md` 的「下一步候选」移除并补记完成项；README 里过期的
  「乐谱 PDF 为位图嵌入」改为矢量 PDF 的真实限制说明。

---

## v1.6.3 新增：人声引擎合并为一个模块

- **设置页合并「真人语音 TTS」和「本地歌声模型」为「人声引擎」**：一个选择器
  管五种引擎（轻量共振峰 / 高保真本地 / ONNX 歌声 / 设备语音 / 云端语音），
  选中后只显示该引擎需要的设置。之前两个模块都能改 `vocalEngine`，
  容易互相打架，现在只有一处入口。
- **`useTts` 跟随引擎自动同步**：选设备/云端语音自动开启 TTS，选本地引擎自动关闭，
  不再出现「开关是关的、引擎却是 TTS」的错位状态。
- **模块标题直接显示当前路径**：如「ONNX 歌声 · 音色名」「设备语音不可用 · 点开可诊断」。
- 设备语音异常仍会自动展开并给出诊断与「改用本地高保真人声」回退。

---

## v1.6.2 新增：设置页折叠 + 设备语音自动回退

- **设置页按模块折叠**：云端写词 / 真人语音 TTS / 本地歌声模型 / 默认音乐参数 /
  本地引擎 / 关于，标题常驻、点击展开，首屏不再被长表单淹没；设备语音不可用时
  自动展开并显示逐引擎诊断。
- **设备语音自动回退**：编曲前先探测系统 TTS；引擎起不来或缺中文语音包时，
  直接用本地高保真人声完成整首歌，并提示原因，不再渲染半成品。设置页提供
  「改用本地高保真人声」一键回退。
- **引擎徽标**：回退时状态显示「设备语音不可用 · 本地高保真」，进度文案区分
  设备/云端合成。
- **文档**：`docs/voice-model-pack.md` 记录 Chiaki 声库的谐波缺陷判定，
  音色包槽位继续保留给可用的歌声权重。

---

## v1.6.1 新增：设备语音「真出声」硬校验

v1.6.0 只做到「失败不缓存 + 逐个引擎回退」，但设备上仍然没声音、错误照旧，
根因有两个，都是 v1.6.0 没覆盖的：

1. **`initState` 可能永久卡在 BUSY**。部分 ROM 的 TTS 引擎**永远不回调 `OnInitListener`**，
   于是 `ensureReady` 里排队等结果的回调一个都不会被调用 —— 界面拿不到新状态，
   就永远显示上一次的「初始化失败」。调「重新检测」也没用。
   → 现在每个引擎都有硬超时（8 s），超时就判这个引擎失败、换下一个。
2. **引擎能建、语言也支持，但只写静音**。空壳/残缺的中文语音包很常见：
   `isLanguageAvailable(zh-CN)` 返回可用，`synthesizeToFile` 也返回 SUCCESS，
   写出来的 WAV 峰值却是 0。v1.6.0 只在真正合成时才检测静音，
   于是「状态显示可用 → 试听没声音 → 错误又回来」。
   → 现在引擎初始化成功后**先自己合一句「你好」并检查峰值**，
   不过 24 就判这个引擎不能用，自动换下一个。状态里的 `available` 从此表示「真的出过声」。

配套改动：

- **多中文 locale**：按 `zh-CN → zh → zh-TW → zh-HK` 依次尝试，
  只装了繁体或通用 `zh` 的引擎不再被误判成不可用。
- **参数顺序**：先定语音/语言，再设语速音高（部分厂商引擎在 `setVoice` 时会重置这两个参数）。
- **手动选引擎**：设置页列出设备上所有 TTS 引擎（默认引擎不发声时换一个往往直接可用），
  选择持久化在 `tts_system_engine`。
- **逐引擎诊断**：设置页「诊断」按钮弹出明细 —— 每个引擎的初始化结果、
  实际 locale、探测峰值、字节数、耗时、失败原因。错误文案也从一句笼统的
  「初始化失败」改成「试了 N 个引擎：A 因为…；B 因为…」。
- **合并不再空跑**：编曲前先自检一次设备语音，引擎不可用/缺语音包直接给结论，
  不再逐行合成几十条全失败才报错。
- **版本可见**：设置页底部改为 `v1.6.1 · build 8`，便于确认装的是不是新包。

---

## v1.6.0 新增

1. **设备语音修复：无声与「初始化失败」常驻**
   - Kotlin 桥接（`MainActivity.kt`）不再把 `INIT_FAILED` 缓存成永久结论：失败只在本次会话内算数，
     试听/重试会强制重建引擎，并按「系统默认 → 已安装的其它 TTS 引擎」逐个回退。
   - 新增 `restart`（重建引擎）、`installData`（跳系统语音包安装页）两个 MethodChannel 方法，
     `status` 带 `force` 参数；合成结果做**静音检测**（16-bit 峰值 ≤ 24 视为没出声），
     引擎可用但缺中文语音包时返回 `needs_data`，界面给出「安装语音包」而不是「初始化失败」。
   - 设置页新增「重试引擎」「安装语音包」按钮；装完语音包回来点试听，旧错误自动清掉。
2. **ONNX 真机加速（XNNPACK / NNAPI EP）**
   - `onnx.rs` 新增 `SessionOptionsAppendExecutionProvider`（OrtApi 字段序号 192，`3 + ORT_API2_STATUS 计数` 校验过）；
     `accel` 策略 `auto` = XNNPACK → NNAPI → 纯 CPU 依次尝试，任一 EP 建会话失败静默回退，
     `Session.ep` 记录实际生效的执行方式并透出到 `voice_status`（「onnx: N 句 · 加速：XNNPACK」）。
   - 音色包 `model.json` 的 `onnx` 段可写 `"accel": "xnnpack" | "nnapi" | "cpu" | "auto"`（默认 auto）；
     `mn_onnx_probe` 与实际合成用同一套策略，「探测通过 = 真机真的能跑」。
3. **和声进阶：四声部 / 经过音 / 延留音 / 跟和弦切分**
   - 声部数放开到 1–4，叠置音程改为查表（三度模式 = 三度/五度/八度/十度），
     修掉旧实现 `steps × (v+1)` 在第三声部撞三全音的问题；
     `diatonic_step` 改用绝对音级索引，跨八度走 7 步以上不再塌回同一八度。
   - 新增三种润色（均可开关）：**经过音**（相距三度的两个和声长音之间插级进音）、
     **延留音**（换和弦先保持旧音制造不协和，再下行解决）、
     **跟和弦切分**（长音横跨和弦变化时在边界重新吸附换音）。
     声部间防撞（与旋律或更低声部距离 < 2 半音即跳过）。
4. **朗读韵律进阶：SSML 停顿与语调 + 音高轮廓**
   - 设备 TTS 支持把一行短语编译成 `<speak>` SSML：`<break>` 写停顿、`<prosody>` 写逐短语语速/音高，
     整行一次合成 —— 停顿是引擎自己休止出来的，不再依赖拼轨时的「窗口留白」死气口。
   - **音高轮廓跟随**：设备 TTS 本质是朗读、只会平着说。现在每个短语按它对应的旋律音
     相对全曲中位音高的距离做乘性升降（Android `setPitch(2.0)` ≈ 升八度），
     人声会跟着旋律起伏走，不再是播音腔。SSML 模式写进 `<prosody pitch>`，逐短语模式走 `setPitch`。
   - 只对已知支持 SSML 的引擎启用（Google TTS 白名单），其它引擎自动回退逐短语；
     设置页有开关（默认开）。SSML 被拒或合成失败时回退纯文本，保证能出声。
5. **谱面编辑：长按拖拽改音高**
   - 播放页五线谱长按旋律音符上下拖动：每半条谱线间距 = 一个半音，拖动中的音符粉色高亮，
     松手即写入旋律数据（同位置重复拖拽覆盖旧编辑，和声即时清空待重渲染）。
   - 编辑以 `MelodyEdit {start_beat, midi}` 进入工程文件与 `mn_compose`（容差 0.05 拍），
     「重新渲染」即按新音高重唱；只对最新作品开放，历史歌曲谱面只读。

## v1.5.0 新增

1. **乐谱导出改成真正的矢量 PDF**
   - `score_view.dart` 把版面计算抽成 `ScorePrintLayout`（与绘制解耦），新增 `services/pdf/` 子模块：
     `ttf_font.dart`（最小 TrueType 解析：cmap format 4/12/6、hmtx 宽度、head/hhea/OS2/post/name）、
     `pdf_doc.dart`（手写 PDF 1.4 对象表 / FlateDecode 流 / xref / Info 字典）、
     `vector_canvas.dart`（实现 `ui.Canvas` 的录制式画布，把绘制指令直接写成 PDF 内容流）。
   - 谱面路径改用自定义 `VPath`（M/L/C/Q/Z 指令）而不是 `ui.Path`，因此同一份路径既能给屏幕，
     也能翻译成 PDF 路径算子；`drawPath` 在 `VectorCanvas` 上**故意抛错**，逼所有谱面绘制走 `VPath`。
   - 嵌入 `ShenglanScore` 子集字体（1.72 MB，GB2312 一级字 3755 + ASCII + 中文标点 + 音乐符号）：
     `CIDFontType2` + `/Encoding /Identity-H` + `CIDToGIDMap /Identity` + `/W` 宽度表 + ToUnicode CMap，
     文字可选中可复制。字体由 LxgwWenKai Lite（OFL 1.1）子集而来，按 OFL 保留字体名（RFN）要求改名为
     `Shenglan Score`，`nameID 0/13/14` 原样保留，`assets/fonts/ShenglanScore-OFL.txt` 随包分发。
   - 同一份 96 音符 / 48 秒的谱面：位图 PDF 约 5–8 MB → **3 页 1.15 MB**，任意缩放不失真；
     导出后弹窗显示页数与体积，字体缺字时提示「N 个生僻字未收录」。
2. **音色包授权清单外置，可在线更新**
   - 授权白名单从 `voice.rs` 的硬编码数组搬到 `native/src/license_list.rs`：内置 13 条常见授权
     （MIT / Apache-2.0 / BSD / MPL / Unlicense / CC0 / CC-BY / CC-BY-SA / LGPL / GPL / CC-BY-NC…），
     同时支持外部清单 `<voice_models>/license_list.json`（包内优先）。
   - 匹配规则改为「先精确匹配别名，再取被包含的最长别名」，修掉 `lgpl-3.0` 被 `gpl-3.0` 抢先匹配的歧义；
     文件缺失/JSON 损坏/必填字段缺失时**静默回退内置表**，不会让引擎不可用。
   - `mn_voice_models` 与 `mn_onnx_probe` 都返回 `license_label` / `license_list_version` /
     `license_list_source`，设置页显示「授权清单 v1（文件）」并在每个音色包的状态里标出当前生效的清单版本，
     排查「换了清单为什么不生效」不用再猜。
3. **多声部：主旋律 + 自动和声**
   - 新增 `native/src/harmony.rs`：按调内音阶把旋律音走 N 个音级（三度/六度/八度）→ 吸附到当前和弦音 →
     参考上一颗和声音做级进优先的声部进行 → 约束在可唱音域（F2–C6）且不许撞同度。
     副歌里那条「死降三度」的老和声让位给这套分配（关闭和声时才会退回旧行为）。
   - 支持 1–2 个声部（三度 + 五度叠置）、上方/下方、仅副歌、音量 0–150%，
     以及「人声唱」/「器乐」两种渲染：人声模式下同一引擎同词同音节演唱（ONNX 也会逐句推理和声），
     云 TTS / 纯器乐模式自动退成 lead 音色的器乐声部。
   - 和声写进 `ComposeResult.harmony`，因此五线谱多出一排小符头（紫色、偏右避让）、MusicXML 多出
     `<part id="P2">` 声部、MIDI 多出一条「和声 / Harmony」轨（GM 54），播放页信息区显示和声音数。
   - 创作页与调音台面板都能调（调音台里原来那条「和声」推子改名为「和弦铺底」以免混淆）。
4. **TTS 朗读韵律：按标点停顿与情感**
   - 新增 `native/src/prosody.rs`：把一行歌词按 `，、；：` 与 `。！？…` 切成短语，
     停顿长度按标点给默认值（逗号 180 ms / 句末 340 ms），再从该行可用时长里扣掉 ——
     剩下的时间按字数分配给各短语，一行里停顿最多占 35%，短句不会被停顿吃空。
   - 语速与音高按段落能量微调（副歌 1.09× / 主歌 1.02×，音高 ±3%），疑问句尾音上扬、陈述句尾音落下；
     顺带产出中文「情感指令」，云端 TTS 支持 `instructions` 时可直传（开关默认关，`tts-1` 会因未知参数报错）。
   - 设备 TTS 逐短语 `setSpeechRate` / `setPitch`；由于每个短语只占自己的说话时间，
     段间空白就是真正的换气停顿。`lines.json` 升到 v2，记录每个短语的文本、窗口、语速、停顿，
     重渲染与「导出人声分轨」都复用同一份分句结果。
5. **离线歌声包双轨：内置或下载**
   - 新增 `VoiceModelDownloader` + 设置页「免配置歌声包 · MeloTTS 中文（MIT）」面板：
     逐文件下载（`model.onnx` 170 MB + `tokens.txt`），支持镜像回退（`hf-mirror` → `huggingface`）、
     断点续传（`Range: bytes=`，服务器忽略 Range 时自动清空重来）、30 秒停滞看门狗，
     下载完用 Rust 流式 `mn_sha256` 校验（170 MB 不进 Dart 堆）。
   - 构建变体：`./scripts/build_android.sh`（或 `build_android.ps1 -TtsModel`）支持
     `lite`（默认，APK 不含权重，首次使用时下载）/ `bundled`（把权重打进 `assets/tts_model/`，约 +65 MB）。
     原生侧新增 `extractAsset` 通道，用 `AssetManager` 流式复制到音色包目录（不能用 `rootBundle` 一次性读 170 MB）。

---

## v1.4.0 新增

1. **真实人声：系统离线 TTS + MeloTTS 免配置包**
   - 新增 `SystemTtsService` 与 Android 原生 `TextToSpeech` 桥（`MethodChannel shenglan/tts`），
     走 `synthesizeToFile` 落 WAV，无需联网、无需 API Key。设置页新增「真人语音 TTS」卡片：
     「设备语音 / 云端接口」二选一，可列出系统已装的语音包、试听、调速（0.5–2.0×）与音高（0.5–2.0×）。
   - 原生侧优先选离线 + 高质量语音；`UtteranceProgressListener.onDone` 在主线程回调，
     因此等待放在单线程池 + `Handler.post` 回主线程，避免主线程自等死锁；单行 120 秒超时。
   - 新增 `encode::decode_audio`：按文件头自动嗅探 WAV / MP3，WAV 支持 8/16/24/32-bit PCM 与 float32，
     设备 TTS 的 WAV 与云端 TTS 的 MP3 走同一条混音链路。
   - MeloTTS 音色包**免写 `model.json`**：把导出的 `model.onnx` + `tokens.txt` 放进音色包目录，
     引擎读 ONNX 元数据（`model_type=melo-vits`、`sample_rate`、`add_blank`、`license`）自动建立配置。
   - 新增 MeloTTS 中文前端（`phonemize::melo_stream`）：按模型自带 `lexicon.txt` 校准的
     声母/韵母写法（`知 zh ir`、`字 z i0`、`学 x ve`、`元 y van`、`啊 AA a`…），声调走独立 `tones` 张量。
     实测 170 MB 的 MeloTTS 在桌面 1.4–1.8× 实时，声调轮廓正确。
2. **ONNX 长句分块推理 + 两段式声码器链**
   - 长句按音素分块（默认 96 音素，自动回溯到空白音素边界），逐块推理后用交叉淡化拼接，
     再做去首尾静音 → 可选跟随旋律改音高 → OLA 对齐到音符槽位，长句不再有整段伸缩痕迹。
   - 修复 `Session::run` 输出维度写死 8 维的问题（新增 `get_dims_count` 按真实 rank 读取）：
     3 维输出 `[1,n_mels,T]` 现在能被正确识别，`mel` 类模型可接第二个 ONNX 会话做声码器。
     新增 `vocoder_file / vocoder_input / vocoder_layout(n/tn)` 字段与 `run_vocoder()`。
   - `native/testdata/chain/` 提供两段式最小模型（音素→mel、mel→波形），
     `cargo run --example chain_check` 可直接验证「mel 布局转换 → 第二会话 → 波形」全链路。
3. **乐谱导出 PDF / MusicXML**
   - 播放页菜单新增「导出乐谱 MusicXML」「导出乐谱 PDF」。MusicXML 3.1 partwise
     （`divisions=8`）含调号 fifths、速度标记、`<harmony>` 和弦符号与 `offset`、休止补齐、连音与歌词。
   - PDF 走 `RepaintBoundary` 位图（2.5× 像素比）+ `ZLib` 压缩成 RGB24 图像对象，手写 PDF 1.4
     对象表与 xref，A4 居中排版，矢量打印不再是截图糊图。
4. **和弦编辑支持拍内换和弦**
   - `ChordEdit` 新增 `beat`（0–3）：同一个小节可在第 1/2/3/4 拍各换一次和弦，
     引擎按覆盖点把原和弦切段并逐段重算 voicing / 名称 / 级数 / 根音与低音。
   - 和弦编辑面板每行新增「拍位」按钮，点击 1→2→3→4 循环。
5. **修复：设置页「ONNX 歌声模型」点击无反应**
   - 原因是反馈文案渲染在下方音色包卡片里，离 chip 太远。现在四条路径（加载中 / 运行时不可用 /
     无就绪包 / 切换成功）都会弹 SnackBar 并自动滚动到音色包卡片。

---

## v1.3.0 新增

1. **量化 VITS / So-VITS 的 ONNX 推理（真跑模型，不是占位）**
   - 内置 `libonnxruntime.so`（ONNX Runtime 1.17.1，arm64-v8a / armeabi-v7a），运行时 `dlopen`，
     不写死在链接期：没有 ORT 的机型只是退化为 DSP，不影响启动。
   - 新增中文前端：汉字 → 拼音（内置 20k+ 字表，含声调）→ 声母/韵母音素 → 符号 id，
     支持 `model.json` 自定义符号表与多音字覆盖（`pinyin_overrides`）。
   - 新增声学前端：Hann STFT、mel 滤波器组、log-mel 归一化、YIN 基频提取；
     可导出 f0/mel 统计用于校验模型（`mn_analyze`）。
   - 逐句推理 → 线性重采样 → OLA 时间对齐到音符时长 → 电平归一，再与伴奏混音。
   - 权重授权与完整性：`weights_sha256` 校验 + 授权白名单（MIT / Apache / CC-BY / CC-BY-NC…），
     未知授权直接拒绝加载；署名与授权链接透出到设置页。
   - 设置页每个音色包都会显示「ONNX 可用/不可用 + 原因 + 权重大小 + 授权」，可点「试加载」
     真正建一次会话验证；任何失败都会回退高保真引擎并在结果里说明原因。
   - 格式与字段见 `docs/voice-model-pack.md`。
2. **播放页新增「乐谱」——可照弹的钢琴大谱表**
   - 高音谱表画旋律（`song.melody`）与歌词音节，低音谱表画和弦根音 / 五音，纯器乐小节自动
     摊成三音让谱面依然能弹。
   - 正确绘制调号（升/降号位置按谱表摆放）、4/4 拍号、加线、符头/符干/符尾、临时升降号、
     和弦符号与级数、小节号与终止线。
   - 播放时游标随进度移动并高亮当前音符，自动滚动到当前行；点谱面按小节定位，点音符精确跳转。
3. **可选的 ONNX 声学自检**
   - 新增 ABI：`mn_onnx_probe`（真建会话并列出输入/输出）、`mn_analyze`（f0/mel 统计）。
   - `native/examples/onnx_check.rs` 在主机上用最小 ONNX 模型跑通「加载 → 推理 → 对齐 → 混音」全链路。

---

## v1.2.0 新增

1. **高保真本地歌声与音色包**
   - 新增 `hifi` 本地引擎：声门脉冲、四组共振峰、气声、颤音、胸腔共鸣、双声部与连唱滑音，仍然是纯 DSP、零联网。
   - 音色包放在 `<documents>/voice_models/<包名>/model.json`，可调 `formant_scale / brightness / breath / vibrato_* / chest / rasp / double`；设置页可扫描、试选并切换。
   - 架构为量化 VITS/So-VITS 的 ONNX 推理预留了 `model.onnx` 槽位（v1.3.0 已接入，见上）。
2. **工程级调音台与和弦编辑**
   - 轨道音量（鼓组/贝斯/和声/主奏/人声）、混响发送、延迟发送、总线增益、立体声宽度全部可调。
   - 新增立体声乒乓延迟总线；混响与延迟发送量按轨道独立加权。
   - 支持逐小节覆盖自动和弦（`C`、`Am7`、`Fmaj7`、`G7`、`Dsus4`、`G/B` 等），非法符号自动忽略。
   - 播放页「调音台 / 和弦编辑」→「应用并重新渲染」会生成一个新版本；工程文件升级为 v2，完整保存这些参数。
3. **云端 TTS 分轨单独导出**
   - 生成云端 TTS 歌曲时，逐行音频不再用完即删，而是保留在 `<documents>/tts_lines/<标题>_<seed>/`。
   - 播放页「导出云端人声分轨」输出：整轨 `*_tts_vocal.wav`（与母带逐样本对齐）、全部逐行 MP3、`timeline.json`。
   - 重新渲染云端 TTS 作品时会复用逐行音频，只重新渲染伴奏并对齐混音，不需要再次联网。

---

## v1.1.0 新增

1. **真实人声**
   - 本地：`voice.rs` 的 Formant 合成（元音共振峰、辅音噪声、颤音、滑音），无需模型与联网。
   - 云端：逐行请求 OpenAI `/audio/speech`，Dart 落盘后在 Rust 里做 OLA 时间伸缩、时间对齐、混音与重新编码。
   - 未配置 TTS 或网络失败时自动回退本地人声，不会留下只有引导音量的半成品。
2. **导出与工程**
   - MIDI：SMF Type 1，5 轨（conductor / 主旋律+歌词元事件 / 和声 / 贝斯 / 鼓组）。
   - 分轨：鼓组、贝斯、和声、主奏、人声 5 组 WAV，各自峰值归一到 -3 dBFS。
   - 工程：`<documents>/projects/*.json` 保存完整 `ComposeRequest`，可从曲库「工程」页一键还原创作参数。
3. **曲风 / 情绪 embedding 插值**
   - 8 维向量（energy / brightness / warmth / groove / space / grit / acoustic / density）+ 情绪偏移。
   - 创作页可选第二个曲风并连续调节比例（如「流行×电子 35%」），再映射回编曲参数。
4. **云端流式歌词**
   - 使用 SSE（`stream: true`）逐 token 返回；创作页实时预览已生成的段落与歌词行，可随时停止。
5. **后台播放与通知栏**
   - `audio_service` + `audio_session`：锁屏、通知栏、蓝牙/耳机按键控制，暂停/继续/上一首/下一首/停止。
   - `MainActivity` 继承 `AudioServiceActivity`，清单注册 `AudioService` 与 `MediaButtonReceiver`。

---

## 功能

- **真实人声**：MeloTTS / 量化 VITS / So-VITS 的 ONNX 歌声模型（免配置包，支持分块推理与声码器链）、
  系统离线 TTS（设备语音包）、云端 TTS，以及高保真/轻量两条纯 DSP 路径。
- **AI 写词**：本地押韵词库 + 意象/句式模板，支持主题、关键词、曲风、情绪、随机种子；可选云端大模型流式写词，失败自动回退本地。
- **AI 作曲 / 编曲**：自动选择调式与和声进行，生成前奏、主歌、预副歌、副歌、桥段、尾声；包含鼓组、贝斯、Pad、Pluck、Arp、Lead 与人声。
- **生成 MP3**：44.1 kHz / 192 kbps 立体声，纯 Rust `rusty_mp3` 编码，写入 ID3v2.4 标签（标题/艺术家/专辑/流派/时长）。
- **内置播放器**：播放/暂停、进度拖动、上一首/下一首、随机、单曲/列表循环；实时波形、歌词同步高亮、和弦视图、钢琴卷帘，以及可照弹的钢琴大谱表（五线谱）。
- **后台播放**：通知栏与锁屏控制，切到后台/锁屏继续播放。
- **曲库**：作品搜索、分享 MP3、删除、文件信息；独立「工程」视图可恢复创作参数。
- **多声部**：主旋律 + 自动和声（三度/六度/八度、上/下方、1–2 声部、仅副歌、人声或器乐），
  每个和声音都吸附到当前和弦音，写进五线谱、MusicXML 第二声部与 MIDI 独立轨。
- **朗读韵律**：TTS 按标点自动分句并插入停顿，按段落能量调语速与音高；云端可带情感指令。
- **导出**：MIDI、5 组分轨 WAV、TTS 人声分轨（整轨 WAV + 逐句音频 + 时间轴）、乐谱 MusicXML、乐谱 PDF（矢量）、工程 JSON，可一次分享全部文件。
- **隐私**：伴奏、母带和工程文件不离开设备；只有开启云端写词/TTS 时才发送歌词提示词或歌词文本。

---

## 界面一览

```
┌─────────────────────────────┐
│  声澜音乐        ● 云端+本地│
│                             │
│  把此刻的心情               │
│  写成一首歌                 │
│                             │
│  [灵感主题...............]  │
│  #晚风  #星光  + 添加意象   │
│                             │
│  🎹流行 🎸民谣 🎛️电子 ...   │
│  温柔 · 思念 · 治愈 ...     │
│  曲风融合：流行×电子 35%    │
│                             │
│  C  G  D  A  E  F  Am ...   │
│  速度  ──────●────  92 BPM  │
│  真实人声            [开]   │
│  [本地共振峰] [云端 TTS]    │
│                             │
│  [  AI 写词  ] [ 生成歌曲 ] │
│                             │
│  歌词草稿           [云端]  │
│  云端实时生成 …      [停止] │
│  [歌名...................]  │
│  [主歌]                     │
│  晚风吹过天台 ...           │
└─────────────────────────────┘
     创作 · 曲库（作品/工程）· 设置
```

---

## 项目结构

```
D:\music
├─ app/                         # Flutter 应用
│  ├─ lib/
│  │  ├─ main.dart              # AudioService.init + 依赖装配
│  │  └─ src/
│  │     ├─ models/song.dart    # Song / 歌词 / 时间轴 / 调音台 / 和弦编辑
│  │     ├─ models/project.dart # 工程文件（v2：含 mix / chord_edits / 音色包）
│  │     ├─ models/mix_settings.dart # 轨道音量、发送、总线参数、拍内和弦编辑
│  │     ├─ models/harmony_settings.dart  # 多声部：和声模式/方向/音量/引擎
│  │     ├─ models/tts_prosody.dart       # 朗读韵律设置与短语计划
│  │     ├─ services/           # FFI、LLM/SSE、云端 TTS、系统 TTS、播放器、
│  │     │                       # audio_service、曲库、设置、分享、乐谱导出（MusicXML）
│  │     ├─ services/pdf/       # 矢量 PDF：TTF 解析 / PDF 写入器 / 录制式 Canvas / VPath
│  │     ├─ state/              # StudioController（写词/编曲/TTS/导出/工程）
│  │     ├─ screens/            # 创作 / 曲库 / 播放 / 设置
│  │     ├─ widgets/            # 波形、钢琴卷帘、五线谱、封面、调音台、迷你播放器…
│  │     └─ theme/
│  ├─ android/                  # Android 工程（jniLibs 放 Rust .so）
│  │  └─ app/src/main/kotlin/…/MainActivity.kt  # audio_service + MethodChannel shenglan/tts
│  ├─ test/
│  └─ pubspec.yaml
├─ native/                      # Rust 核心
│  ├─ src/                      # lyrics / theory / style / plan / voice / synth / midi / mix / encode
│  │                            # + onnx / phonemize / pinyin_table / acoustic / hash（ONNX 歌声链路）
│  │                            # + harmony（多声部）/ prosody（朗读韵律）/ license_list（授权清单）
│  ├─ examples/                 # generate_demo / inspect / engine_check / onnx_check
│  │                            # + melo_check（真模型测速）/ chain_check（两段式声码器）
│  │                            # + harmony_check（和声分配）/ prosody_check（分句与停顿）
│  ├─ third_party/              # onnxruntime_c_api.h（1.17.1，OrtApi 表序号来源）
│  ├─ testdata/                 # pack/（最小歌声包 672 B）、chain/（两段式最小模型）
│  └─ Cargo.toml
├─ scripts/
│  ├─ build_android.ps1         # Windows 一键构建（Rust + APK）
│  ├─ build_android.sh          # macOS / Linux 一键构建
│  └─ make_icon.ps1             # 生成启动图标 / 自适应图标 / 启动页 Logo
├─ dist/                        # 交付用 APK
├─ docs/icon-1024.png           # 商店用图标素材
├─ docs/voice-model-pack.md     # 本地音色包格式说明
├─ TECH_PLAN.md                 # 详细技术方案
└─ README.md
```

---

## 环境要求

| 工具 | 版本 |
| --- | --- |
| Flutter | 3.50.x（Dart 3.14） |
| Java | JDK 17 |
| Android SDK | Platform 36、Build-Tools 36.0.0、Platform-Tools |
| Android NDK | 28.2.13676358 |
| Rust | 1.98+，安装 3 个 Android target |
| Kotlin / AGP | 2.4.20 / 9.3.1（模板自带） |

安装 Rust Android 目标：

```bash
rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android
```

---

## 一键构建 APK

### Windows（PowerShell）

```powershell
$env:ANDROID_HOME = "C:\path\to\android-sdk"
$env:JAVA_HOME     = "C:\Program Files\OpenLogic\jdk-17.0.11.9-hotspot"
$env:Path = "$env:ANDROID_HOME\platform-tools;$env:Path"

.\scripts\build_android.ps1
```

### macOS / Linux

```bash
export ANDROID_HOME="$HOME/Android/Sdk"
export ANDROID_NDK_HOME="$ANDROID_HOME/ndk/28.2.13676358"

./scripts/build_android.sh
```

脚本会：

1. 用 NDK clang 交叉编译 `melody_native` 为 3 个 ABI 的 `.so`；
2. 复制到 `app/android/app/src/main/jniLibs/<abi>/`；
3. 执行 `flutter pub get` 与 `flutter build apk --release`。

构建变体（离线歌声包）：

```bash
./scripts/build_android.sh                      # 默认 lite：APK 不含 170 MB 权重，首次使用时在设置页下载
TTS_MODEL=bundled ./scripts/build_android.sh    # 把 model.onnx + tokens.txt 打进 assets/tts_model/
TTS_MODEL_SOURCE=/path/to/tts_model TTS_MODEL=bundled ./scripts/build_android.sh
```

Windows 用 `build_android.ps1 -TtsModel lite|bundled`，默认从 `D:\rustreader\rustreader\app\assets\tts_model`
取权重。脚本用 `# BEGIN tts-assets … # END tts-assets` 标记块改写 `pubspec.yaml`，构建结束自动还原为 lite。

> 构建提示：`app/android/gradle.properties` 把 Gradle 堆上限设为 `-Xmx3G`（针对 8 GB 内存的机器）。
> 改回 `-Xmx8G` 会让 R8/dex 阶段在 8 GB 机器上频繁换页，表现为长时间无输出。release 构建在本机约需 18 分钟。

产物：

```
app/build/app/outputs/flutter-apk/app-release.apk
```

> 安装到手机：`adb install -r app/build/app/outputs/flutter-apk/app-release.apk`
>
> v1.7.0 交付件：`dist/声澜音乐-v1.7.0.apk`（40.02 MB / 41,961,272 字节，versionCode 12 / versionName 1.7.0，
> 仅 arm64-v8a，SHA256 `7609869A372A8FD0321FA44732E52D5682CD4A2EAB5D148392B40E0B2F0E4DAE`）
>
> v1.6.4 交付件：`dist/声澜音乐-v1.6.4.apk`（86.23 MB / 90,416,578 字节，versionCode 11 / versionName 1.6.4，
> SHA256 `874EA5BD8614E4A43185010F65E689F609630CE2E874F8DAE854358AFB1BBF3D`）
>
> v1.6.3 交付件：`dist/声澜音乐-v1.6.3.apk`（86.21 MB / 90,400,194 字节，versionCode 10 / versionName 1.6.3，
> SHA256 `A7C0864AC6BF2DEE28FB59E5912D4BDE503E86B55E14466C25FE22ED9FE726AD`）
>
> v1.6.2 交付件：`dist/声澜音乐-v1.6.2.apk`（86.21 MB / 90,400,194 字节，versionCode 9 / versionName 1.6.2，
> SHA256 `988A2DE31B62DC5854420651AEBA0B01EDD045922FF7C02760A5F153C94DD461`；
> 三个 ABI 的 `libmelody_native.so` 为 1,564,008 / 1,087,312 / 1,804,440 字节）
>
> v1.5.0 交付件：`dist/声澜音乐-v1.5.0.apk`（85.98 MB，versionCode 6 / versionName 1.5.0，SHA256
> `E0901975338A3A94885F7509D151039D6EBDAD23CDBBB44C89FC4D05C13511A7`）
>
> v1.6.1 交付件：`dist/声澜音乐-v1.6.1.apk`（86.15 MB / 90,338,434 字节，versionCode 8 / versionName 1.6.1，
> SHA256 `BE4BD7D0D84FDAD0524AD0CCF0D3B966BED481330215C44F06AD0B2A3E025C8F`）
>
> v1.6.0 交付件：`dist/声澜音乐-v1.6.0.apk`（86.07 MB / 90,272,658 字节，versionCode 7 / versionName 1.6.0，
> SHA256 `8ABA04E281E69600280A11078AF94B692A9F17DFD5D4B16468F109BE026253F2`）
>
> 体积较 v1.4.0 增加 2.04 MB：矢量谱嵌入的 `ShenglanScore.ttf` 占 1.72 MB，
> 其余是新增的 `harmony` / `prosody` / `license_list` 代码与 `mn_tts_plan`、`mn_sha256` 两个导出符号。
> 三个 ABI 的 `libmelody_native.so` 为 1,540,680 / 1,071,960 / 1,775,448 字节。
>
> 上一版留档：`dist/声澜音乐-v1.4.0.apk`（83.94 MB，versionCode 5，SHA256
> `43D4893759631A4F70696FB22F2BFF4DF246AC8BA5C7DB7081B47EAAF9957C61`）；
> `dist/声澜音乐-v1.3.0.apk`（83.61 MB，versionCode 4，SHA256
> `E846924839FB1CE3337A573573C447755EC23322222CD16124B78476B763DEA3`）

### 图标 / 启动页（可选）

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\make_icon.ps1
```

重新生成 `mipmap-*/ic_launcher.png`（传统图标）、`mipmap-*/ic_launcher_foreground.png`
（Android 8+ 自适应图标）、`drawable-nodpi/splash_logo.png`（启动页）以及 `docs/icon-1024.png`（商店素材）。
修改配色/波形请编辑脚本内的 `IconKit` C# 渲染代码。

### 手动构建

```bash
# 1. Rust
cd native
export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER=$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/<host>/bin/aarch64-linux-android24-clang
cargo build --release --target aarch64-linux-android
# 同理 armv7-linux-androideabi、x86_64-linux-android

# 2. 复制 .so
cp target/aarch64-linux-android/release/libmelody_native.so \
   ../app/android/app/src/main/jniLibs/arm64-v8a/

# 3. Flutter
cd ../app
flutter pub get
flutter build apk --release
```

Windows 下 clang 包装脚本是 `.cmd`，建议直接把 `clang.exe` 设为 linker，并附加
`-C link-arg=--target=<triple><api>`（脚本已处理）。

ONNX Runtime 不需要参与 Rust 链接：`onnx.rs` 只用 `dlopen`/`dlsym` 取函数指针。
只需把官方 AAR 里的 `libonnxruntime.so` 放到 `jniLibs/arm64-v8a` 与 `jniLibs/armeabi-v7a`：

```bash
# onnxruntime-android-1.17.1.aar 来自 Maven Central
unzip -j onnxruntime-android-1.17.1.aar \
  "jni/arm64-v8a/libonnxruntime.so" "jni/armeabi-v7a/libonnxruntime.so" -d /tmp/ort
cp /tmp/ort/libonnxruntime.so app/android/app/src/main/jniLibs/arm64-v8a/
```

两个 ABI 合计约 27 MB，会直接体现在 APK 体积上（v1.5.0 的 APK 约 86 MB）。

---

## 使用流程

1. 打开「创作」页，输入灵感主题（或点选「夏夜的天台」「城市雨夜」等预设）。
2. 添加 1–6 个意象关键词，选择主曲风、情绪、调性、BPM。
3. 在「曲风融合」里点选第二个曲风并拖动比例；滑杆会在两个 8 维向量之间连续插值。
4. 打开「真实人声」，选择「轻量共振峰」「高保真本地」「ONNX 歌声」或「真人语音 TTS」；关闭则生成纯器乐。
   高保真引擎与 ONNX 引擎都可在设置中加载音色包；TTS 引擎可在「设备语音 / 云端接口」之间切换。
5. 点 **AI 写词**：
   - 未配置云端 → 本地引擎立即生成；
   - 已配置云端 → SSE 流式预览，失败自动回退普通云端/本地。
6. 在「歌词草稿」中直接修改歌名/歌词；`[主歌]`、`[副歌]` 等方括号会被编曲识别为段落。
7. 点 **生成歌曲**，等待渲染；TTS 会逐行合成后混音，完成后自动进入播放页并开始播放。
8. 播放页右上角菜单：
   - 分享 MP3
   - 导出 MIDI
   - 导出分轨 WAV
   - 导出 TTS 人声分轨（输出整轨 WAV + 逐行音频 + timeline.json）
   - 导出乐谱 MusicXML / 导出乐谱 PDF
   - 调音台 / 和弦编辑（可拍内换和弦，调整后重新渲染，生成新版本）
   - 保存工程文件
   - 播放页「歌词 / 和弦 / 旋律 / 乐谱」四个页签：乐谱是可直接照弹的钢琴大谱表，点击谱面即可定位播放
9. 曲库顶部可切换「作品 / 工程」；工程页可载入创作页重新生成或删除。

---

## 云端写词配置

进入「设置 → 云端 AI 写词」：

| 字段 | 示例 |
| --- | --- |
| 接口地址 | `https://api.openai.com/v1` |
| API Key | `sk-...` |
| 模型 | `gpt-4o-mini` / `deepseek-chat` / `qwen-plus` |

- 兼容任意 OpenAI Chat Completions 协议网关（DeepSeek、Moonshot、OneAPI、Ollama 等）。
- 地址末尾不需要写 `/chat/completions`，程序会自动补全。
- 点「保存并测试连接」可验证配置。
- 写词优先走 SSE 流式接口；若网关不支持 `stream: true`，会自动回退普通请求。

---

## 真人语音 TTS 配置

进入「设置 → 真人语音 TTS」，顶部可在 **设备语音** 与 **云端接口** 之间切换。

### 设备语音（离线，默认）

用 Android 系统自带的 `TextToSpeech`，不需要任何 Key、不联网。

| 控件 | 说明 |
| --- | --- |
| 语音 | 列出系统已安装的语音包，优先离线 + 高质量；点击可切换 |
| 语速 | 0.5–2.0×（默认 1.0） |
| 音高 | 0.5–2.0×（默认 1.0） |
| 试听 | 合成一句「晚风吹过天台，灯火慢慢亮起来」并直接播放 |

- 首次使用前请在系统设置里给「声澜音乐」安装/启用中文语音数据（Google TTS、讯飞、华为/小米语音等都可）。
  卡片顶部会显示当前引擎名、语音数量与就绪状态。
- 逐行合成写到作品目录的 `line_XXX.wav`，由 Rust 解析 WAV 后做时间伸缩、对齐与混音。
- 数字与英文按系统引擎的读法处理；没有可用语音包时会出现明确提示，此时可切回云端接口或本地 DSP 引擎。

### 云端接口

| 字段 | 示例 |
| --- | --- |
| TTS 接口地址 | `https://api.openai.com/v1` |
| TTS API Key | `sk-...` |
| TTS 模型 | `tts-1` / `gpt-4o-mini-tts` |
| 音色 | `alloy` / `nova` / `shimmer` 等 |
| 混音增益 | 1.0×（0.4–2.0） |

- 兼容 OpenAI `/audio/speech` 协议，也适用于 LocalAI、openedai-speech 等兼容服务。
- 地址末尾不需要写 `/audio/speech`，程序会自动补全。
- 点「保存并试听合成」会实际请求一小段语音，验证 Key、模型与音色。
- 歌词按行逐条合成；Rust 会做 0.6–1.6 倍 OLA 时间伸缩、淡入淡出、电平归一与软限幅。
- 逐行音频会保留在作品目录，可在播放页导出「TTS 人声分轨」：整轨 WAV 与母带逐样本对齐，同时保留逐行音频与时间轴 JSON。
- 只有歌词文本会发送到 TTS 接口；伴奏与母带在本机处理和混音。

### 本地歌声模型

想拿到比 TTS 更接近「唱」的效果，把 MeloTTS 这类模型的 `model.onnx` + `tokens.txt` 放进
`<documents>/voice_models/<包名>/`，设置页会自动识别并建配置，无需手写 `model.json`。
详细字段与导出方法见 `docs/voice-model-pack.md`。

---

## 测试

```bash
# Rust
cd native
cargo check
cargo test
cargo run --release --example generate_demo -- target/demo
cargo run --release --example engine_check
cargo run --release --example onnx_check      # 主机端 ONNX 推理自检（需 pip install onnx onnxruntime）
cargo run --release --example chain_check     # 两段式声码器链路（mel → 波形）
cargo run --release --example harmony_check   # 多声部：和声分配 + 和弦音校验 + 混音差值
cargo run --release --example prosody_check   # 朗读韵律：分句、停顿预算、成品静音检测
cargo run --release --example melo_check -- <MeloTTS 目录>   # 真模型加载 + 两轮推理测速
cargo run --release --example inspect -- target/demo/<生成的歌曲>.mp3

# Flutter
cd app
flutter analyze
flutter test
```

`engine_check` 会验证：风格插值 → 拍内和弦覆盖 → 调音台参数 → 编曲渲染 → MIDI → 5 组分轨 WAV →
TTS 混音 → 人声拼轨 → 解码回读。`onnx_check` 会验证：拼音音素化 → 组张量 → ORT 会话 →
推理输出 → OLA 对齐 → 混音写盘。`chain_check` 验证 `vocoder_file` 两段式链路（mel 布局转换 →
第二个会话 → 波形长度与有效样本数）。`melo_check` 用真实 MeloTTS 权重跑两轮，第二轮即稳态速度。
`harmony_check` 验证和声音必须是和弦音、跨度可唱、只在副歌出现，并用「开/关和声的分轨差值」
确认和声真的混进了成品。`prosody_check` 验证分句窗口不越界、停顿预算不超过行长 35%，
再把「与短语同长的音频」走真实 `mix_tts` 混进静音母带，解码后逐段核对静音位置。

v1.6.0 自检结果：

- Rust **53 个单测**通过（新增音高覆盖 1、和声进阶 4、EP 策略 1）。
- Flutter：`flutter analyze` 无问题；`flutter test` **7 项**通过。
- `flutter build apk --release` 成功（首次 1,038 s + 音高轮廓增量 259 s）：90,272,658 字节，
  `versionCode=7` / `versionName=1.6.0`。
- 交付件 `dist/声澜音乐-v1.6.0.apk` SHA256
  `8ABA04E281E69600280A11078AF94B692A9F17DFD5D4B16468F109BE026253F2`。

v1.5.0 自检结果：

- Rust **47 个单测**通过（新增和声分配 5、朗读韵律 4、授权清单 3、OLA 定长补齐 2、SHA-256 增量 1）。
- `harmony_check`：`melody=37 harmony=25 chords=17`，和弦音不符 / 跨度异常 / 副歌外都是 0；
  关闭和声时 `harmony=0`。vocal 分轨 RMS 开 0.0578、关 0.0560，能量差 25.5%（和声真的进了成品）；
  `voices=2` 时 50 音；`direction=above` 全部高于旋律。
- `prosody_check`：6 行歌词切成 **12 个短语 · 6 处停顿 · 总停顿 1.08 s**；
  平均语速副歌 1.090 / 主歌 1.020；混音成品 69.43 s / 1,665,332 字节；
  成品里检出 9 处内部静音，6 个「带停顿」短语全部对上（停顿真的落在成品里），
  同样内容整行合成时最多只有 5 处。
- 矢量 PDF：3 页 1,154,973 字节、`missingGlyphs = 0`，文本可抽取可复制。
- Flutter：`flutter analyze` 无问题；`flutter test` **7 项**通过。
- `flutter build apk --release` 成功（705.5 s）：90,157,906 字节，`versionCode=6` / `versionName=1.5.0`。

v1.4.0 自检结果：

- Rust **30 个单测**通过（新增 WAV 编解码 3 项、MeloTTS 前端 5 项、OLA/交叉淡化/去静音/mel 判定 4 项、
  拍内和弦切分 1 项）。
- `engine_check`：36.60 秒编曲、5 个 stem WAV、TTS 混音 36.68 秒、人声分轨 36.60 秒 / 6456284 字节。
- `chain_check`：输出 8000 样本，有效 7990。
- `melo_check`：`ready = true`；第 1 轮 10.7 秒（含建会话），第 2 轮 **1.66 秒 / 2.4 秒音频**；
  F0 轮廓验证声调正确（3 声下探、4 声下行、1 声高平）。
- Flutter：`flutter analyze` 无问题；`flutter test` **6 项**通过（新增乐谱导出 MusicXML/PDF 结构校验）。

---

## 常见问题

**1. 启动时报 `libmelody_native.so` 找不到**

确认 `app/android/app/src/main/jniLibs/arm64-v8a/libmelody_native.so` 存在；重新执行构建脚本。
模拟器需要 `x86_64` 版本。

**1.2 设备语音合成不出来 / 报「没有可用语音」**

- 先看「设置 → 真人语音 TTS」卡片顶部状态：`就绪` 才算可用。
- 系统需要装中文语音数据：Google TTS（设置 → 语言与输入 → 文字转语音输出 → 安装语音数据），
  或用厂商自带的语音引擎（华为/小米/OPPO 等）。
- 部分定制系统禁止第三方应用调用 TTS 服务；`AndroidManifest.xml` 已声明
  `<queries><intent><action android:name="android.intent.action.TTS_SERVICE"/></intent></queries>`，
  若仍失败，把 TTS 后端切到「云端接口」或改用本地 DSP 引擎。
- 单行超过 120 秒会超时；超长句请先在歌词里断行。

**1.3 ONNX 歌声显示「不可用」**

设置页 →「本地歌声模型」会给出具体原因，按顺序排查：
`本机没有可用的 ONNX Runtime`（该 ABI 未打包 `libonnxruntime.so`，x86_64 模拟器即如此）、
`缺少权重文件 model.onnx`、`权重校验失败`（`weights_sha256` 与实际不符）、
`未声明授权`/`授权不在白名单内`、`该模型需要 mel 输入`。点每个包的「试加载」可直接看 ORT 的报错。

想先确认链路本身通不通，可以把仓库自带的 `native/testdata/pack/`（672 字节、MIT 的最小模型，
输出 440 Hz 正弦）整个目录拷进音色包目录，设置页会显示「测试正弦歌声 · ONNX」并可试加载；
它发出的不是歌声，验证完删掉即可。

**1.4 换了 `license_list.json` 为什么没生效**

清单查找顺序是 `<包目录>/license_list.json` → `<voice_models>/license_list.json` → 内置表，
文件里 `entries` 是**完整替换**内置表（不是增量合并）。改完点设置页音色包卡片的刷新按钮，
「授权清单 vN（文件/内置 · X 条规则）」会显示当前实际生效的那一份；仍是「内置」说明文件没被读到
（路径不对、JSON 解析失败或缺 `id`/`entries`），此时引擎会静默回退，不会让音色包不可用。

**1.5 和声听起来怪 / 想关掉**

和声默认开在副歌（`chorus_only`），三度下方、人声演唱。若某个和弦下听起来撞音，
可以在播放页「调音台与和弦」里把「副旋律 / 和声」切成关闭、六度或八度，或改上方、减音量——
分配逻辑是「调内三度 → 吸附当前和弦音」，遇到七和弦/转位时会有四度、五度的替代，
这是和弦音优先的正常结果，不是 bug。

**1.6 开启朗读韵律后 TTS 请求变多**

分句后会一行拆成 2–4 段分别合成，云端接口的调用次数随之增加（耗时与费用也会涨）。
逗号停顿设为 0 或直接关闭韵律开关即可回到「一行一次请求」。

**2. Gradle 报 Kotlin incremental cache 无法关闭（Windows）**

已在 `app/android/gradle.properties` 关闭增量编译：

```properties
kotlin.incremental=false
kotlin.compiler.execution.strategy=in-process
org.gradle.parallel=false
```

若仍失败，删除 `app/build` 与 `app/android/.gradle` 后重试。

**3. 插件提示 NDK 版本不一致**

`app/android/app/build.gradle.kts` 使用 `ndkVersion = "28.2.13676358"`，与当前插件要求一致；
如 SDK 中不存在，请在 Android Studio SDK Manager 安装对应 NDK。

**4. 生成时间较长**

编曲与 DSP 是纯 CPU 任务，3 分钟歌曲在低端机上可能需要 30 秒以上。
开启云端 TTS 后还会增加逐行网络请求时间；生成期间界面会显示分阶段进度文案，不会卡死。
分轨导出需要渲染 5 次，通常比生成整首歌更久。

**5. 云端写词 / TTS 失败**

检查接口地址、Key、模型名、音色与网络；写词失败会自动回退本地引擎，TTS 失败会保留本地人声。
部分网关要求 `https://.../v1` 前缀，请按服务商文档填写。

**6. 通知栏没有播放控制**

首次播放后 Android 13+ 会请求通知权限；请在系统设置中允许「声澜音乐」通知。
若使用深度定制系统，还需允许自启动/后台运行。

---

## 已知限制

- 本地人声有轻量 DSP、高保真 DSP、ONNX 推理与系统 TTS 四条路径；ONNX 运行时已内置，但**不附带任何第三方歌声权重**，
  需要自行把有权使用的量化 VITS/So-VITS/MeloTTS 权重放进音色包（格式见 `docs/voice-model-pack.md`）。
- ONNX 引擎按音素分块推理 + 交叉淡化拼接，长句不再整段伸缩，但块边界处极少数情况能听出轻微接缝；
  分块大小可用 `chunk_tokens` 调整（默认 96）。
- 系统 TTS 的音质与是否支持中文完全取决于手机装了什么语音包；部分定制系统不提供离线中文语音。
  系统 TTS 是「朗读」，不是「唱歌」，音高与时长对齐由引擎做时间伸缩承担。
- 两段式声码器链要求声码器模型的输入正好是 mel（`nt` 或 `tn` 布局），且 mel 通道数需与 `n_mels` 一致；
  布局猜错会在设置页「试加载」里报维度不匹配。
- x86_64 模拟器与 32 位 ARM 设备：v1.7.0 起 APK 只含 `arm64-v8a`（ORT 1.22.0 官方只发 arm64），
  这两类设备会直接装不上（`INSTALL_FAILED_NO_MATCHING_ABIS`）。真机 arm64 不受影响；
  要在模拟器里跑请用 arm64 系统镜像，或退回 v1.6.4（三 ABI 齐全，ORT 1.17.1）。
- 云端 TTS 与设备 TTS 的逐行音频都会被时间伸缩到旋律槽位内，极长/极短句可能有轻微拉伸痕迹。
- MIDI 导出为 SMF Type 1，鼓组使用 GM channel 10；未包含音色库/混响等插件状态，也不携带调音台参数。
- 导出的 5 组分轨使用本地高保真人声；TTS 人声请使用「导出 TTS 人声分轨」。
- 和弦编辑已支持拍内换和弦（`beat` 0–3），但同小节最多 4 个覆盖点，且不支持跨小节挂留和弦。
- 乐谱 PDF 是矢量 PDF（内嵌 `ShenglanScore` 子集字体，CIDFontType2 + Identity-H），
  不是位图；字形只覆盖常用谱面记号，超出子集的字符会留空。需要编辑请用导出的 MusicXML。
- Release 目前使用 debug 签名，正式发布前请配置自己的 keystore。
- 后台播放依赖 `audio_service`；部分系统需要手动允许通知与后台运行。

---

## 许可

示例代码用于学习与二次开发。第三方依赖遵循各自许可证：
Flutter (BSD-3)、Rust (MIT/Apache-2.0)、`rusty_mp3` (MIT)、`just_audio` (MIT)、
`audio_service` (MIT)、`audio_session` (MIT)、`share_plus` (BSD-3)。
