use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Deserialize)]
pub struct LyricRequest {
    #[serde(default)]
    pub topic: String,
    #[serde(default)]
    pub title: String,
    #[serde(default)]
    pub mood: String,
    #[serde(default)]
    pub style: String,
    #[serde(default)]
    pub keywords: Vec<String>,
    #[serde(default)]
    pub seed: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct LyricSection {
    pub name: String,
    pub kind: String,
    pub lines: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct LyricResult {
    pub title: String,
    pub sections: Vec<LyricSection>,
    pub full_text: String,
    pub rhyme: String,
    pub seed: u64,
    pub engine: String,
}

#[derive(Debug, Clone, Deserialize)]
pub struct ComposeRequest {
    #[serde(default)]
    pub title: String,
    #[serde(default)]
    pub lyrics: String,
    #[serde(default)]
    pub style: String,
    /// 与主曲风插值的次曲风；为空表示单曲风。
    #[serde(default)]
    pub secondary_style: String,
    /// 次曲风权重 0..1。
    #[serde(default)]
    pub style_mix: f32,
    #[serde(default)]
    pub mood: String,
    #[serde(default)]
    pub key: String,
    #[serde(default = "default_bpm")]
    pub bpm: u32,
    #[serde(default)]
    pub seed: u64,
    #[serde(default)]
    pub output_dir: String,
    #[serde(default = "default_true")]
    pub vocal: bool,
    /// 人声引擎：synth（Formant）/ hifi（高保真本地，可加载音色包）/
    /// tts（云端 TTS 混音，旋律仅保留轻声引导）/ off。
    #[serde(default = "default_vocal_engine")]
    pub vocal_engine: String,
    /// 调音台参数：轨道音量、混响/延迟发送、总线增益与立体声宽度。
    #[serde(default)]
    pub mix: MixSettings,
    /// 逐小节覆盖自动生成的和弦，例如 `{bar: 4, name: "Am7"}`。
    #[serde(default)]
    pub chord_edits: Vec<ChordEdit>,
    /// 谱面拖拽改音高：按 `start_beat` 覆盖旋律音（容差 0.05 拍）。
    #[serde(default)]
    pub melody_edits: Vec<MelodyEdit>,
    /// 本地歌声模型包目录（绝对路径）或 `voice_models` 下的包名；为空表示内置音色。
    #[serde(default)]
    pub voice_model: String,
    /// `voice_models` 根目录，Dart 侧传入应用文档目录下的路径。
    #[serde(default)]
    pub voice_models_dir: String,
    /// SoulX 扩散步数覆盖（0 = 用音色包/默认值；移动端建议 8–16）。
    #[serde(default)]
    pub voice_diff_steps: u32,
    /// 多声部：按和弦给主旋律自动配和声。
    #[serde(default)]
    pub harmony: HarmonySettings,
}

/// 多声部参数。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct HarmonySettings {
    /// `off` 关闭 / `third` 三度叠置（默认）/ `sixth` 六度 / `octave` 八度齐唱。
    #[serde(default = "default_harmony_mode")]
    pub mode: String,
    /// 和声声部在旋律下方（`below`，默认）还是上方（`above`）。
    #[serde(default = "default_harmony_direction")]
    pub direction: String,
    /// 只在副歌加入（默认开启，和声用于推副歌的力度）。
    #[serde(default = "default_true")]
    pub chorus_only: bool,
    /// 和声声部音量（相对主旋律）。
    #[serde(default = "default_harmony_gain")]
    pub gain: f32,
    /// `voice` 用同一个人声引擎演唱（同音节）/ `instrument` 交给 lead 音色。
    #[serde(default = "default_harmony_engine")]
    pub engine: String,
    /// 声部数 1..4（三度模式 = 三度 / 五度 / 八度 / 十度 叠置）。
    #[serde(default = "default_harmony_voices")]
    pub voices: u32,
    /// 经过音：两个相距三度的和声长音之间插入级进经过音。
    #[serde(default)]
    pub passing: bool,
    /// 延留音：换和弦时先保持上一颗和声音，再下行解决到新和弦音。
    #[serde(default)]
    pub suspension: bool,
    /// 和声节奏：`melody` 跟旋律（默认）/ `chord` 跟随和弦变化切分换音。
    #[serde(default)]
    pub rhythm: String,
}

fn default_harmony_mode() -> String {
    "third".to_string()
}

fn default_harmony_direction() -> String {
    "below".to_string()
}

fn default_harmony_gain() -> f32 {
    0.55
}

fn default_harmony_engine() -> String {
    "voice".to_string()
}

fn default_harmony_voices() -> u32 {
    1
}

impl Default for HarmonySettings {
    fn default() -> Self {
        Self {
            mode: default_harmony_mode(),
            direction: default_harmony_direction(),
            chorus_only: true,
            gain: default_harmony_gain(),
            engine: default_harmony_engine(),
            voices: default_harmony_voices(),
            passing: false,
            suspension: false,
            rhythm: String::new(),
        }
    }
}

impl HarmonySettings {
    /// 归一化：只接受已知模式，音量与声部数夹到安全范围。
    pub fn sanitized(&self) -> Self {
        let mode = match self.mode.trim().to_lowercase().as_str() {
            "off" | "none" | "0" => "off",
            "sixth" | "6th" | "sixths" => "sixth",
            "octave" | "8ve" | "unison" => "octave",
            _ => "third",
        }
        .to_string();
        let direction = match self.direction.trim().to_lowercase().as_str() {
            "above" | "up" | "high" => "above",
            _ => "below",
        }
        .to_string();
        let engine = match self.engine.trim().to_lowercase().as_str() {
            "instrument" | "lead" | "synth" => "instrument",
            _ => "voice",
        }
        .to_string();
        let rhythm = match self.rhythm.trim().to_lowercase().as_str() {
            "chord" | "chords" | "syncopate" => "chord",
            _ => "melody",
        }
        .to_string();
        Self {
            mode,
            direction,
            chorus_only: self.chorus_only,
            gain: if self.gain.is_finite() {
                self.gain.clamp(0.0, 1.5)
            } else {
                default_harmony_gain()
            },
            engine,
            voices: self.voices.clamp(1, 4),
            passing: self.passing,
            suspension: self.suspension,
            rhythm,
        }
    }

