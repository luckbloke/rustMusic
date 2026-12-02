//! **SoulX-Singer 歌声合成**（9 张 ONNX 图，Apache-2.0 权重）。
//!
//! 契约与 SXSEditor `src/inference/pipeline/` 一致：24 kHz / hop 480 / 128 mel /
//! 512 embed / 1024 cond / 361 个 F0 bin，Euler flow-matching + CFG 双分支，
//! 默认 32 步（移动端可用 8–16 步换速度）。
//!
//! 与 `heshengtao/ai-daw` 的 Rust 实现同源，但这里：
//! - 使用项目自带的 `crate::onnx` 动态加载器（不引入 `ort` crate）；
//! - 自动读取模型的输入类型/形状：INT8 仓库的编码器是 **静态 2048**，
//!   需要补齐后切片；FP16 仓库是动态形状，按真实长度喂；
//! - 支持 f16 / f32 / bool 张量，兼容 legacy 与 QDIT 两种 `diff_step` 签名。
//!
//! 模型不随 APK 分发，首次使用由 Flutter 侧下载到 `voice_models/soulx-singer-int8/`。

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, OnceLock};

use crate::onnx::{self, DTYPE_F16, Session, Tensor};

use serde::Serialize;

pub const DIR: &str = "soulx-singer-int8";
pub const SAMPLE_RATE: f64 = 24_000.0;
pub const HOP: usize = 480;
pub const MEL_DIM: usize = 128;
pub const COND_DIM: usize = 1024;
pub const EMBED_DIM: usize = 512;
pub const F0_BIN: usize = 361;
pub const F0_MIN: f32 = 32.703_197;
pub const FRAME_RATE: f64 = 50.0;
pub const VOC_CHUNK: usize = 1024;
pub const VOC_OVERLAP: usize = 32;
pub const PROMPT_MAX_FRAMES: usize = 500;
pub const DEFAULT_STEPS: u32 = 32;
pub const MOBILE_STEPS: u32 = 10;
pub const CFG_STRENGTH: f32 = 3.0;
pub const CFG_RESCALE: f32 = 0.7;
pub const MAX_SEGMENT_FRAMES: usize = 1000;

/// 9 个必需图 + 外部权重。
pub const FILES: &[&str] = &[
    "note_text_encoder.onnx",
    "note_text_encoder.onnx.data",
    "note_pitch_encoder.onnx",
    "note_pitch_encoder.onnx.data",
    "note_type_encoder.onnx",
    "note_type_encoder.onnx.data",
    "f0_encoder.onnx",
    "f0_encoder.onnx.data",
    "preflow.onnx",
    "preflow.onnx.data",
    "cond_emb.onnx",
    "cond_emb.onnx.data",
    "mel_transform.onnx",
    "mel_transform.onnx.data",
    "diff_step_dml.onnx",
    "vocoder_dml.onnx",
];

/// 一个待唱音符（时间单位是拍）。
#[derive(Debug, Clone, PartialEq)]
pub struct PhraseNote {
    pub start_beat: f64,
    pub dur_beats: f64,
    pub midi: i32,
    /// 汉字、`la`、`<SP>`（休止）、`<AP>`（换气）；空 = 休止。
    pub syllable: String,
    pub slur: bool,
}

impl PhraseNote {
    pub fn is_rest(&self) -> bool {
        if self.syllable == "<AP>" {
            return false;
        }
        if self.midi <= 0 {
            return true;
        }
        if self.slur {
            return false;
        }
        matches!(self.syllable.as_str(), "" | "<SP>")
    }
}

// ---------------------------------------------------------------------------
// 文本前端：3033 音素表 + 汉字→带调拼音
// ---------------------------------------------------------------------------

const PHONE_SET: &str = include_str!("../assets/phone_set.txt");
const PINYIN_MAP: &str = include_str!("../assets/zh_pinyin_map.tsv");

fn phone_table() -> &'static (Vec<&'static str>, HashMap<&'static str, u16>) {
    static TABLE: OnceLock<(Vec<&'static str>, HashMap<&'static str, u16>)> = OnceLock::new();
    TABLE.get_or_init(|| {
        let names: Vec<&'static str> = PHONE_SET.lines().collect();
        let mut index = HashMap::with_capacity(names.len());
        for (id, name) in names.iter().enumerate() {
            index.insert(*name, id as u16);
        }
        (names, index)
    })
}

pub fn phone_id(name: &str) -> u16 {
    let (_, index) = phone_table();
    index.get(name).copied().unwrap_or(0)
}

fn phone_name(id: u16) -> &'static str {
    let (names, _) = phone_table();
    names.get(id as usize).copied().unwrap_or("<UNK>")
}

