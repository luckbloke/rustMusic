# 本地歌声模型 / 音色包格式

声澜的本地人声有三条路径：

| 引擎 | 说明 | 是否需要模型 |
| --- | --- | --- |
| `synth` | 轻量 Formant 合成，速度最快 | 否 |
| `hifi` | 声门脉冲 + 四组共振峰 + 气声/颤音/双声部 | 可选音色包（DSP 参数） |
| `onnx` | 量化 VITS / So-VITS / MeloTTS 权重，ONNX Runtime 推理 | 必需 |

音色包有三种用法：

1. **纯参数包**：只有 `model.json`，覆盖 `hifi` 引擎的音色参数，几 KB 就能分发；
2. **ONNX 包**：`model.json` 里带 `onnx` 段 + 一个 `model.onnx` 权重，走神经网络推理；
3. **免配置 MeloTTS 包**：直接把 MeloTTS 导出的目录（`model.onnx` + `tokens.txt`）整个拷进
   `voice_models/`，引擎会自动识别出前端类型、采样率与 MIT 授权，不需要手写 `model.json`。

同一个包里两者可以共存：设置了 `onnx` 段但权重缺失 / 校验失败 / 授权不合规时，
引擎会自动退回 `hifi` DSP，用 `model.json` 的音色参数继续发声。

## 目录结构

```
<应用文档目录>/
└─ voice_models/
   ├─ warm-female/
   │  ├─ model.json      # 必需：音色参数 +（可选）onnx 段
   │  └─ model.onnx      # onnx 包必需：量化后的歌声权重
   ├─ melotts-zh/        # 免配置：原样拷贝 MeloTTS 导出目录
   │  ├─ model.onnx
   │  ├─ tokens.txt      # 符号表（引擎据此建符号 id 映射）
   │  └─ lexicon.txt …    # 其余文件引擎不读，可以一起放着
   └─ soft-male/
      └─ model.json
```

- 每个子目录是一个音色包，设置页会扫描并显示名称、权重大小、授权与就绪状态。
- 选中后，绝对路径会写入工程文件 `request.voice_model`；换设备后找不到包会自动回退内置音色。
- 目录位于 Android 的应用私有文档目录，可通过“设置 → 本地歌声模型”查看完整路径。

## model.json（DSP 参数）

所有字段可选，缺省值见括号。

| 字段 | 类型 | 默认 | 范围 | 作用 |
| --- | --- | --- | --- | --- |
| `name` | string | 目录名 | – | 展示名称 |
| `formant_scale` | number | 1.0 | 0.78–1.3 | 共振峰整体缩放，>1 更明亮/年轻，<1 更厚 |
| `brightness` | number | 1.0 | 0.35–2.0 | 第三/第四共振峰与歌手共振峰增益 |
| `breath` | number | 0.035 | 0–0.16 | 气声量 |
| `vibrato_rate` | number | 5.4 | 3.5–8.0 | 颤音速率（Hz） |
| `vibrato_depth` | number | 0.3 | 0–0.8 | 颤音深度（半音） |
| `chest` | number | 0.45 | 0–1.0 | 低八度胸腔共鸣 |
| `rasp` | number | 0.04 | 0–0.7 | 沙哑/粗糙度 |
| `double` | number | 0.28 | 0–1.0 | 双声部叠加与立体声宽度 |
| `license` | string | 空 | – | 授权标识（见白名单） |
| `description` | string | 空 | – | 一句话描述（仅展示） |

## model.json（onnx 段）

```json
{
  "name": "示例量化歌声",
  "license": "CC-BY-4.0",
  "onnx": {
    "model_file": "model.onnx",
    "sample_rate": 44100,
    "weights_sha256": "3f2a…（可留空表示不校验）",
    "license": "CC-BY-4.0",
    "license_url": "https://example.com/license",
    "attribution": "示例项目 / 作者",
    "symbols": ["_pad", "a", "ai", "an", "…"],
    "pinyin_overrides": { "长": "chang2", "行": "xing2" },
    "inputs": [
      { "name": "x", "kind": "phoneme_ids" },
      { "name": "x_lengths", "kind": "length" },
      { "name": "tone", "kind": "tone" },
      { "name": "f0", "kind": "f0" },
      { "name": "sid", "kind": "sid", "speaker": 0 },
      { "name": "noise_scale", "kind": "noise_scale", "value": 0.667 }
    ],
    "output": "wav"
  }
}
```