    pub fn enabled(&self) -> bool {
        !self.mode.trim().is_empty() && self.mode.trim().to_lowercase() != "off"
    }
}

impl Default for ComposeRequest {
    fn default() -> Self {
        Self {
            title: String::new(),
            lyrics: String::new(),
            style: String::new(),
            secondary_style: String::new(),
            style_mix: 0.0,
            mood: String::new(),
            key: String::new(),
            bpm: default_bpm(),
            seed: 0,
            output_dir: String::new(),
            vocal: true,
            vocal_engine: default_vocal_engine(),
            mix: MixSettings::default(),
            chord_edits: Vec::new(),
            melody_edits: Vec::new(),
            voice_model: String::new(),
            voice_models_dir: String::new(),
            voice_diff_steps: 0,
            harmony: HarmonySettings::default(),
        }
    }
}

fn default_vocal_engine() -> String {
    "synth".to_string()
}

fn one_f32() -> f32 {
    1.0
}

/// 工程级调音台参数。所有字段默认 1.0（不改变原有渲染结果）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MixSettings {
    #[serde(default = "one_f32")]
    pub drums: f32,
    #[serde(default = "one_f32")]
    pub bass: f32,
    #[serde(default = "one_f32")]
    pub chords: f32,
    #[serde(default = "one_f32")]
    pub lead: f32,
    #[serde(default = "one_f32")]
    pub vocal: f32,
    /// 混响发送量倍数（0 表示关闭）。
    #[serde(default = "one_f32")]
    pub reverb_send: f32,
    /// 延迟发送量倍数（0 表示关闭）。
    #[serde(default = "one_f32")]
    pub delay_send: f32,
    /// 总线增益（归一化之后应用，可做整体音量微调）。
    #[serde(default = "one_f32")]
    pub master_gain: f32,
    /// 立体声宽度，1.0 为原始宽度。
    #[serde(default = "one_f32")]
    pub width: f32,
}