fn pinyin() -> &'static HashMap<char, &'static str> {
    static MAP: OnceLock<HashMap<char, &'static str>> = OnceLock::new();
    MAP.get_or_init(|| {
        let mut map = HashMap::with_capacity(21_000);
        for line in PINYIN_MAP.lines() {
            if let Some((ch, syl)) = line.split_once('\t') {
                if let Some(c) = ch.chars().next() {
                    if !syl.is_empty() {
                        map.insert(c, syl);
                    }
                }
            }
        }
        map
    })
}

pub fn is_han(c: char) -> bool {
    matches!(c as u32, 0x4E00..=0x9FFF | 0x3400..=0x4DBF)
}

/// 汉字 + 可选声调 → 音素 id。
fn char_phone(c: char, tone: Option<char>) -> u16 {
    let Some(syl) = pinyin().get(&c).copied() else {
        return phone_id("<UNK>");
    };
    let base = syl.trim_end_matches(|ch: char| ch.is_ascii_digit());
    let tone = tone
        .filter(|t| ('1'..='5').contains(t))
        .or_else(|| syl.chars().last().filter(|t| t.is_ascii_digit()))
        .unwrap_or('5');
    let mut candidates = Vec::with_capacity(7);
    candidates.push(format!("zh_{base}{tone}"));
    if base.contains('v') {
        candidates.push(format!("zh_{}{tone}", base.replace('v', "u")));
    }
    for t in ['4', '1', '2', '3', '5'] {
        if t == tone {
            continue;
        }
        candidates.push(format!("zh_{base}{t}"));
        if base.contains('v') {
            candidates.push(format!("zh_{}{t}", base.replace('v', "u")));
        }
    }
    for cand in &candidates {
        let id = phone_id(cand);
        if phone_name(id) == cand.as_str() {
            return id;
        }
    }
    phone_id("<UNK>")
}

fn note_phones(note: &PhraseNote) -> Vec<u16> {
    if note.syllable == "<AP>" {
        return vec![phone_id("<AP>")];
    }
    if note.is_rest() {
        return vec![phone_id("<SP>")];
    }
    if let Some(c) = note.syllable.chars().find(|c| is_han(*c)) {
        return vec![char_phone(c, None)];
    }
    // 英文/其他：词表里有 `la`，退化为一个可唱音节。
    let id = phone_id("zh_la1");
    vec![if phone_name(id) == "zh_la1" {
        id
    } else {
        phone_id("<UNK>")
    }]
}

// ---------------------------------------------------------------------------
// 序列：token / pitch / type / F0 / mel2token
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, Default)]
pub struct Sequence {
    pub tokens: Vec<i64>,
    pub pitches: Vec<i64>,
    pub types: Vec<i64>,
    pub f0_ids: Vec<i64>,
    pub mel2token: Vec<i64>,
    pub frames: usize,
}

fn fill_gaps(notes: &[PhraseNote]) -> Vec<PhraseNote> {
    let mut sorted = notes.to_vec();
    sorted.sort_by(|a, b| {
        a.start_beat
            .partial_cmp(&b.start_beat)
            .unwrap_or(std::cmp::Ordering::Equal)
    });
    let Some(first) = sorted.first().cloned() else {
        return Vec::new();
    };
    let mut out = Vec::with_capacity(sorted.len() + 4);
    let mut cursor = first.start_beat + first.dur_beats;
    out.push(first);
    for note in sorted.into_iter().skip(1) {
        if note.start_beat - cursor > 0.01 {
            out.push(PhraseNote {
                start_beat: cursor,
                dur_beats: note.start_beat - cursor,
                midi: 0,
                syllable: String::new(),
                slur: false,
            });
        }
        cursor = cursor.max(note.start_beat + note.dur_beats);
        out.push(note);
    }
    out
}

fn allocate(j: usize, inner: usize) -> Vec<usize> {
    if j == 0 {
        return Vec::new();
    }
    if inner >= j {
        let base = inner / j;
        let extra = inner % j;
        (0..j).map(|p| base + usize::from(p < extra)).collect()
    } else {
        (0..j).map(|p| usize::from(p < inner)).collect()
    }
}