| 字段 | 默认 | 作用 |
| --- | --- | --- |
| `model_file` | `model.onnx` | 权重文件名（相对包目录） |
| `sample_rate` | 44100 | 模型输出采样率；与引擎采样率不同则自动线性重采样 |
| `runtime` | 空 | 额外的 ORT 动态库路径；留空用随包自带的 `libonnxruntime.so` |
| `symbols` | 空 | 自定义符号表；留空用内置拼音符号表 |
| `pinyin_overrides` | 空 | 多音字覆盖，`汉字 → 带声调拼音`（TONE3，`ü` 写作 `v`） |
| `inputs` | 空 | 输入口映射；留空等价于 `x`(phoneme_ids) + `x_lengths`(length) |
| `output` | 空 | 输出张量名；留空取第一个输出 |
| `weights_sha256` | 空 | 权重 SHA256（小写十六进制），留空表示不校验 |
| `license` | 空 | 授权标识，**必填**，须在白名单内 |
| `license_url` / `attribution` | 空 | 授权链接 / 署名，会显示在设置页 |
| `n_mels` / `n_fft` / `hop` | 80 / 1024 / 256 | 声学前端参数，`mel` 输出模型与声码器要用 |
| `frontend` | 空 | 文本前端：`""` 通用拼音 / `"melo"` MeloTTS（声母·韵母 + 独立 `tones`） |
| `tokens_file` | 空 | 符号表文件名（默认尝试 `tokens.txt`，每行 `符号 id`） |
| `add_blank` | false | 音素之间插空白音素（MeloTTS `add_blank=1` 的导出必须开） |
| `blank_id` | 0 | 空白音素 id |
| `speaker` | 0 | 说话人 id（多说话人模型） |
| `noise_scale` / `noise_scale_w` | 0.667 / 0.8 | MeloTTS 的随机性参数 |
| `length_scale` | 0 | >0 时固定语速；0 表示按目标时长自动估算并交由 OLA 微调 |
| `pitch_follow` | false | 让合成音跟随旋律音高（重采样升降调，共振峰会一起移动） |
| `chunk_tokens` | 0 | 长句分块推理的音素上限，0 表示 96 |
| `vocoder_file` | 空 | 两段式模型的声码器权重（与主模型同目录），主模型输出 mel 时自动串起来 |
| `vocoder_input` | 空 | 声码器输入名，默认 `mel` |
| `vocoder_layout` | 空 | mel 布局：`nt` = `[1, n_mels, T]`（默认），`tn` = `[1, T, n_mels]` |

### 输入口 `kind` 取值

| kind | 形状 | 内容 |
| --- | --- | --- |
| `phoneme_ids` / `ids` | `[1, T]` i64 | 拼音音素 → 符号表 id |
| `length` / `lengths` | `[1]` i64 | 音素个数 |
| `tone` / `tones` | `[1, T]` i64 | 每个音素的声调（1–5） |
| `midi` / `pitch` | `[1, T]` i64 | 每个音素所属音符的音高 |
| `f0` | `[1, T]` f32 | 由 midi 换算的基频（Hz） |
| `sid` / `speaker` | `[1]` i64 | 歌手 id（取 `speaker`） |
| `noise_scale` / `noise_scale_w` | `[1]` f32 | 常量（取 `value`） |
| `length_scale` | `[1]` f32 | 语速（自动估算或取 `length_scale` 字段） |
| `mel` | `[1, n_mels, T]` f32 | 需要源音频的转换类模型；作为**输入**时不支持 |