impl Default for MixSettings {
    fn default() -> Self {
        Self {
            drums: 1.0,
            bass: 1.0,
            chords: 1.0,
            lead: 1.0,
            vocal: 1.0,
            reverb_send: 1.0,
            delay_send: 1.0,
            master_gain: 1.0,
            width: 1.0,
        }
    }
}

impl MixSettings {
    /// 对外部输入做范围收敛，避免超大增益把总线推到硬削波。
    pub fn sanitized(&self) -> Self {
        Self {
            drums: self.drums.clamp(0.0, 2.0),
            bass: self.bass.clamp(0.0, 2.0),
            chords: self.chords.clamp(0.0, 2.0),
            lead: self.lead.clamp(0.0, 2.0),
            vocal: self.vocal.clamp(0.0, 2.0),
            reverb_send: self.reverb_send.clamp(0.0, 2.0),
            delay_send: self.delay_send.clamp(0.0, 2.0),
            master_gain: self.master_gain.clamp(0.0, 2.0),
            width: self.width.clamp(0.0, 1.8),
        }
    }
}

/// 逐小节和弦覆盖。`bar` 从 0 开始，包含前奏；`name` 形如 `C`、`Am7`、`Fmaj7`、`G/B`。
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct ChordEdit {
    pub bar: u32,
    /// 相对小节起点的偏移（拍）。0 表示整小节；>0 时原和弦在该拍被切分。
    #[serde(default)]
    pub beat: f64,
    pub name: String,
}

/// 谱面拖拽改音高：把 `start_beat` 处的旋律音改成 `midi`。
///
/// `start_beat` 以拍为单位（从歌曲开头算，包含前奏），匹配容差 0.05 拍 ——
/// 与生成/渲染流程里的小数舍入一致，拖拽侧只需要把原音符的 `start_beat` 原样传回。
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct MelodyEdit {
    pub start_beat: f64,
    pub midi: i32,
}

fn default_bpm() -> u32 {
    92
}

fn default_true() -> bool {
    true
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ChordEvent {
    pub name: String,
    pub degree: String,
    pub start: f64,
    pub end: f64,
    pub bar: u32,
    pub section: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct NoteEvent {
    pub midi: u8,
    pub start: f64,
    pub end: f64,
    pub syllable: String,
    pub section: String,
    pub velocity: f32,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SectionInfo {
    pub name: String,
    pub kind: String,
    pub start: f64,
    pub end: f64,
    pub bars: u32,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct LineTiming {
    pub text: String,
    pub start: f64,
    pub end: f64,
    pub section: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ComposeResult {
    pub path: String,
    pub file_name: String,
    pub title: String,
    pub style: String,
    pub secondary_style: String,
    pub style_mix: f32,
    pub mood: String,
    pub key: String,
    pub bpm: u32,
    pub seed: u64,
    pub duration_secs: f64,
    pub sample_rate: u32,
    pub bitrate_kbps: u32,
    pub size_bytes: u64,
    pub chords: Vec<ChordEvent>,
    pub sections: Vec<SectionInfo>,
    pub melody: Vec<NoteEvent>,
    pub timeline: Vec<LineTiming>,
    pub waveform: Vec<f32>,
    pub lyrics: String,
    pub engine: String,
    pub vocal_engine: String,
    pub mix: MixSettings,
    pub chord_edits: Vec<ChordEdit>,
    pub voice_model: String,
    /// 人声引擎实际状态（ONNX 句子数 / 回退原因）。
    #[serde(default)]
    pub voice_status: String,
    /// 自动分配出来的和声声部（与 melody 结构相同，可单独画谱/导出）。
    #[serde(default)]
    pub harmony: Vec<NoteEvent>,
    /// 生效的和声设置。
    #[serde(default)]
    pub harmony_settings: HarmonySettings,
    /// 和声渲染状态（声部数 / 引擎 / 回退说明）。
    #[serde(default)]
    pub harmony_status: String,
}