fn build_sequence(notes: &[PhraseNote], bpm: f64) -> Sequence {
    let bpm = if bpm.is_finite() && bpm > 0.0 {
        bpm
    } else {
        120.0
    };
    let spb = 60.0 / bpm;
    let total_seconds: f64 = notes.iter().map(|n| n.dur_beats * spb).sum();
    let frames = (total_seconds * FRAME_RATE).floor().max(0.0) as usize;

    let pad = i64::from(phone_id("<PAD>"));
    let bow = i64::from(phone_id("<BOW>"));
    let eow = i64::from(phone_id("<EOW>"));
    let mut seq = Sequence {
        tokens: vec![pad],
        pitches: vec![0],
        types: vec![1],
        f0_ids: Vec::new(),
        mel2token: vec![0; frames],
        frames,
    };
    if frames == 0 {
        return seq;
    }

    let mut locations: Vec<(usize, usize, Vec<u16>)> = Vec::with_capacity(notes.len());
    let mut elapsed = 0.0f64;
    for note in notes {
        let start_frame = ((elapsed * FRAME_RATE).round() as usize).min(frames.saturating_sub(1));
        let kind = if note.slur {
            3
        } else if note.is_rest() {
            1
        } else {
            2
        };
        let pitch = i64::from(note.midi.max(0));
        seq.tokens.push(bow);
        seq.pitches.push(pitch);
        seq.types.push(kind);

        let ids = note_phones(note);
        locations.push((start_frame, ids.len().max(1), ids.clone()));
        for id in &ids {
            seq.tokens.push(i64::from(*id));
            seq.pitches.push(pitch);
            seq.types.push(kind);
        }
        seq.tokens.push(eow);
        seq.pitches.push(pitch);
        seq.types.push(kind);

        elapsed += note.dur_beats * spb;
    }

    // mel2token
    let mut token_base: i64 = 1;
    for (idx, (start, count, _)) in locations.iter().enumerate() {
        let j = *count;
        let mut i = *start;
        let next_start = locations.get(idx + 1).map_or(frames, |(s, _, _)| *s);
        if i >= frames {
            break;
        }
        while i < frames && seq.mel2token[i] > 0 {
            i += 1;
        }
        if i >= frames {
            break;
        }
        seq.mel2token[i] = token_base;
        let inner = next_start.saturating_sub(i + 2);
        let alloc = allocate(j, inner);
        let mut offset = 0usize;
        for (p, frames_for_phone) in alloc.iter().enumerate() {
            let start = i + 1 + offset;
            let end = (start + frames_for_phone).min(frames);
            for cell in seq.mel2token.iter_mut().take(end).skip(start) {
                *cell = token_base + 1 + p as i64;
            }
            offset += frames_for_phone;
        }
        if next_start > i + 1 && next_start - 1 < frames {
            seq.mel2token[next_start - 1] = token_base + j as i64 + 1;
        }
        token_base += j as i64 + 2;
    }
    let limit = seq.tokens.len().saturating_sub(1) as i64;
    for v in seq.mel2token.iter_mut() {
        if *v > limit {
            *v = limit;
        }
    }

    // F0：直接用音符时值铺满，休止为 0。
    let mut f0_hz = vec![0.0f32; frames];
    let mut cursor = 0usize;
    for note in notes {
        let hz = if note.is_rest() || note.midi <= 0 {
            0.0
        } else {
            440.0 * 2f32.powf((note.midi as f32 - 69.0) / 12.0)
        };
        let nf = (note.dur_beats * spb * FRAME_RATE).round() as usize;
        for f in 0..nf {
            if cursor + f < frames {
                f0_hz[cursor + f] = hz;
            }
        }
        cursor += nf;
    }
    seq.f0_ids = f0_hz
        .iter()
        .map(|hz| {
            if *hz <= 0.0 {
                0
            } else {
                let cents = 1200.0 * (hz.max(F0_MIN) / F0_MIN).log2();
                ((cents / 20.0).round() as i64 + 1).clamp(1, F0_BIN as i64 - 1)
            }
        })
        .collect();
    seq
}

/// 把长句切成 ≤20 秒的段，避免注意力与显存/内存峰值。
fn segments(notes: &[PhraseNote], bpm: f64, max_frames: usize) -> Vec<(usize, usize, bool)> {
    let mut out = Vec::new();
    if notes.is_empty() {
        return out;
    }
    let spb = 60.0 / bpm.max(1e-6);
    let frames_of = |n: &PhraseNote| (n.dur_beats * spb * FRAME_RATE).round() as usize;
    let mut begin = 0usize;
    let mut frames = 0usize;
    let mut fade_in = false;
    for (i, note) in notes.iter().enumerate() {
        let note_frames = frames_of(note);
        let is_break = i > begin && note.is_rest() && note.dur_beats * spb >= 0.5 && frames > 0;
        let over_cap = i > begin && frames + note_frames > max_frames;
        if is_break || over_cap {
            out.push((begin, i, fade_in || over_cap));
            begin = i;
            frames = 0;
            fade_in = over_cap;
        }
        frames += note_frames;
    }
    if begin < notes.len() {
        out.push((begin, notes.len(), fade_in));
    }
    out
}