两段式模型（`text → mel` 再 `mel → 波形`）不需要把声码器写成输入口：主模型输出维度是
`[1, n_mels, T]` 且声明了 `vocoder_file`，引擎会自动再跑一次声码器会话。

## 授权白名单

`license` 必须是白名单里的某一项（大小写不敏感），否则拒绝加载。白名单来自一份**可更新的
授权清单**：内置表（`native/src/license_list.rs`）提供 13 条常见授权，同时支持外部清单文件。

| 授权 | 允许商用 |
| --- | --- |
| `MIT` / `Apache-2.0` / `BSD-2-Clause` / `BSD-3-Clause` / `MPL-2.0` / `Unlicense` / `CC0-1.0` | 是 |
| `CC-BY-4.0` / `CC-BY-SA-4.0` | 是（需署名） |
| `LGPL-3.0` / `GPL-3.0` | 是（注意传染性） |
| `CC-BY-NC-4.0` / `CC-BY-NC-SA-4.0` | 否 |

未知授权一律不加载 —— 避免把来路不明的权重打进分发包。

### 外置清单 `license_list.json`

放到 `<应用文档目录>/voice_models/` 下（或直接放进某个音色包目录，包内优先）即可生效，
无需重新发版。查找顺序：`<包目录>/license_list.json` → `<voice_models>/license_list.json`
→ 内置表。文件缺失、JSON 损坏或必填字段不全会**静默回退内置表**，不会导致引擎不可用。

```json
{
  "version": 2,
  "updated": "2027-03-01",
  "source": "shenglan-official",
  "entries": [
    {
      "id": "cc-by-nc-4.0",
      "label": "CC-BY-NC-4.0",
      "allows_commercial": false,
      "url": "https://creativecommons.org/licenses/by-nc/4.0/",
      "aliases": ["cc-by-nc-4.0", "cc by-nc 4.0", "cc-by-nc"]
    }
  ]
}
```

- `entries` 是**完整替换**内置表，不是增量合并 —— 想保留默认项请自行抄一份再改。
- 匹配规则：先精确匹配别名，再取「被包含的最长别名」。这样 `lgpl-3.0` 不会被 `gpl-3.0`
  抢先匹配（旧实现按数组顺序扫，顺序写错就会误判）。
- 设置页在音色包卡片里显示「授权清单 v1（内置）」或「授权清单 v2（文件）」，并在每个音色包的
  状态里标出这条授权命中的清单版本，方便排查「为什么更新了清单还不生效」。
- 判定只用清单里的 `allows_commercial`，`label` / `url` 仅用于展示；`license_url` 以清单命中的
  规范 SPDX 链接优先，未命中时回落到音色包自己声明的链接。


## 加载、校验与回退

1. Dart 侧把 `voice_models_dir` 与 `voice_model` 传入 `mn_compose`；
2. Rust `voice::resolve_timbre` 先试绝对路径，再试 `models_dir/<name>`，读取 `model.json`
   并把 DSP 字段 clamp 到上表范围；
3. `voice::check_model` 依次检查：权重存在 → SHA256 → 授权清单 → ORT 是否可用 →
   输入口映射是否可构造，得到 `ModelReadiness`；
4. 设置页通过 `mn_voice_models` 拿到每个包的就绪状态与原因，可用「试加载」调用
   `mn_onnx_probe` 真正建一次 ORT 会话；
5. 渲染时 `render_onnx_phrase` 逐句推理：拼音音素化 → 组张量 → 会话（按权重路径缓存）
   → 输出波形（若是 mel 再跑声码器）→ 重采样 → 去首尾静音 → OLA 对齐到目标时长 → 电平归一；
   超过 `chunk_tokens` 个音素的长句会在音节边界分块推理，再用 15 ms 交叉淡化拼接；
6. 任一环节失败都回退 `hifi` DSP，并在 `ComposeResult.voice_status` 里说明原因，
   界面显示「已回退高保真」。

## ONNX Runtime 从哪来