// ---------------------------------------------------------------------------
// ONNX 图运行器
// ---------------------------------------------------------------------------

struct Graph {
    session: Session,
    /// 静态输入时第 1 维的长度（INT8 编码器 = 2048）。
    static_len: Option<usize>,
}

impl Graph {
    fn open(path: &Path, accel: onnx::Accel) -> Result<Self, String> {
        let session = Session::load_accel(&path.to_string_lossy(), threads(), accel)
            .map_err(|e| format!("加载 {} 失败：{e}", path.display()))?;
        let static_len = session
            .input_shapes
            .first()
            .and_then(|s| s.get(1))
            .copied()
            .filter(|d| *d > 0)
            .map(|d| d as usize);
        Ok(Self {
            session,
            static_len,
        })
    }

    fn dtype_of(&self, index: usize) -> i32 {
        self.session
            .input_dtypes
            .get(index)
            .copied()
            .unwrap_or(onnx::DTYPE_F32)
    }

    fn input(&self, index: usize) -> &str {
        self.session
            .inputs
            .get(index)
            .map(|s| s.as_str())
            .unwrap_or("input")
    }

    fn run_f32(&self, name: &str, shape: Vec<i64>, data: &[f32], dtype: i32) -> Result<Vec<f32>, String> {
        let mut t = if dtype == DTYPE_F16 {
            Tensor::f16(name, shape, data.iter().map(|v| onnx::f16_from_f32(*v)).collect())
        } else {
            Tensor::f32(name, shape, data.to_vec())
        };
        let out = self.session.run_all(std::slice::from_mut(&mut t), None)?;
        out.into_iter()
            .next()
            .map(|o| o.data)
            .ok_or_else(|| "模型没有输出".to_string())
    }

    /// int64 id 序列 → 补齐到静态长度（若有）→ 取前 `want` 个 embedding。
    fn run_ids(&self, ids: &[i64], want: usize) -> Result<Vec<f32>, String> {
        let pad_to = self.static_len.unwrap_or(ids.len()).max(ids.len());
        let mut padded = vec![0i64; pad_to];
        padded[..ids.len()].copy_from_slice(ids);
        let mut t = Tensor::i64(self.input(0), vec![1, pad_to as i64], padded);
        let out = self.session.run_all(std::slice::from_mut(&mut t), None)?;
        let data = out
            .into_iter()
            .next()
            .map(|o| o.data)
            .ok_or_else(|| "模型没有输出".to_string())?;
        Ok(data[..(want * EMBED_DIM).min(data.len())].to_vec())
    }
}

fn threads() -> usize {
    std::thread::available_parallelism()
        .map(|n| n.get().clamp(2, 4))
        .unwrap_or(2)
}

struct Runner {
    text: Graph,
    pitch: Graph,
    kind: Graph,
    f0: Graph,
    preflow: Graph,
    cond: Graph,
    mel: Graph,
    diff: Graph,
    vocoder: Graph,
}

impl Runner {
    fn load(dir: &Path) -> Result<Self, String> {
        let accel = onnx::Accel::Auto;
        let open = |name: &str| Graph::open(&dir.join(name), accel);
        Ok(Self {
            text: open("note_text_encoder.onnx")?,
            pitch: open("note_pitch_encoder.onnx")?,
            kind: open("note_type_encoder.onnx")?,
            f0: open("f0_encoder.onnx")?,
            preflow: open("preflow.onnx")?,
            cond: open("cond_emb.onnx")?,
            mel: open("mel_transform.onnx")?,
            diff: open("diff_step_dml.onnx")?,
            vocoder: open("vocoder_dml.onnx")?,
        })
    }

    fn reference_mel(&self, mono: &[f32], max_frames: usize) -> Result<Vec<f32>, String> {
        if mono.is_empty() {
            return Ok(Vec::new());
        }
        let usable = mono.len().min(max_frames.max(1) * HOP).max(HOP);
        let name = self.mel.input(0).to_string();
        let dtype = self.mel.dtype_of(0);
        let data = self.mel.run_f32(&name, vec![1, usable as i64], &mono[..usable], dtype)?;
        let frames = (data.len() / MEL_DIM).min(max_frames);
        Ok(data[..frames * MEL_DIM].to_vec())
    }

    fn condition(&self, seq: &Sequence, prompt_frames: usize) -> Result<Vec<f32>, String> {
        let len = seq.tokens.len();
        if len == 0 || seq.frames == 0 {
            return Err("空乐句".to_string());
        }
        let text = self.text.run_ids(&seq.tokens, len)?;
        let pitch = self.pitch.run_ids(&seq.pitches, len)?;
        let kind = self.kind.run_ids(&seq.types, len)?;
        let f0 = self.f0.run_ids(&seq.f0_ids, seq.frames)?;

        let mut token_emb = vec![0.0f32; len * EMBED_DIM];
        for i in 0..token_emb.len() {
            token_emb[i] = text.get(i).copied().unwrap_or(0.0)
                + pitch.get(i).copied().unwrap_or(0.0)
                + kind.get(i).copied().unwrap_or(0.0);
        }
        let pad = self.preflow.static_len.unwrap_or(len).max(len);
        let mut features = vec![0.0f32; pad * EMBED_DIM];
        features[..token_emb.len()].copy_from_slice(&token_emb);
        let name = self.preflow.input(0).to_string();
        let dtype = self.preflow.dtype_of(0);
        let processed = self.preflow.run_f32(
            &name,
            vec![1, pad as i64, EMBED_DIM as i64],
            &features,
            dtype,
        )?;

        let mut frames_feat = vec![0.0f32; seq.frames * EMBED_DIM];
        for f in 0..seq.frames {
            let token = (seq.mel2token[f].max(0) as usize).min(len - 1);
            frames_feat[f * EMBED_DIM..(f + 1) * EMBED_DIM]
                .copy_from_slice(&processed[token * EMBED_DIM..(token + 1) * EMBED_DIM]);
        }
        for i in 0..frames_feat.len() {
            frames_feat[i] += f0.get(i).copied().unwrap_or(0.0);
        }

        let total = prompt_frames + seq.frames;
        let pad_frames = self.cond.static_len.unwrap_or(total).max(total);
        let mut code = vec![0.0f32; pad_frames * EMBED_DIM];
        code[prompt_frames * EMBED_DIM..total * EMBED_DIM].copy_from_slice(&frames_feat);
        let name = self.cond.input(0).to_string();
        let dtype = self.cond.dtype_of(0);
        let cond = self.cond.run_f32(
            &name,
            vec![1, pad_frames as i64, EMBED_DIM as i64],
            &code,
            dtype,
        )?;
        if cond.len() < total * COND_DIM {
            return Err(format!(
                "条件嵌入长度不符：需要 {}，得到 {}",
                total * COND_DIM,
                cond.len()
            ));
        }
        Ok(cond[..total * COND_DIM].to_vec())
    }

    /// legacy: xt_input / t / cond / xt_mask；QDIT: x / diffusion_step / cond / x_mask。
    fn diff_step(
        &self,
        xt: &[f32],
        t: f32,
        cond: &[f32],
        mask: &[f32],
        total: usize,
        _prompt_frames: usize,
    ) -> Result<Vec<f32>, String> {
        let names: Vec<&str> = self.diff.session.inputs.iter().map(|s| s.as_str()).collect();
        let qdit = names.contains(&"diffusion_step") || names.contains(&"x");
        let (x_name, t_name, cond_name, mask_name) = if qdit {
            ("x", "diffusion_step", "cond", "x_mask")
        } else {
            ("xt_input", "t", "cond", "xt_mask")
        };
        let mask_index = names.iter().position(|n| *n == mask_name).unwrap_or(3);
        let mask_dtype = self.diff.dtype_of(mask_index);
        let t_index = names.iter().position(|n| *n == t_name).unwrap_or(1);
        let t_dtype = self.diff.dtype_of(t_index);

        let xt_input = Tensor::f32(x_name, vec![1, total as i64, MEL_DIM as i64], xt.to_vec());
        let t_input = if t_dtype == DTYPE_F16 {
            Tensor::f16(t_name, vec![1], vec![onnx::f16_from_f32(t)])
        } else {
            Tensor::f32(t_name, vec![1], vec![t])
        };
        let cond_input = Tensor::f32(cond_name, vec![1, total as i64, COND_DIM as i64], cond.to_vec());
        let mask_input = if mask_dtype == onnx::DTYPE_BOOL || mask_dtype == onnx::DTYPE_U8 {
            Tensor::bool8(
                mask_name,
                vec![1, total as i64],
                mask.iter().map(|v| u8::from(*v > 0.5)).collect(),
            )
        } else {
            Tensor::f32(mask_name, vec![1, total as i64], mask.to_vec())
        };
        let out = self.diff.session.run_all(
            &mut [xt_input, t_input, cond_input, mask_input],
            None,
        )?;
        let data = out
            .into_iter()
            .next()
            .map(|o| o.data)
            .ok_or_else(|| "扩散模型没有输出".to_string())?;
        let expected = total * MEL_DIM;
        if data.len() < expected {
            return Err(format!("扩散输出长度不符：需要 {expected}，得到 {}", data.len()));
        }
        Ok(data[..expected].to_vec())
    }