- APK 内置 `libonnxruntime.so`（arm64-v8a / armeabi-v7a，取自 `onnxruntime-android:1.17.1`），
  运行到需要推理时才 `dlopen`；没有 ORT 的机型（例如 x86_64 模拟器镜像）只是退化为 DSP，
  不影响启动。
- 版本固定 1.17.1：`native/third_party/onnxruntime_c_api.h` 里的 `OrtApi` 表按该版本的
  字段序号解析，换版本需要重新核对序号。
- 交叉编译无需链接 ORT：`onnx.rs` 只用 `dlopen`/`dlsym` 拿函数指针，因此产物不依赖
  ORT 的导入符号。

## 用最小模型验证链路

仓库自带一个 672 字节的测试包 `native/testdata/pack/`（MIT，用 `make_tiny_model.py` 生成）：
输入音素 id 与音高，输出 1 秒 440 Hz 正弦，幅度随音素 id 变化。把它整个目录拷进
`<应用文档目录>/voice_models/` 后，设置页会显示「测试正弦歌声 · ONNX」并可点「试加载」，
用来确认「ORT 打包 → 权重校验 → 会话创建 → 推理 → 混音」这条链路在真机上通了。

它发出的**不是歌声**，只是一个可听的正弦，验证完建议删除。

仓库还带一个两段式玩具模型 `native/testdata/chain/`（4 通道 mel + 声码器），用来验证
「主模型 → 声码器」的会话串联与 mel 布局转换，同样不发声。

## 用 MeloTTS 得到真实人声

MeloTTS（MIT）导出成 ONNX 后就是上面第 3 种包：`model.onnx` + `tokens.txt`。把整个目录
拷进 `voice_models/`，设置页会显示「MeloTTS 歌声 · ONNX · 可加载」，选中即可。

- 采样率从模型元数据里读（MeloTTS 中文模型通常是 44.1 kHz）；
- 文本前端按模型自带的 `lexicon.txt` 校准：`zh/ch/sh/r` 后的 i 写作 `ir`、`z/c/s` 后写作
  `i0`、零声母补 `AA`/`OO`/`EE`、`j/q/x/y` 后的 `u` 写作 `v`；
- 声调走独立的 `tones` 张量（1–5），这也是它听起来像说话而不是念拼音的原因；
- 逐句推理后再按音符时长伸缩，因此是「真人音色 + 旋律节奏」，不是严格意义的歌唱共振峰建模。

**性能参考**（8 GB / 4 线程 x86 桌面，2.4 秒音频）：首次约 3 秒（含建会话），
之后约 1.3 秒，即 1.8× 实时。手机 arm64 上大致慢 2–3 倍，30 秒的人声段落需要 40–90 秒，
建议在「设置 → 真人语音 TTS」里改用语设备语音，或只在短句上使用。

## 已评估但未采用的歌声模型

### Chiaki（DiffSinger 声库）—— 不交付

- **来源**：`hf-mirror.com/chiakic/chiaki-diffsinger` 的 `Chiaki.zip`；授权
  `chiaki-voicebank-terms`（可商用、可嵌入，需署名 “Vocal: Chiaki”）。
- **结构**：`acoustic.onnx`（`tokens / languages / durations / f0 / tension / breathiness /
  gender / velocity / spk_embed / depth / steps` → `mel[1, T, 128]`）+
  `dsvocoder/chiaki_vocoder_2026.11.1.onnx`（`mel + f0` → 512 samples/frame）。
- **参数**：44.1 kHz、hop 512、128 mel、fmin 40 / fmax 16000、`mel_base=e`、
  `mel_scale=slaney`、`max_depth=0.3`。f0 输入单位是 **Hz**：官方 `fastspeech2.py` 内部做
  `(1 + f0 / 700).log()`，ONNX 里的 `/700`、`+1` 常量已逐项核对。
- **结论：该声库导出的 `acoustic.onnx` 不可用**。tokens 能生效（`SP` → -11.51 静音，
  元音/擦音有差异），但输出 log-mel 几乎没有谐波结构：谐波得分 ≈ 0.03
  （真实人声 0.068–0.14）。f0 按 Hz / mel / log / 0 输入结果几乎一致；加 SP 前后缀、
  调 depth/steps（0–1 / 1–50）、整体电平均移、per-bin 校准都无法恢复音符基频。