    fn sample(
        &self,
        prompt: &[f32],
        prompt_frames: usize,
        cond: &[f32],
        frames: usize,
        steps: u32,
        seed: u64,
    ) -> Result<Vec<f32>, String> {
        let steps = steps.clamp(2, 64);
        let total = prompt_frames + frames;
        if prompt.len() < prompt_frames * MEL_DIM {
            return Err("参考音色 mel 长度不足".to_string());
        }
        let mut rng = crate::rng::Rng::new(seed);
        let mut xt = vec![0.0f32; frames * MEL_DIM];
        for v in xt.iter_mut() {
            // Box–Muller，用项目自带的确定性 RNG，保证同 seed 可复现
            let u1 = rng.next_f32().max(1e-7);
            let u2 = rng.next_f32();
            *v = (-2.0 * u1.ln()).sqrt() * (std::f32::consts::TAU * u2).cos();
        }
        let mut cond_xt = vec![0.0f32; total * MEL_DIM];
        cond_xt[..prompt_frames * MEL_DIM].copy_from_slice(prompt);
        let mask = vec![1.0f32; total];
        let mut uncond_xt = vec![0.0f32; total * MEL_DIM];
        let mut uncond_mask = vec![0.0f32; total];
        uncond_mask[..frames].fill(1.0);
        let uncond_cond = vec![0.0f32; total * COND_DIM];
        let dt = 1.0 / steps as f32;
        let mut v = vec![0.0f32; frames * MEL_DIM];

        for step in 0..steps {
            let t = (step as f32 + 0.5) / steps as f32;
            cond_xt[prompt_frames * MEL_DIM..].copy_from_slice(&xt);
            let pred_c = self.diff_step(&cond_xt, t, cond, &mask, total, prompt_frames)?;
            uncond_xt[..frames * MEL_DIM].copy_from_slice(&xt);
            let pred_u = self.diff_step(&uncond_xt, t, &uncond_cond, &uncond_mask, total, prompt_frames)?;

            let c = &pred_c[prompt_frames * MEL_DIM..prompt_frames * MEL_DIM + frames * MEL_DIM];
            let u = &pred_u[..frames * MEL_DIM];
            let mut mean_c = 0.0f32;
            let mut mean_v = 0.0f32;
            for i in 0..v.len() {
                v[i] = c[i] + CFG_STRENGTH * (c[i] - u[i]);
                mean_c += c[i];
                mean_v += v[i];
            }
            let nf = v.len() as f32;
            mean_c /= nf;
            mean_v /= nf;
            let (mut var_c, mut var_v) = (0.0f32, 0.0f32);
            for i in 0..v.len() {
                let dc = c[i] - mean_c;
                let dv = v[i] - mean_v;
                var_c += dc * dc;
                var_v += dv * dv;
            }
            let std_c = (var_c / (nf - 1.0).max(1.0)).sqrt();
            let std_v = (var_v / (nf - 1.0).max(1.0)).sqrt();
            let rescale = std_c / (std_v + 1e-8);
            let scale = CFG_RESCALE * rescale + 1.0 - CFG_RESCALE;
            for x in v.iter_mut() {
                *x *= scale;
            }
            for i in 0..xt.len() {
                xt[i] += v[i] * dt;
            }
            if !xt.iter().all(|x| x.is_finite()) {
                return Err("扩散过程出现 NaN / Inf（模型或权重异常）".to_string());
            }
        }
        Ok(xt)
    }

    fn vocode(&self, mel: &[f32], frames: usize) -> Result<Vec<f32>, String> {
        if frames == 0 {
            return Ok(Vec::new());
        }
        let mut out = vec![0.0f32; frames * HOP];
        let fade = VOC_OVERLAP * HOP;
        let window: Vec<f32> = (0..fade)
            .map(|i| 0.5 - 0.5 * (std::f32::consts::TAU * i as f32 / fade as f32).cos())
            .collect();
        let name = self.vocoder.input(0).to_string();
        let dtype = self.vocoder.dtype_of(0);
        let mut start = 0usize;
        let mut first = true;
        while start < frames {
            let end = (start + VOC_CHUNK).min(frames);
            let count = end - start;
            let mut buffer = Vec::with_capacity((count + 1) * MEL_DIM);
            buffer.extend_from_slice(&mel[start * MEL_DIM..end * MEL_DIM]);
            buffer.extend_from_slice(&mel[(end - 1) * MEL_DIM..end * MEL_DIM]);
            let wav = self.vocoder.run_f32(
                &name,
                vec![1, (count + 1) as i64, MEL_DIM as i64],
                &buffer,
                dtype,
            )?;
            let base = start * HOP;
            if first {
                let n = wav.len().min(out.len() - base);
                out[base..base + n].copy_from_slice(&wav[..n]);
                first = false;
            } else {
                let ov = fade.min(wav.len()).min(out.len() - base);
                for i in 0..ov {
                    let w = window[i];
                    out[base + i] = out[base + i] * (1.0 - w) + wav[i] * w;
                }
                let rest = wav.len().saturating_sub(ov);
                let limit = rest.min(out.len().saturating_sub(base + ov));
                out[base + ov..base + ov + limit].copy_from_slice(&wav[ov..ov + limit]);
            }
            if end >= frames {
                break;
            }
            start = end - VOC_OVERLAP.min(count.saturating_sub(1));
            if start >= end {
                break;
            }
        }
        Ok(out)
    }
}

// 进程级缓存：一次加载 ~1 GB 权重，不能每句都重来。
fn cache() -> &'static Mutex<HashMap<PathBuf, Arc<Runner>>> {
    static CACHE: OnceLock<Mutex<HashMap<PathBuf, Arc<Runner>>>> = OnceLock::new();
    CACHE.get_or_init(|| Mutex::new(HashMap::new()))
}

fn runner_for(dir: &Path) -> Result<Arc<Runner>, String> {
    let key = dir.to_path_buf();
    if let Ok(guard) = cache().lock() {
        if let Some(r) = guard.get(&key) {
            return Ok(r.clone());
        }
    }
    let runner = Arc::new(Runner::load(dir)?);
    if let Ok(mut guard) = cache().lock() {
        guard.insert(key, runner.clone());
    }
    Ok(runner)
}

// ---------------------------------------------------------------------------
// 安装状态 + 对外渲染
// ---------------------------------------------------------------------------

pub fn missing_files(dir: &Path) -> Vec<&'static str> {
    FILES
        .iter()
        .copied()
        .filter(|name| !dir.join(name).is_file())
        .collect()
}

pub fn installed(dir: &Path) -> bool {
    missing_files(dir).is_empty()
}

#[derive(Debug, Serialize)]
pub struct Status {
    pub id: &'static str,
    pub sample_rate: f64,
    pub installed: bool,
    pub missing: Vec<&'static str>,
    pub files: usize,
    pub default_steps: u32,
    pub mobile_steps: u32,
    pub note: &'static str,
}

pub fn status(dir: &Path) -> Status {
    let missing = missing_files(dir);
    Status {
        id: DIR,
        sample_rate: SAMPLE_RATE,
        installed: missing.is_empty(),
        missing,
        files: FILES.len(),
        default_steps: DEFAULT_STEPS,
        mobile_steps: MOBILE_STEPS,
        note: "SoulX-Singer INT8 约 922 MB，CPU 推理较慢；建议 8–16 步。",
    }
}

/// 读取可选的参考音色 `reference.wav` / `reference.mp3`，重采样到 24 kHz。
fn load_reference(dir: &Path) -> Option<Vec<f32>> {
    for name in ["reference.wav", "reference.mp3"] {
        let path = dir.join(name);
        if !path.is_file() {
            continue;
        }
        let Ok(audio) = crate::encode::decode_audio(&path.to_string_lossy()) else {
            continue;
        };
        let stereo = crate::encode::to_stereo(&audio, SAMPLE_RATE as u32);
        if stereo.is_empty() {
            continue;
        }
        let mono: Vec<f32> = stereo.chunks_exact(2).map(|p| (p[0] + p[1]) * 0.5).collect();
        if !mono.is_empty() {
            return Some(mono);
        }
    }
    None
}