- **交叉验证**：把同一份 `dsvocoder` 喂入真实人声的 log-mel + pyin f0，输出能得到正常音高
  （约 210 Hz，FFT 主峰与 ACF 一致）；喂入 `acoustic.onnx` 的输出则被 86.13 Hz 帧率伪影主导。
  说明 vocoder 本身可用，缺陷在 acoustic 模型的 mel 输出。
- **处理**：不打包、不宣传；`onnx` 音色包槽位保留，等可用的歌声权重再接入。

### 其他候选

- `LogiAI10/diffsinger-mobile-onnx`：输出几乎不随音素变化，已排除。
- `PillowTa1k/DiffSinger` OpenCpop：需自行导出 ONNX，且训练数据非商用。

### SoulX-Singer / SXSEditor —— 可行，但不是「一个 ONNX 包」

SXSEditor 是 MIT 协议的桌面应用（Electron），把 SoulX-Singer 导出成 **9 个 ONNX
模型**跑在 ONNX Runtime 上；原始权重是 Apache-2.0。它和 Chiaki 那种「一个 acoustic
+ 一个 vocoder」的声库不同，是一条完整管线：

| 环节 | 内容 | 移动端代价 |
| --- | --- | --- |
| 模型体积 | FP16 ≈ 1.5 GB（diff_step 846 MB + vocoder 495 MB），INT8 ≈ 1 GB | 必须按需下载，不能进 APK |
| 文本前端 | `phone_set.json` 3033 项（zh 1201 / en 70 / yue 1529 / jp 33）、拼音带调、英文 CMUdict 12.6 万词、时长统计 3.9 MB | 需要 Rust 重新实现映射，不能直接复用 MeloTTS 音素集 |
| 声学 | 4 个嵌入 + preflow(ConvNeXtV2) + cond_emb + flow-matching 扩散 | 默认 32 步 × CFG 2 分支 = 64 次前向 |
| 声码器 | Vocos，24 kHz → 48 kHz | 分块推理，单块 1024 帧 |
| 音色 | **零样本**：需要 30 秒纯人声参考 + F0/MIDI/歌词，构建 `.sxssinger` 档案 | 应用目前没有参考音频导入与 F0 提取链路 |

关键结论：

- **技术上可以集成**，现有 `onnx.rs` 的多会话/动态形状能力够用，音色包目录也能承载；
  但需要把 ORT 从当前的 **1.17.1 升到 ≥ 1.18**（模型是 opset 20），并只保留 arm64。
- **算力未验证**：桌面端靠 DirectML，手机只有 CPU EP；64 次 846 MB 模型前向，
  30 秒人声可能需要数分钟到数十分钟，必须先做 INT8 基准测试再决定是否值得。
- **日语要打折**：SXSEditor 的日语是 fp16 LoRA 实验路径，基础模型主要是
  中文 / 英文 / 粤语；「中英日三语」目前不能当作稳定卖点。
- **授权**：SoulX-Singer 权重 Apache-2.0、SXSEditor MIT；ModelScope 上第三方
  导出的 ONNX 仓库需单独确认授权与署名要求，不能只看上层项目。
- **更稳的替代路径**：先用 SXSEditor 在桌面渲染人声分轨，再把 WAV 导入声澜当
  「人声分轨」混音；等 INT8 真机 RTF 达标后，再做端内集成。

当前默认仍是 `hifi` 本地高保真歌声；`synth` 为最快回退。设备语音不可用时，
创作页会在合成前自动回退到 `hifi` 并给出提示，不会留下只有引导音量的半成品。

## 授权提醒

只分发你有权使用的模型与音色。仓库不附带任何第三方歌声权重；`model.json` 参数由项目
自行调校，采用 CC0/CC-BY 等宽松授权时请在包内注明。