/// 渲染一句（可跨多段），返回 24 kHz 单声道。
pub fn render(
    dir: &Path,
    notes: &[PhraseNote],
    bpm: f64,
    steps: u32,
    seed: u64,
) -> Result<Vec<f32>, String> {
    let missing = missing_files(dir);
    if !missing.is_empty() {
        return Err(format!(
            "SoulX 模型未就绪，缺少 {} 个文件（第一个：{}）",
            missing.len(),
            missing[0]
        ));
    }
    let bpm = if bpm.is_finite() && bpm > 0.0 { bpm } else { 120.0 };
    let spb = 60.0 / bpm;
    let filled = fill_gaps(notes);
    if filled.is_empty() {
        return Err("没有可唱的乐句".to_string());
    }
    let first = filled.first().map(|n| n.start_beat).unwrap_or(0.0);
    let last_end = filled
        .iter()
        .map(|n| n.start_beat + n.dur_beats)
        .fold(first, f64::max);
    let total_beats = (last_end - first).max(0.0);
    if total_beats <= 0.0 {
        return Err("乐句时长为 0".to_string());
    }

    let runner = runner_for(dir)?;

    // 参考音色：有则自动截取最像人声的 10 秒；没有则用 32 帧零 mel（模型内置平均音色）。
    let prompt = match load_reference(dir) {
        Some(mono) => {
            let usable = mono.len().min(PROMPT_MAX_FRAMES * HOP).max(HOP);
            runner.reference_mel(&mono[..usable], PROMPT_MAX_FRAMES)?
        }
        None => vec![0.0f32; 32 * MEL_DIM],
    };
    let prompt_frames = prompt.len() / MEL_DIM;

    let segs = segments(&filled, bpm, MAX_SEGMENT_FRAMES);
    let total_samples = ((total_beats * spb) * SAMPLE_RATE).round().max(1.0) as usize;
    let mut out = vec![0.0f32; total_samples];

    for (index, (begin, end, fade)) in segs.iter().enumerate() {
        let seg_notes = &filled[*begin..*end];
        let sequence = build_sequence(seg_notes, bpm);
        if sequence.frames == 0 {
            continue;
        }
        let cond = runner.condition(&sequence, prompt_frames)?;
        let mel = runner.sample(
            &prompt,
            prompt_frames,
            &cond,
            sequence.frames,
            steps,
            seed.wrapping_add(index as u64 * 7919),
        )?;
        let audio = runner.vocode(&mel, sequence.frames)?;
        let start = ((seg_notes[0].start_beat - first) * spb * SAMPLE_RATE)
            .round()
            .max(0.0) as usize;
        let limit = audio.len().min(out.len().saturating_sub(start));
        if limit == 0 {
            continue;
        }
        let fade_len = if *fade { (SAMPLE_RATE * 0.008) as usize } else { 0 };
        for i in 0..limit {
            let mut gain = 1.0f32;
            if fade_len > 0 {
                if i < fade_len {
                    gain *= i as f32 / fade_len as f32;
                }
                if limit - i <= fade_len {
                    gain *= (limit - i) as f32 / fade_len as f32;
                }
            }
            out[start + i] += audio[i] * gain;
        }
    }

    let peak = out.iter().fold(0.0f32, |m, v| m.max(v.abs()));
    if !(peak.is_finite() && peak > 0.0) {
        return Err("合成结果为空或全是噪声，请换一句歌词/参考音色重试".to_string());
    }
    let gain = 0.891 / peak;
    for v in out.iter_mut() {
        *v *= gain;
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn note(start: f64, dur: f64, midi: i32, syl: &str) -> PhraseNote {
        PhraseNote {
            start_beat: start,
            dur_beats: dur,
            midi,
            syllable: syl.to_string(),
            slur: false,
        }
    }

    #[test]
    fn pinyin_table_maps_basic_syllables() {
        assert_eq!(phone_name(char_phone('小', None)), "zh_xiao3");
        assert_eq!(phone_name(char_phone('河', None)), "zh_he2");
        assert_eq!(phone_name(char_phone('小', Some('4'))), "zh_xiao4");
    }

    #[test]
    fn sequence_builds_tokens_and_frames() {
        let notes = vec![note(0.0, 2.0, 60, "小"), note(2.0, 2.0, 62, "河")];
        let seq = build_sequence(&notes, 120.0);
        // 4 拍 @120 = 2 秒 = 100 帧
        assert_eq!(seq.frames, 100);
        assert_eq!(seq.tokens.len(), 1 + 3 * 2);
        assert_eq!(seq.mel2token.len(), 100);
        assert!(seq.mel2token.iter().all(|v| *v > 0));
        assert!(seq.mel2token.windows(2).all(|w| w[0] <= w[1]));
    }

    #[test]
    fn rests_get_silence_and_zero_f0() {
        let notes = vec![note(0.0, 1.0, 0, "")];
        let seq = build_sequence(&notes, 120.0);
        assert_eq!(seq.types[1], 1);
        assert_eq!(seq.tokens[2], i64::from(phone_id("<SP>")));
        assert!(seq.f0_ids.iter().all(|v| *v == 0));
    }

    #[test]
    fn segments_split_on_long_rests() {
        let notes = vec![
            note(0.0, 4.0, 60, "小"),
            note(4.0, 2.0, 0, ""),
            note(6.0, 4.0, 62, "河"),
        ];
        let segs = segments(&notes, 120.0, 1000);
        assert_eq!(segs.len(), 2);
        assert_eq!(segs[0], (0, 1, false));
        assert_eq!(segs[1].0, 1);
    }

    #[test]
    fn missing_files_are_reported() {
        let dir = std::path::Path::new("Z:/definitely/not/soulx");
        assert!(!installed(dir));
        assert_eq!(missing_files(dir).len(), FILES.len());
    }
}
