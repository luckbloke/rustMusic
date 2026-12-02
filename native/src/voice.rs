//! 本地歌声合成：Formant 基础音色 + 可选高保真音色包。
//!
//! `add_vocal` 是轻量 Formant 方案；`add_vocal_hifi` 使用声门脉冲、
//! 四组共振峰、气声、颤音与双声部叠加，并可由 `model.json` 音色包调整参数。
//! 两者都是纯 DSP（无模型权重、无联网），因此可以在任何 Android 机型上稳定运行。

use std::f64::consts::PI;
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};

use crate::rng::Rng;
use crate::synth::StereoBuffer;

/// 音色包参数。放在 `<voice_models>/<pack>/model.json`，字段全部可选。
///
/// ```json
/// {
///   "name": "暖色女声",
///   "formant_scale": 1.05,
///   "brightness": 1.15,
///   "breath": 0.05,
///   "vibrato_rate": 5.6,
///   "vibrato_depth": 0.32,
///   "chest": 0.5,
///   "rasp": 0.08,
///   "double": 0.35
/// }
/// ```
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct VoiceTimbre {
    #[serde(default)]
    pub name: String,
    /// 共振峰整体缩放，>1 更“小号/明亮”，<1 更“厚”。
    #[serde(default = "one")]
    pub formant_scale: f32,
    /// 高频共振峰与气声的亮度。
    #[serde(default = "one")]
    pub brightness: f32,
    #[serde(default)]
    pub breath: f32,
    #[serde(default = "default_vibrato_rate")]
    pub vibrato_rate: f32,
    #[serde(default = "default_vibrato_depth")]
    pub vibrato_depth: f32,
    /// 低八度胸腔共鸣量。
    #[serde(default = "default_chest")]
    pub chest: f32,
    /// 声门粗糙度（沙哑感）。
    #[serde(default)]
    pub rasp: f32,
    /// 双声部叠加量，制造更宽的人声。
    #[serde(default = "default_double")]
    pub double: f32,
    /// ONNX 歌声模型配置。为空表示这是纯 DSP 音色包。
    #[serde(default)]
    pub onnx: OnnxSpec,
    /// 音色包目录（不写进 JSON，由 `resolve_timbre` 填充）。
    #[serde(skip)]
    pub dir: std::path::PathBuf,
}

fn one() -> f32 {
    1.0
}

fn default_vibrato_rate() -> f32 {
    5.4
}

fn default_vibrato_depth() -> f32 {
    0.3
}

fn default_chest() -> f32 {
    0.45
}

fn default_double() -> f32 {
    0.28
}

impl Default for VoiceTimbre {
    fn default() -> Self {
        Self {
            name: "内置高保真".to_string(),
            formant_scale: 1.0,
            brightness: 1.0,
            breath: 0.035,
            vibrato_rate: default_vibrato_rate(),
            vibrato_depth: default_vibrato_depth(),
            chest: default_chest(),
            rasp: 0.04,
            double: default_double(),
            onnx: OnnxSpec::default(),
            dir: std::path::PathBuf::new(),
        }
    }
}

impl VoiceTimbre {
    pub fn sanitized(&self) -> Self {
        Self {
            name: self.name.trim().to_string(),
            formant_scale: self.formant_scale.clamp(0.78, 1.3),
            brightness: self.brightness.clamp(0.35, 2.0),
            breath: self.breath.clamp(0.0, 0.16),
            vibrato_rate: self.vibrato_rate.clamp(3.5, 8.0),
            vibrato_depth: self.vibrato_depth.clamp(0.0, 0.8),
            chest: self.chest.clamp(0.0, 1.0),
            rasp: self.rasp.clamp(0.0, 0.7),
            double: self.double.clamp(0.0, 1.0),
            onnx: self.onnx.sanitized(),
            dir: self.dir.clone(),
        }
    }
}

/// 读取音色包。`model` 可以是绝对目录，也可以是 `models_dir` 下的包名。
/// 找不到或解析失败时退回内置音色，调用方通过返回的 name 判断是否命中。
pub fn resolve_timbre(model: &str, models_dir: &str) -> (VoiceTimbre, String) {
    let model = model.trim();
    if model.is_empty() {
        return (VoiceTimbre::default(), String::new());
    }
    let mut candidates: Vec<std::path::PathBuf> = Vec::new();
    let direct = Path::new(model);
    if direct.is_dir() {
        candidates.push(direct.to_path_buf());
    }
    if !models_dir.trim().is_empty() {
        let joined = Path::new(models_dir.trim()).join(model);
        if joined.is_dir() {
            candidates.push(joined);
        }
    }
    let mut detected: Option<VoiceTimbre> = None;
    for dir in &candidates {
        let spec = dir.join("model.json");
        if let Ok(raw) = std::fs::read_to_string(&spec) {
            if let Ok(parsed) = serde_json::from_str::<VoiceTimbre>(&raw) {
                let mut timbre = parsed.sanitized();
                timbre.dir = dir.clone();
                // 顶层 license/attribution 优先，其次用 onnx 段里的。
                if let Ok(value) = serde_json::from_str::<serde_json::Value>(&raw) {
                    if let Some(v) = value.get("license").and_then(|v| v.as_str()) {
                        if !v.trim().is_empty() {
                            timbre.onnx.license = v.trim().to_string();
                        }
                    }
                    if let Some(v) = value.get("attribution").and_then(|v| v.as_str()) {
                        if !v.trim().is_empty() {
                            timbre.onnx.attribution = v.trim().to_string();
                        }
                    }
                    if let Some(v) = value.get("license_url").and_then(|v| v.as_str()) {
                        if !v.trim().is_empty() {
                            timbre.onnx.license_url = v.trim().to_string();
                        }
                    }
                }
                if timbre.name.is_empty() {
                    timbre.name = dir
                        .file_name()
                        .map(|n| n.to_string_lossy().to_string())
                        .unwrap_or_else(|| "自定义音色".to_string());
                }
                return {
                    let name = timbre.name.clone();
                    (timbre, name)
                };
            }
        }
        if detected.is_none() {
            detected = autodetect_timbre(dir);
        }
    }
    if let Some(timbre) = detected {
        let name = timbre.name.clone();
        return (timbre, name);
    }
    // SoulX 是内置九图管线，没有 `model.json` 也能直接用默认目录。
    let alias = model.to_lowercase();
    if matches!(
        alias.as_str(),
        "soulx" | "soul-x" | "soulx-singer" | "soulx_singer" | "soulx-singer-int8"
    ) {
        let mut timbre = VoiceTimbre::default();
        timbre.name = "SoulX-Singer".to_string();
        timbre.onnx.engine = "soulx".to_string();
        timbre.onnx.license = "Apache-2.0".to_string();
        timbre.onnx.license_url = "https://www.apache.org/licenses/LICENSE-2.0".to_string();
        timbre.onnx.attribution = "SoulX-Singer (Apache-2.0), ONNX INT8 by syxppp".to_string();
        timbre.onnx.sample_rate = crate::soulx::SAMPLE_RATE as u32;
        let base = if models_dir.trim().is_empty() {
            PathBuf::from(crate::soulx::DIR)
        } else {
            Path::new(models_dir.trim()).join(crate::soulx::DIR)
        };
        timbre.dir = if direct.is_dir() {
            direct.to_path_buf()
        } else {
            base
        };
        let name = timbre.name.clone();
        return (timbre, name);
    }
    (VoiceTimbre::default(), String::new())
}

/// 扫描音色包目录，供设置页展示。只读取元数据，不加载权重、不跑推理。
pub fn list_models(models_dir: &str) -> Vec<serde_json::Value> {
    let mut out = Vec::new();
    let dir = Path::new(models_dir.trim());
    if models_dir.trim().is_empty() || !dir.is_dir() {
        return out;
    }
    let Ok(entries) = std::fs::read_dir(dir) else {
        return out;
    };
    for entry in entries.flatten() {
        let path = entry.path();
        if !path.is_dir() {
            continue;
        }
        let spec = path.join("model.json");
        let (timbre, _) = resolve_timbre(&path.to_string_lossy(), models_dir);
        let readiness = check_model(&timbre);
        let mut description = String::new();
        let mut doc_license = String::new();
        if let Ok(raw) = std::fs::read_to_string(&spec) {
            if let Ok(value) = serde_json::from_str::<serde_json::Value>(&raw) {
                if let Some(v) = value.get("description").and_then(|v| v.as_str()) {
                    description = v.to_string();
                }
                if let Some(v) = value.get("license").and_then(|v| v.as_str()) {
                    doc_license = v.to_string();
                }
            }
        }
        let name = if timbre.name.is_empty() {
            path.file_name()
                .map(|n| n.to_string_lossy().to_string())
                .unwrap_or_default()
        } else {
            timbre.name.clone()
        };
        out.push(serde_json::json!({
            "name": name,
            "dir": path.to_string_lossy(),
            "valid": spec.exists(),
            "has_onnx": readiness.has_weights,
            "license": if doc_license.is_empty() { timbre.onnx.license.clone() } else { doc_license },
            "description": description,
            "onnx": {
                "declared": timbre.onnx.model_file != "" && spec.exists(),
                "ready": readiness.ready,
                "reason": readiness.reason,
                "runtime": readiness.runtime,
                "has_weights": readiness.has_weights,
                "weights_bytes": readiness.weights_bytes,
                "sha256_ok": readiness.sha256_ok,
                "license_ok": readiness.license_ok,
                "commercial": readiness.commercial,
                "attribution": readiness.attribution,
                // 清单里的规范链接优先；没有就用音色包自己声明的。
                "license_url": if readiness.license_url.is_empty() {
                    timbre.onnx.license_url.clone()
                } else {
                    readiness.license_url.clone()
                },
                "license_label": readiness.license_label,
                "license_list_version": readiness.license_list_version,
                "license_list_source": readiness.license_list_source,
                "sample_rate": readiness.sample_rate,
                "model_file": timbre.onnx.model_file,
                "frontend": timbre.onnx.frontend,
                "symbols": timbre.onnx.symbols.len(),
                "input_kinds": timbre.onnx.inputs.iter().map(|i| i.kind.clone()).collect::<Vec<_>>(),
            },
            "dsp": {
                "formant_scale": timbre.formant_scale,
                "brightness": timbre.brightness,
                "breath": timbre.breath,
                "chest": timbre.chest,
                "double": timbre.double,
                "rasp": timbre.rasp,
            },
        }));
    }
    out.sort_by(|a, b| {
        a.get("name")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .cmp(b.get("name").and_then(|v| v.as_str()).unwrap_or(""))
    });
    out
}

/// ONNX Runtime 的可用性（设置页展示用）。
pub fn runtime_info() -> serde_json::Value {
    match crate::onnx::api() {
        Some(api) => serde_json::json!({
            "available": true,
            "version": api.version,
            "hint": "",
        }),
        None => serde_json::json!({
            "available": false,
            "version": "",
            "hint": "未找到 libonnxruntime.so / onnxruntime.dll，ONNX 歌声不可用（DSP 不受影响）",
        }),
    }
}


#[derive(Clone, Copy)]
struct Vowel {
    f1: f64,
    f2: f64,
    f3: f64,
}

/// 中文常见韵母的共振峰近似值（单位 Hz）。
fn vowel_table(index: u8) -> Vowel {
    match index % 5 {
        0 => Vowel { f1: 780.0, f2: 1180.0, f3: 2860.0 }, // a
        1 => Vowel { f1: 430.0, f2: 1720.0, f3: 2620.0 }, // e
        2 => Vowel { f1: 310.0, f2: 2280.0, f3: 3010.0 }, // i
        3 => Vowel { f1: 460.0, f2: 830.0, f3: 2820.0 },  // o
        _ => Vowel { f1: 330.0, f2: 760.0, f3: 2500.0 },  // u
    }
}

#[derive(Clone, Copy)]
enum Onset {
    None,
    Plosive,
    Fricative,
    Nasal,
}

fn hash_str(text: &str, seed: u64) -> u64 {
    let mut h = seed ^ 0x9E37_79B9_7F4A_7C15;
    for b in text.bytes() {
        h ^= b as u64;
        h = h.wrapping_mul(0x1000_0000_01B3);
        h ^= h >> 29;
    }
    h
}

fn onset_for(hash: u64) -> Onset {
    match hash % 10 {
        0 | 1 | 2 => Onset::Plosive,
        3 | 4 => Onset::Fricative,
        5 => Onset::Nasal,
        _ => Onset::None,
    }
}

#[derive(Default)]
struct Biquad {
    b0: f64,
    b1: f64,
    b2: f64,
    a1: f64,
    a2: f64,
    x1: f64,
    x2: f64,
    y1: f64,
    y2: f64,
}

impl Biquad {
    fn bandpass(freq: f64, q: f64, sr: f64) -> Self {
        let w0 = 2.0 * PI * (freq / sr).clamp(20.0 / sr, 0.45);
        let alpha = w0.sin() / (2.0 * q.max(0.1));
        let a0 = 1.0 + alpha;
        Self {
            b0: alpha / a0,
            b1: 0.0,
            b2: -alpha / a0,
            a1: -2.0 * w0.cos() / a0,
            a2: (1.0 - alpha) / a0,
            ..Default::default()
        }
    }

    fn process(&mut self, x: f64) -> f64 {
        let y = self.b0 * x + self.b1 * self.x1 + self.b2 * self.x2
            - self.a1 * self.y1
            - self.a2 * self.y2;
        self.x2 = self.x1;
        self.x1 = x;
        self.y2 = self.y1;
        self.y1 = y;
        y
    }
}

#[inline]
fn midi_freq(midi: f64) -> f64 {
    440.0 * 2f64.powf((midi - 69.0) / 12.0)
}

#[inline]
fn soft_limit(x: f64) -> f32 {
    (x * 0.9).tanh() as f32 * 0.92
}

/// 渲染一个音节。`prev_midi` 用于 40ms 的滑音，让连续演唱更自然。
pub(crate) fn add_vocal(
    buf: &mut StereoBuffer,
    start: f64,
    dur: f64,
    midi: i32,
    syllable: &str,
    gain: f32,
    pan: f32,
    seed: u64,
    prev_midi: Option<i32>,
) {
    if dur <= 0.02 || gain <= 0.0 {
        return;
    }
    let sr = buf.sr;
    let hash = hash_str(syllable, seed);
    let vowel = vowel_table((hash >> 8) as u8);
    let onset = onset_for(hash >> 16);

    let base_freq = midi_freq(midi as f64);
    let prev_freq = prev_midi.map(|m| midi_freq(m as f64)).unwrap_or(base_freq);
    let glide = (prev_freq / base_freq).clamp(0.5, 2.0);

    let mut f1 = Biquad::bandpass(vowel.f1, 9.0, sr);
    let mut f2 = Biquad::bandpass(vowel.f2, 11.0, sr);
    let mut f3 = Biquad::bandpass(vowel.f3, 13.0, sr);
    let mut nasal = Biquad::bandpass(320.0, 4.0, sr);

    let mut phase = 0.0f64;
    let mut sub_phase = 0.0f64;
    let mut rng = Rng::new(hash ^ 0xD00D_500D);

    let mut breath_lp = 0.0f64;
    let mut flutter = 0.0f64;
    let mut prev_noise = 0.0f64;

    let breath_amp = 0.035;

    buf.add(start, dur, pan, gain, 0.22, move |t| {
        // 颤音：延迟进入，带轻微抖动。
        let vib_depth = ((t - 0.16).max(0.0) / 0.22).min(1.0) * 0.34;
        let vib = (2.0 * PI * 5.35 * t).sin() * vib_depth
            + (2.0 * PI * 0.7 * t).sin() * 0.05;
        // 滑音。
        let glide_now = 1.0 + (glide - 1.0) * (-t * 42.0).exp();
        let jitter = 1.0 + 0.0015 * flutter;
        let freq = base_freq * 2f64.powf(vib / 12.0) * glide_now * jitter;
        flutter = (flutter + 1.0) % 97.0;

        phase = (phase + freq / sr).fract();
        sub_phase = (sub_phase + freq * 0.5 / sr).fract();

        // 声门源：带限锯齿 + 次谐波，模拟声带闭合感。
        let saw = 2.0 * phase - 1.0;
        let sub = (2.0 * PI * sub_phase).sin() * 0.32;
        let mut source = (saw + sub) * 0.7;

        // 气声。
        let n = rng.next_f64() * 2.0 - 1.0;
        let breath = n - breath_lp;
        breath_lp += 0.35 * (n - breath_lp);
        source += breath * breath_amp;

        // 辅音：开头 15–55ms 的噪声。
        let onset_len = match onset {
            Onset::Plosive => 0.016,
            Onset::Fricative => 0.055,
            Onset::Nasal => 0.03,
            Onset::None => 0.0,
        };
        let mut consonant = 0.0f64;
        if onset_len > 0.0 && t < onset_len {
            let env = (1.0 - t / onset_len).powf(1.4);
            let local = (n - prev_noise) * env;
            prev_noise = n;
            consonant = match onset {
                Onset::Fricative => local * 0.55,
                Onset::Plosive => local * 0.8,
                _ => nasal.process(local) * 0.5,
            };
        }

        // 元音共振峰。
        let f1s = f1.process(source) * 1.0;
        let f2s = f2.process(source) * 0.62;
        let f3s = f3.process(source) * 0.32;
        let tone = f1s * 1.6 + f2s + f3s;

        // 包络：起音与收尾；最末 45ms 自然衰减。
        let attack = (t / 0.028).min(1.0);
        let release = ((dur - t) / 0.07).clamp(0.0, 1.0);
        let env = attack * release * (0.85 + 0.15 * (-t * 2.2).exp());

        let body = tone * env + consonant;
        soft_limit(body)
    });
}

/// 高保真歌声：声门脉冲 + 四组共振峰 + 气声 + 双声部。
///
/// 与 `add_vocal` 相比：
/// - 共振峰随上一个音节滑入，元音过渡更连贯；
/// - 加入第四共振峰与歌手共振峰（2.8–3.2 kHz），咬字更清晰；
/// - 颤音速率/深度、气声、胸腔共鸣、沙哑度可由音色包调整；
/// - 双声部轻微失谐与立体声展开，避免单薄。
#[allow(clippy::too_many_arguments)]
pub(crate) fn add_vocal_hifi(
    buf: &mut StereoBuffer,
    start: f64,
    dur: f64,
    midi: i32,
    syllable: &str,
    gain: f32,
    pan: f32,
    seed: u64,
    prev_midi: Option<i32>,
    prev_syllable: Option<&str>,
    timbre: &VoiceTimbre,
) {
    if dur <= 0.02 || gain <= 0.0 {
        return;
    }
    let sr = buf.sr;
    let hash = hash_str(syllable, seed);
    let vowel = vowel_table((hash >> 8) as u8);
    let prev_vowel = prev_syllable.map(|s| vowel_table((hash_str(s, seed) >> 8) as u8));
    let onset = onset_for(hash >> 16);

    let base_freq = midi_freq(midi as f64);
    let prev_freq = prev_midi.map(|m| midi_freq(m as f64)).unwrap_or(base_freq);
    let glide = (prev_freq / base_freq).clamp(0.5, 2.0);
    let legato = prev_midi.map(|m| (m - midi).abs() <= 2).unwrap_or(false);

    let scale = timbre.formant_scale as f64;
    let brightness = timbre.brightness as f64;

    let mut f1 = Biquad::bandpass(vowel.f1 * scale, 8.5, sr);
    let mut f2 = Biquad::bandpass(vowel.f2 * scale, 10.5, sr);
    let mut f3 = Biquad::bandpass(vowel.f3 * scale, 12.0, sr);
    let mut f4 = Biquad::bandpass((vowel.f3 * 1.55).min(5200.0) * scale, 14.0, sr);
    let mut singer = Biquad::bandpass(2950.0 * scale, 3.2, sr);
    let mut nasal = Biquad::bandpass(300.0, 4.0, sr);

    let prev_v = prev_vowel.unwrap_or(vowel);
    let mut p1 = Biquad::bandpass(prev_v.f1 * scale, 8.5, sr);
    let mut p2 = Biquad::bandpass(prev_v.f2 * scale, 10.5, sr);
    let mut p3 = Biquad::bandpass(prev_v.f3 * scale, 12.0, sr);

    let mut phase = 0.0f64;
    let mut phase_b = 0.0f64;
    let mut sub_phase = 0.0f64;
    let mut rng = Rng::new(hash ^ 0xD00D_500D);
    let mut breath_lp = 0.0f64;
    let mut flutter = 0.0f64;
    let mut prev_noise = 0.0f64;

    let detune = 1.0 + 0.006 * timbre.double as f64;
    let double_amt = timbre.double as f64 * 0.42;
    let chest_amt = timbre.chest as f64 * 0.22;
    let rasp_amt = timbre.rasp as f64;

    buf.add_stereo(start, dur, pan, gain, 0.26, move |t| {
        // 颤音：延迟进入，速率/深度来自音色包。
        let vib_depth = ((t - 0.15).max(0.0) / 0.25).min(1.0) * timbre.vibrato_depth as f64;
        let vib = (2.0 * PI * timbre.vibrato_rate as f64 * t).sin() * vib_depth
            + (2.0 * PI * 0.63 * t).sin() * 0.045;
        // 滑音：从上一音高在 ~60ms 内滑入。
        let glide_now = 1.0 + (glide - 1.0) * (-t * 46.0).exp();
        let jitter = 1.0 + 0.0012 * flutter;
        let freq = base_freq * 2f64.powf(vib / 12.0) * glide_now * jitter;
        flutter = (flutter + 1.0) % 101.0;

        phase = (phase + freq / sr).fract();
        phase_b = (phase_b + freq * detune / sr).fract();
        sub_phase = (sub_phase + freq * 0.5 / sr).fract();

        let g = 2.0 * PI * phase;
        // 声门脉冲：奇偶谐波混合，比锯齿更接近人声。
        let mut source = g.sin() * 0.62
            + (2.0 * g).sin() * 0.24
            + (3.0 * g).sin() * 0.13
            + (4.0 * g).sin() * 0.07;
        source += (2.0 * PI * sub_phase).sin() * chest_amt;

        // 气声：高频噪声，随音高与包络变化。
        let n = rng.next_f64() * 2.0 - 1.0;
        let breath = n - breath_lp;
        breath_lp += 0.42 * (n - breath_lp);
        let breath_env = 0.45 + 0.55 * (t / 0.05).min(1.0);
        source += breath * timbre.breath as f64 * breath_env;

        // 沙哑：用量化噪声轻微调制声门。
        if rasp_amt > 0.0 {
            source *= 1.0 + (n * 0.5 + 0.5) * rasp_amt * 0.18;
        }

        // 辅音：开头 15–58ms 的噪声。
        let onset_len = match onset {
            Onset::Plosive => 0.018,
            Onset::Fricative => 0.058,
            Onset::Nasal => 0.032,
            Onset::None => 0.0,
        };
        let mut consonant = 0.0f64;
        if onset_len > 0.0 && t < onset_len {
            let env = (1.0 - t / onset_len).powf(1.35);
            let local = (n - prev_noise) * env;
            prev_noise = n;
            consonant = match onset {
                Onset::Fricative => local * 0.5,
                Onset::Plosive => local * 0.75,
                _ => nasal.process(local) * 0.45,
            };
        }

        // 元音共振峰：前 70ms 从上一个元音过渡到当前元音。
        let blend = if prev_vowel.is_some() {
            (t / 0.07).min(1.0)
        } else {
            1.0
        };
        let cur = f1.process(source) * 1.5
            + f2.process(source) * 0.68
            + f3.process(source) * 0.4 * brightness
            + f4.process(source) * 0.18 * brightness
            + singer.process(source) * 0.1 * brightness;
        let prev_tone = p1.process(source) * 1.5
            + p2.process(source) * 0.68
            + p3.process(source) * 0.4 * brightness;
        let mono = prev_tone * (1.0 - blend) + cur * blend;

        // 双声部：轻微失谐的副声部，制造宽度。
        let gb = 2.0 * PI * phase_b;
        let secondary = ((gb.sin() * 0.5 + (2.0 * gb).sin() * 0.2) * 0.6) as f64;
        let left = mono + secondary * double_amt;
        let right = mono + secondary * double_amt * 0.88;

        // 包络：连唱时起音更短，句尾自然衰减。
        let attack = if legato { 0.014 } else { 0.032 };
        let env = (t / attack).min(1.0)
            * ((dur - t) / 0.085).clamp(0.0, 1.0)
            * (0.9 + 0.1 * (-t * 2.0).exp());
        let body_l = left * env + consonant;
        let body_r = right * env + consonant;
        (soft_limit(body_l), soft_limit(body_r))
    });
}

// ---------------------------------------------------------------------------
// ONNX 歌声模型（量化 VITS / So-VITS 导出）支持
// ---------------------------------------------------------------------------

/// 一个模型输入口的描述。`kind` 决定这张量怎么从歌词/音符推导出来。
///
/// | kind | 形状 | 来源 |
/// | --- | --- | --- |
/// | `phoneme_ids` | `[1, T]` i64 | 拼音音素 → 符号表 |
/// | `length` | `[1]` i64 | 音素个数 |
/// | `tone` | `[1, T]` i64 | 每个音素的声调（1–5，0 表示无） |
/// | `midi` | `[1, T]` i64 | 每个音素所属音符的音高 |
/// | `f0` | `[1, T]` f32 | 由 midi 换算的基频（Hz） |
/// | `sid` | `[1]` i64 | 说话人/歌手 id |
/// | `noise_scale` | `[1]` f32 | 常量，来自 `value` |
/// | `mel` | `[1, n_mels, F]` f32 | 需要源音频，本版本不支持 |
#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct OnnxInputSpec {
    #[serde(default)]
    pub name: String,
    #[serde(default)]
    pub kind: String,
    #[serde(default)]
    pub value: f32,
    #[serde(default)]
    pub speaker: i64,
}

/// `model.json` 里的 `onnx` 段。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct OnnxSpec {
    /// 权重文件名（相对音色包目录）。
    #[serde(default = "default_model_file")]
    pub model_file: String,
    /// 模型输出采样率。
    #[serde(default = "default_onnx_sr")]
    pub sample_rate: u32,
    /// 可选的 ORT 动态库路径（留空则用系统/应用自带的 libonnxruntime）。
    #[serde(default)]
    pub runtime: String,
    /// 真机加速执行提供器：`auto`（默认，XNNPACK→NNAPI→CPU）/ `xnnpack` / `nnapi` / `cpu`。
    #[serde(default)]
    pub accel: String,
    /// 符号表；留空用内置拼音符号表。
    #[serde(default)]
    pub symbols: Vec<String>,
    /// 多音字覆盖，例如 `{"长": "chang2"}`。
    #[serde(default)]
    pub pinyin_overrides: std::collections::HashMap<String, String>,
    #[serde(default = "default_n_mels")]
    pub n_mels: usize,
    #[serde(default)]
    pub n_fft: usize,
    #[serde(default)]
    pub hop: usize,
    #[serde(default)]
    pub spec_min: f32,
    #[serde(default)]
    pub spec_max: f32,
    /// 输入口映射；留空等价于 `x`(phoneme_ids) + `x_lengths`(length)。
    #[serde(default)]
    pub inputs: Vec<OnnxInputSpec>,
    /// 输出张量名；留空取模型的第一个输出。
    #[serde(default)]
    pub output: String,
    /// 权重文件的 SHA256（小写十六进制）。留空表示不校验。
    #[serde(default)]
    pub weights_sha256: String,
    #[serde(default)]
    pub license: String,
    #[serde(default)]
    pub license_url: String,
    #[serde(default)]
    pub attribution: String,
    /// 是否允许商用；非商用授权（CC-BY-NC 等）下为 false。
    #[serde(default)]
    pub allow_commercial: bool,
    /// 文本前端：`""` 通用拼音 / `"melo"` MeloTTS（声母·韵母 + 独立声调）。
    #[serde(default)]
    pub frontend: String,
    /// 声学后端：`""` / `"vits"` 单图 ONNX；`"soulx"` 九图 SoulX-Singer 管线。
    #[serde(default)]
    pub engine: String,
    /// SoulX 扩散步数（0 = 默认 32；移动端建议 8–16）。
    #[serde(default)]
    pub diff_steps: u32,
    /// 可选参考音色文件名（留空则自动查找 `reference.wav` / `reference.mp3`）。
    #[serde(default)]
    pub reference_audio: String,
    /// 符号表文件名（如 `tokens.txt`，每行 `符号 id`）。留空则用 `symbols` 或内置表。
    #[serde(default)]
    pub tokens_file: String,
    /// 音素之间插入空白音素（MeloTTS `add_blank=1` 的导出）。
    #[serde(default)]
    pub add_blank: bool,
    /// 空白音素的 id。
    #[serde(default)]
    pub blank_id: i64,
    /// 说话人 / 歌手 id（多说话人模型用）。
    #[serde(default)]
    pub speaker: i64,
    /// MeloTTS 的三个随机参数。
    #[serde(default = "default_noise_scale")]
    pub noise_scale: f32,
    #[serde(default = "default_noise_scale_w")]
    pub noise_scale_w: f32,
    /// 语速缩放：>1 更慢。留 0 表示用 1.0 + 时长对齐。
    #[serde(default)]
    pub length_scale: f32,
    /// 让合成音跟随旋律音高（重采样升降调 + OLA 复原时长，共振峰会一起移动）。
    #[serde(default)]
    pub pitch_follow: bool,
    /// 长句分块推理的音素上限；0 表示用默认值 96。
    #[serde(default)]
    pub chunk_tokens: usize,
    /// 可选声码器权重（主模型输出 mel 时使用，与主模型同目录）。
    #[serde(default)]
    pub vocoder_file: String,
    /// 声码器输入张量名，默认 `mel`。
    #[serde(default)]
    pub vocoder_input: String,
    /// 声码器期望的 mel 布局：`nt` = [1, n_mels, T]（默认），`tn` = [1, T, n_mels]。
    #[serde(default)]
    pub vocoder_layout: String,
}

fn default_noise_scale() -> f32 {
    0.667
}

fn default_noise_scale_w() -> f32 {
    0.8
}

fn default_model_file() -> String {
    "model.onnx".to_string()
}

fn default_onnx_sr() -> u32 {
    44_100
}

fn default_n_mels() -> usize {
    80
}

impl Default for OnnxSpec {
    fn default() -> Self {
        Self {
            model_file: default_model_file(),
            sample_rate: default_onnx_sr(),
            runtime: String::new(),
            accel: String::new(),
            symbols: Vec::new(),
            pinyin_overrides: std::collections::HashMap::new(),
            n_mels: default_n_mels(),
            n_fft: 0,
            hop: 0,
            spec_min: -12.0,
            spec_max: 2.0,
            inputs: Vec::new(),
            output: String::new(),
            weights_sha256: String::new(),
            license: String::new(),
            license_url: String::new(),
            attribution: String::new(),
            allow_commercial: false,
            frontend: String::new(),
            engine: String::new(),
            diff_steps: 0,
            reference_audio: String::new(),
            tokens_file: String::new(),
            add_blank: false,
            blank_id: 0,
            speaker: 0,
            noise_scale: default_noise_scale(),
            noise_scale_w: default_noise_scale_w(),
            length_scale: 0.0,
            pitch_follow: false,
            chunk_tokens: 0,
            vocoder_file: String::new(),
            vocoder_input: String::new(),
            vocoder_layout: String::new(),
        }
    }
}

/// 允许自动加载的开源授权。未知授权一律拒绝，避免把来路不明的权重打包分发。
/// 兼容旧调用点：用内置清单判断授权。
pub fn license_allows(license: &str) -> Option<bool> {
    crate::license_list::LicenseList::builtin().allows(license)
}

/// 用可更新清单判断授权（音色包内或 voice_models 根目录的 license_list.json）。
pub fn license_allows_with(list: &crate::license_list::LicenseList, license: &str) -> Option<bool> {
    list.allows(license)
}

impl OnnxSpec {
    /// 是否走 SoulX-Singer 九图管线。
    pub fn is_soulx(&self) -> bool {
        self.engine.trim().eq_ignore_ascii_case("soulx")
    }

    pub fn fft_size(&self) -> usize {
        if self.n_fft == 0 {
            1024
        } else {
            self.n_fft.next_power_of_two()
        }
    }

    pub fn hop_size(&self) -> usize {
        if self.hop == 0 {
            256
        } else {
            self.hop
        }
    }

    pub fn model_path(&self, dir: &Path) -> std::path::PathBuf {
        dir.join(&self.model_file)
    }

    pub fn symbols_or_default(&self, dir: &Path) -> Vec<String> {
        if !self.symbols.is_empty() {
            return self.symbols.clone();
        }
        // 优先读包里的符号表（tokens.txt 是 sherpa / MeloTTS 导出的标准格式）。
        let file = if self.tokens_file.trim().is_empty() {
            "tokens.txt"
        } else {
            self.tokens_file.trim()
        };
        if !dir.as_os_str().is_empty() {
            if let Some(list) = read_tokens_file(&dir.join(file)) {
                return list;
            }
        }
        crate::phonemize::default_symbols()
    }

    /// 最终生效的输入映射：显式声明优先，其次按前端类型给默认。
    pub fn resolved_inputs(&self) -> Vec<OnnxInputSpec> {
        if !self.inputs.is_empty() {
            return self.inputs.clone();
        }
        if self.frontend == "melo" {
            return self.melo_inputs();
        }
        vec![
            OnnxInputSpec {
                name: "x".to_string(),
                kind: "phoneme_ids".to_string(),
                ..Default::default()
            },
            OnnxInputSpec {
                name: "x_lengths".to_string(),
                kind: "length".to_string(),
                ..Default::default()
            },
        ]
    }

    /// MeloTTS 类模型的默认输入映射。
    pub fn melo_inputs(&self) -> Vec<OnnxInputSpec> {
        let port = |name: &str, kind: &str| OnnxInputSpec {
            name: name.to_string(),
            kind: kind.to_string(),
            value: match kind {
                "noise_scale" => self.noise_scale,
                "noise_scale_w" => self.noise_scale_w,
                "length_scale" => {
                    if self.length_scale > 0.0 {
                        self.length_scale
                    } else {
                        1.0
                    }
                }
                _ => 0.0,
            },
            speaker: self.speaker,
        };
        vec![
            port("x", "phoneme_ids"),
            port("x_lengths", "length"),
            port("tones", "tone"),
            port("sid", "sid"),
            port("noise_scale", "noise_scale"),
            port("length_scale", "length_scale"),
            port("noise_scale_w", "noise_scale_w"),
        ]
    }

    fn sanitized(&self) -> Self {
        let mut out = self.clone();
        out.model_file = if out.model_file.trim().is_empty() {
            default_model_file()
        } else {
            out.model_file.trim().to_string()
        };
        out.sample_rate = out.sample_rate.clamp(8_000, 96_000);
        out.n_mels = out.n_mels.clamp(1, 512);
        out.weights_sha256 = out.weights_sha256.trim().to_lowercase();
        out.license = out.license.trim().to_string();
        out.frontend = out.frontend.trim().to_lowercase();
        out.tokens_file = out.tokens_file.trim().to_string();
        out.noise_scale = out.noise_scale.clamp(0.0, 2.0);
        out.noise_scale_w = out.noise_scale_w.clamp(0.0, 2.0);
        out.length_scale = out.length_scale.clamp(0.0, 4.0);
        out.chunk_tokens = out.chunk_tokens.clamp(0, 400);
        out.vocoder_file = out.vocoder_file.trim().to_string();
        out.vocoder_input = out.vocoder_input.trim().to_string();
        out.vocoder_layout = out.vocoder_layout.trim().to_lowercase();
        out
    }
}

/// 读取 `tokens.txt`（每行 `符号 id`），按 id 还原成有序符号表。
fn read_tokens_file(path: &Path) -> Option<Vec<String>> {
    let raw = std::fs::read_to_string(path).ok()?;
    let mut pairs: Vec<(String, usize)> = Vec::new();
    for line in raw.lines() {
        let mut it = line.split_whitespace();
        let (Some(sym), Some(id)) = (it.next(), it.next()) else {
            continue;
        };
        let Ok(id) = id.parse::<usize>() else { continue };
        pairs.push((sym.to_string(), id));
    }
    if pairs.is_empty() {
        return None;
    }
    let max = pairs.iter().map(|(_, i)| *i).max().unwrap_or(0);
    let mut out = vec![String::new(); max + 1];
    for (sym, id) in pairs {
        out[id] = sym;
    }
    Some(out)
}

/// 在 ONNX 文件里找一段文本（元数据在 protobuf 末尾，读头尾各 256 KB 即可）。
fn model_metadata_contains(path: &Path, needle: &[u8], window: u64) -> bool {
    use std::io::{Read, Seek, SeekFrom};
    let Ok(mut file) = std::fs::File::open(path) else {
        return false;
    };
    let size = file.metadata().map(|m| m.len()).unwrap_or(0);
    let mut at = |from: u64| -> bool {
        if file.seek(SeekFrom::Start(from)).is_err() {
            return false;
        }
        let mut buf = vec![0u8; window as usize];
        let Ok(n) = file.read(&mut buf) else {
            return false;
        };
        buf.truncate(n);
        buf.windows(needle.len()).any(|w| w == needle)
    };
    if at(0) {
        return true;
    }
    if size > window {
        at(size - window)
    } else {
        false
    }
}

/// 从模型元数据里抠出 `sample_rate` 的数字（MeloTTS 导出带这个字段）。
fn model_sample_rate(path: &Path) -> Option<u32> {
    use std::io::{Read, Seek, SeekFrom};
    let mut file = std::fs::File::open(path).ok()?;
    let size = file.metadata().ok()?.len();
    let window = 262_144u64.min(size);
    file.seek(SeekFrom::Start(size - window)).ok()?;
    let mut tail = Vec::with_capacity(window as usize);
    file.read_to_end(&mut tail).ok()?;
    let key = b"sample_rate";
    let at = tail.windows(key.len()).position(|w| w == key)?;
    let after = &tail[(at + key.len())..(at + key.len() + 24).min(tail.len())];
    let digits: String = after
        .iter()
        .filter(|b| b.is_ascii_digit())
        .take_while(|_| true)
        .map(|b| *b as char)
        .collect();
    let digits = digits.trim_start_matches('0');
    let n: u32 = digits.parse().ok()?;
    if (8_000..=96_000).contains(&n) {
        Some(n)
    } else {
        None
    }
}

/// 目录里没有 `model.json` 时，按 MeloTTS / sherpa 导出的目录结构自动识别。
///
/// 识别依据：有 `model.onnx`，且（有 `tokens.txt`）且模型元数据里出现 `MeloTTS`。
/// 授权只在元数据明确写着 MIT 时才自动填，其余情况保持空白，让设置页提示用户补
/// `model.json` —— 不允许把来路不明的权重当成可加载。
fn autodetect_timbre(dir: &Path) -> Option<VoiceTimbre> {
    let model = dir.join("model.onnx");
    if !model.is_file() {
        return None;
    }
    let tokens = dir.join("tokens.txt").is_file();
    let is_melo = tokens && model_metadata_contains(&model, b"MeloTTS", 262_144);
    if !is_melo {
        return None;
    }
    let mut spec = OnnxSpec {
        model_file: "model.onnx".to_string(),
        sample_rate: model_sample_rate(&model).unwrap_or(44_100),
        frontend: "melo".to_string(),
        tokens_file: "tokens.txt".to_string(),
        add_blank: true,
        blank_id: 0,
        ..Default::default()
    };
    if model_metadata_contains(&model, b"MIT license", 262_144) {
        spec.license = "mit".to_string();
        spec.attribution = "MeloTTS (MyShell.ai)".to_string();
        spec.license_url = "https://github.com/myshell-ai/MeloTTS".to_string();
        spec.allow_commercial = true;
    }
    spec.inputs = spec.melo_inputs();
    let mut timbre = VoiceTimbre {
        onnx: spec,
        ..Default::default()
    };
    timbre.dir = dir.to_path_buf();
    timbre.name = dir
        .file_name()
        .map(|n| n.to_string_lossy().to_string())
        .unwrap_or_else(|| "MeloTTS 歌声".to_string());
    Some(timbre)
}

/// 音色包的可用性检查结果（会透出到设置页）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ModelReadiness {
    pub ready: bool,
    pub reason: String,
    pub has_weights: bool,
    pub weights_bytes: u64,
    pub sha256_ok: bool,
    pub license: String,
    /// 命中的清单条目展示名（如 `MIT`）。
    pub license_label: String,
    /// 清单里的授权说明链接。
    pub license_url: String,
    /// 生效的清单版本号。
    pub license_list_version: u32,
    /// `builtin` 或 `file`（用户更新的清单）。
    pub license_list_source: String,
    pub license_ok: bool,
    pub commercial: bool,
    pub attribution: String,
    pub runtime: String,
    pub sample_rate: u32,
}

impl ModelReadiness {
    pub fn blocked(reason: impl Into<String>) -> Self {
        Self {
            ready: false,
            reason: reason.into(),
            has_weights: false,
            weights_bytes: 0,
            sha256_ok: false,
            license: String::new(),
            license_label: String::new(),
            license_url: String::new(),
            license_list_version: 0,
            license_list_source: "builtin".to_string(),
            license_ok: false,
            commercial: false,
            attribution: String::new(),
            runtime: String::new(),
            sample_rate: 0,
        }
    }
}

/// 判断一个音色包能不能真的跑 ONNX 推理，并给出可读的原因。
///
/// 检查顺序：权重存在 → SHA256 → 授权 → ONNX Runtime → 输入口映射。
pub fn check_model(timbre: &VoiceTimbre) -> ModelReadiness {
    let spec = &timbre.onnx;
    let dir = &timbre.dir;
    let soulx = spec.is_soulx();
    let path = spec.model_path(dir);
    let has_weights = if soulx {
        crate::soulx::installed(dir)
    } else {
        path.is_file()
    };
    let weights_bytes = if soulx {
        crate::soulx::FILES
            .iter()
            .filter_map(|f| std::fs::metadata(dir.join(f)).ok())
            .map(|m| m.len())
            .sum()
    } else if has_weights {
        std::fs::metadata(&path).map(|m| m.len()).unwrap_or(0)
    } else {
        0
    };
    let licenses = crate::license_list::LicenseList::for_pack(dir);
    let commercial = licenses.allows(&spec.license);
    let matched = licenses.find(&spec.license);
    let mut out = ModelReadiness {
        ready: false,
        reason: String::new(),
        has_weights,
        weights_bytes,
        sha256_ok: false,
        license: spec.license.clone(),
        license_label: matched.map(|e| e.label.clone()).unwrap_or_default(),
        license_url: matched.map(|e| e.url.clone()).unwrap_or_default(),
        license_list_version: licenses.version,
        license_list_source: if licenses.from_file {
            licenses.source.clone()
        } else {
            "builtin".to_string()
        },
        license_ok: commercial.is_some(),
        commercial: commercial.unwrap_or(false),
        attribution: spec.attribution.clone(),
        runtime: crate::onnx::api().map(|a| a.version.clone()).unwrap_or_default(),
        sample_rate: spec.sample_rate,
    };

    if dir.as_os_str().is_empty() {
        out.reason = "未选择音色包目录".to_string();
        return out;
    }
    if !has_weights {
        out.reason = if soulx {
            let missing = crate::soulx::missing_files(dir);
            format!(
                "SoulX 模型不完整，缺少 {} 个文件（第一个：{}）",
                missing.len(),
                missing.first().copied().unwrap_or("?")
            )
        } else {
            format!("缺少权重文件 {}", spec.model_file)
        };
        return out;
    }
    if !soulx && !spec.weights_sha256.is_empty() {
        match std::fs::read(&path) {
            Ok(bytes) => {
                let got = crate::hash::sha256_hex(&bytes);
                out.sha256_ok = got == spec.weights_sha256;
                if !out.sha256_ok {
                    out.reason = format!(
                        "权重校验失败：实际 {}，声明 {}",
                        &got[..got.len().min(12)],
                        &spec.weights_sha256[..spec.weights_sha256.len().min(12)]
                    );
                    return out;
                }
            }
            Err(e) => {
                out.reason = format!("读取权重失败：{e}");
                return out;
            }
        }
    } else {
        // 没声明 hash 时保守地认为"未校验"，但仍然允许加载。
        out.sha256_ok = true;
    }
    if !out.license_ok {
        out.reason = if spec.license.trim().is_empty() {
            "未声明授权（license 字段必填）".to_string()
        } else {
            format!("授权 `{}` 不在白名单内", spec.license)
        };
        return out;
    }
    if out.runtime.is_empty() {
        out.reason = "本机没有可用的 ONNX Runtime".to_string();
        return out;
    }
    if soulx {
        // 九图管线没有单一权重 hash，也没有单图输入映射；只做文件齐全 + 授权 + runtime 判定。
        out.sha256_ok = true;
        out.ready = true;
        out.reason = "可加载（SoulX-Singer INT8 九图管线）".to_string();
        return out;
    }
    let mapping = spec.resolved_inputs();
    if mapping.iter().any(|i| i.kind == "mel") {
        out.reason =
            "该模型需要 mel 输入（声码器/转换类），请改用 text→mel→波形 的两段式声明".to_string();
        return out;
    }
    if spec.frontend == "melo" {
        let tokens = if spec.tokens_file.trim().is_empty() {
            dir.join("tokens.txt")
        } else {
            dir.join(spec.tokens_file.trim())
        };
        if !tokens.is_file() {
            out.reason = format!("缺少符号表 {}", tokens.display());
            return out;
        }
    }
    out.ready = true;
    out.reason = if spec.frontend == "melo" {
        "可加载（MeloTTS 歌声）".to_string()
    } else {
        "可加载".to_string()
    };
    out
}

/// 最近一次创建的 ONNX 会话实际生效的执行方式（`"XNNPACK"` / `"NNAPI"` / `"CPU…"`）。
/// 空串表示本进程还没建过会话。只作展示用（voice_status），不做同步。
pub fn last_session_ep() -> String {
    static LAST: std::sync::OnceLock<std::sync::Mutex<String>> = std::sync::OnceLock::new();
    LAST.get_or_init(|| std::sync::Mutex::new(String::new()))
        .lock()
        .map(|s| s.clone())
        .unwrap_or_default()
}

/// 会话缓存：同一个权重文件只创建一次 ONNX 会话。
fn session_cache() -> &'static std::sync::Mutex<std::collections::HashMap<String, std::sync::Arc<crate::onnx::Session>>>
{
    static CACHE: std::sync::OnceLock<
        std::sync::Mutex<std::collections::HashMap<String, std::sync::Arc<crate::onnx::Session>>>,
    > = std::sync::OnceLock::new();
    CACHE.get_or_init(|| std::sync::Mutex::new(std::collections::HashMap::new()))
}

fn ola_mono(input: &[f32], target: usize, ratio: f64) -> Vec<f32> {
    let mut out = vec![0.0f32; target];
    let mut wsum = vec![0.0f32; target];
    if input.is_empty() || target == 0 {
        return out;
    }
    let frame = 1024usize.min(input.len().max(64));
    let hop_out = frame / 2;
    // ratio = 输入长度 / 目标长度：比值越大说明输入越长，读入步进也要越大。
    let hop_in = ((hop_out as f64 * ratio.clamp(0.25, 4.0)) as usize).max(1);
    let window: Vec<f32> = (0..frame)
        .map(|i| (0.5 - 0.5 * (2.0 * PI * i as f64 / frame as f64).cos()) as f32)
        .collect();
    let mut pos_in = 0usize;
    let mut pos_out = 0usize;
    while pos_out + frame <= target && pos_in + frame <= input.len() {
        for k in 0..frame {
            out[pos_out + k] += input[pos_in + k] * window[k];
            wsum[pos_out + k] += window[k];
        }
        pos_in += hop_in;
        pos_out += hop_out;
    }
    // 窗和归一化：Hann 在 50% 重叠下窗和恒为 1，但边界与跳步不均时需要校正。
    for i in 0..target {
        if wsum[i] > 1e-3 {
            out[i] /= wsum[i];
        }
    }
    // 尾部残余（窗口铺不到的地方）按 1:1 补齐，避免静音尾巴。
    if pos_out < target && pos_in < input.len() {
        let avail = &input[pos_in..];
        let n = (target - pos_out).min(avail.len());
        out[pos_out..pos_out + n].copy_from_slice(&avail[..n]);
    }
    out
}

/// 用 ONNX 模型渲染一段「旋律片段」（若干连续音符 + 对应的歌词音节）。
///
/// 与 DSP 方案不同，这里一次推理覆盖整句，再时间伸缩到目标长度：
/// 这样模型能拿到完整的语义上下文，颤音与连音由模型自己决定。
pub fn render_onnx_phrase(
    timbre: &VoiceTimbre,
    segs: &[(i32, String)],
    target_frames: usize,
    sr: u32,
) -> Result<Vec<f32>, String> {
    if segs.is_empty() || target_frames == 0 {
        return Err("空片段".to_string());
    }
    let readiness = check_model(timbre);
    if !readiness.ready {
        return Err(readiness.reason);
    }
    let spec = &timbre.onnx;
    let symbols = spec.symbols_or_default(&timbre.dir);
    let melo = spec.frontend == "melo";
    let _ = &symbols;

    // 1) 文本前端：音素、声调、音高
    let mut phonemes: Vec<String> = Vec::new();
    let mut tones: Vec<i64> = Vec::new();
    let mut midis: Vec<i64> = Vec::new();
    for (midi, text) in segs {
        let stream = if melo {
            crate::phonemize::melo_stream(text, &spec.pinyin_overrides)
        } else {
            crate::phonemize::phonemize_stream(text, &spec.pinyin_overrides)
        };
        if stream.phonemes.is_empty() {
            continue;
        }
        for (p, t) in stream.phonemes.into_iter().zip(stream.tones) {
            phonemes.push(p);
            tones.push(t);
            midis.push(*midi as i64);
        }
    }
    if phonemes.is_empty() {
        return Err("歌词没有可用的音素".to_string());
    }

    // 2) 空白音素：MeloTTS 训练时把音素用空白隔开（add_blank=1）
    let blank = spec.blank_id;
    if spec.add_blank {
        let mut ids_src: Vec<(String, i64, i64)> = Vec::with_capacity(phonemes.len() * 2 + 1);
        for ((p, t), m) in phonemes.into_iter().zip(tones).zip(midis) {
            ids_src.push((p, t, m));
        }
        let mut expanded: Vec<(String, i64, i64)> = Vec::with_capacity(ids_src.len() * 2 + 1);
        expanded.push((String::new(), 0, ids_src.first().map(|v| v.2).unwrap_or(60)));
        for (p, t, m) in ids_src {
            expanded.push((p, t, m));
            expanded.push((String::new(), 0, m));
        }
        phonemes = expanded.iter().map(|v| v.0.clone()).collect();
        tones = expanded.iter().map(|v| v.1).collect();
        midis = expanded.iter().map(|v| v.2).collect();
    }
    let mut ids = crate::phonemize::encode_symbols(&phonemes, &symbols);
    if spec.add_blank {
        for (i, p) in phonemes.iter().enumerate() {
            if p.is_empty() {
                ids[i] = blank;
            }
        }
    }
    let len = ids.len();

    // 3) 语速：MeloTTS 的自然语速约 0.045 秒/音素，用它把 length_scale 对齐到目标时长，
    //    剩下的偏差再交给 OLA，避免大幅伸缩带来的金属感。
    let mut length_scale = if spec.length_scale > 0.0 {
        spec.length_scale
    } else {
        1.0
    };
    if melo && spec.length_scale <= 0.0 {
        let target_sec = target_frames as f32 / sr.max(1) as f32;
        let natural = 0.045 * len.max(1) as f32;
        length_scale = (target_sec / natural).clamp(0.35, 3.0);
    }

    // 4) 长句分块：一次推理覆盖整句在短句上最好，但音素一多模型容易拖沓；
    //    超过 chunk_tokens 就在音节边界切开，每块单独推理后交叉淡化拼接。
    let chunk = if spec.chunk_tokens == 0 { 96 } else { spec.chunk_tokens };
    let mut pieces: Vec<Vec<f32>> = Vec::new();
    if len <= chunk {
        let ls = length_scale;
        pieces.push(run_chunk(&timbre.dir, spec, &ids, &tones, &midis, ls, sr)?);
    } else {
        let mut at = 0usize;
        while at < len {
            let mut end = (at + chunk).min(len);
            // 尽量切在空白音素之后，避免把一个音节劈开。
            if end < len {
                if let Some(pos) = (at + chunk / 2..end)
                    .rev()
                    .find(|i| ids[*i] == spec.blank_id)
                {
                    end = pos + 1;
                }
            }
            let count = (end - at).max(1);
            let target_sec = target_frames as f32 / sr.max(1) as f32;
            let share = count as f32 / len as f32;
            let chunk_target_sec = target_sec * share;
            let natural = 0.045 * count as f32;
            let ls = if spec.length_scale > 0.0 {
                spec.length_scale
            } else if melo {
                (chunk_target_sec / natural).clamp(0.35, 3.0)
            } else {
                1.0
            };
            pieces.push(run_chunk(
                &timbre.dir,
                spec,
                &ids[at..end],
                &tones[at..end],
                &midis[at..end],
                ls,
                sr,
            )?);
            at = end;
        }
    }

    let mut data = if pieces.len() == 1 {
        pieces.pop().unwrap_or_default()
    } else {
        concat_crossfade(&pieces, (sr as usize) / 60)
    };
    if data.is_empty() {
        return Err("模型输出为空".to_string());
    }

    // 5) 去掉首尾静音：模型会在句尾补一段静音，直接对齐到目标时长会显得拖尾。
    data = trim_silence(&data, sr);

    // 6) 可选：跟随旋律音高
    if spec.pitch_follow && !midis.is_empty() {
        let sum: i64 = midis.iter().sum();
        let mean = sum as f64 / midis.len() as f64;
        let semis = (mean - 62.0).clamp(-6.0, 6.0);
        if semis.abs() > 0.4 {
            data = pitch_shift(&data, sr, semis);
        }
    }

    // 7) 对齐到目标时长并统一电平
    let ratio = (data.len() as f64 / target_frames as f64).clamp(0.45, 2.2);
    let mut fitted = ola_mono(&data, target_frames, ratio);
    let mut sum = 0.0f64;
    for s in &fitted {
        sum += (*s as f64) * (*s as f64);
    }
    let rms = (sum / fitted.len().max(1) as f64).sqrt() as f32;
    let gain = if rms > 1e-4 { 0.15 / rms } else { 1.0 };
    for s in fitted.iter_mut() {
        *s = (*s * gain).tanh() * 0.95;
    }
    Ok(fitted)
}

/// 取（或创建）一个 ONNX 会话；同一权重 + 同一加速策略只建一次。
fn session_for(
    path: &str,
    accel: crate::onnx::Accel,
) -> Result<std::sync::Arc<crate::onnx::Session>, String> {
    let mut cache = session_cache()
        .lock()
        .map_err(|_| "会话缓存锁被污染".to_string())?;
    // 缓存键带上加速策略：换 accel 后旧会话里的 EP 已经定死，不能复用。
    let key = format!("{path}\u{0}{accel:?}");
    if let Some(s) = cache.get(&key) {
        return Ok(s.clone());
    }
    let threads = std::thread::available_parallelism()
        .map(|n| n.get().clamp(2, 4))
        .unwrap_or(2);
    let session = std::sync::Arc::new(crate::onnx::Session::load_accel(path, threads, accel)?);
    // 记录实际生效的 EP，供 voice_status 展示。
    if let Ok(mut last) = {
        static LAST: std::sync::OnceLock<std::sync::Mutex<String>> = std::sync::OnceLock::new();
        LAST.get_or_init(|| std::sync::Mutex::new(String::new()))
            .lock()
    } {
        *last = session.ep.clone();
    }
    cache.insert(key, session.clone());
    Ok(session)
}

/// 跑一次推理（一个文本块），返回单声道波形（已重采样到 `sr`）。
fn run_chunk(
    dir: &Path,
    spec: &OnnxSpec,
    ids: &[i64],
    tones: &[i64],
    midis: &[i64],
    length_scale: f32,
    sr: u32,
) -> Result<Vec<f32>, String> {
    let len = ids.len();
    if len == 0 {
        return Ok(Vec::new());
    }
    let mapping = spec.resolved_inputs();
    let mut tensors: Vec<crate::onnx::Tensor> = Vec::with_capacity(mapping.len());
    for port in &mapping {
        let name = port.name.trim();
        if name.is_empty() {
            continue;
        }
        let tensor = match port.kind.as_str() {
            "phoneme_ids" | "ids" => crate::onnx::Tensor::i64(name, vec![1, len as i64], ids.to_vec()),
            "length" | "lengths" => crate::onnx::Tensor::i64(name, vec![1], vec![len as i64]),
            "tone" | "tones" => crate::onnx::Tensor::i64(name, vec![1, len as i64], tones.to_vec()),
            "midi" | "pitch" => crate::onnx::Tensor::i64(name, vec![1, len as i64], midis.to_vec()),
            "f0" => {
                let f0: Vec<f32> = midis
                    .iter()
                    .map(|m| (440.0 * 2f64.powf((*m as f64 - 69.0) / 12.0)) as f32)
                    .collect();
                crate::onnx::Tensor::f32(name, vec![1, len as i64], f0)
            }
            "sid" | "speaker" => crate::onnx::Tensor::i64(name, vec![1], vec![port.speaker]),
            "noise_scale" | "noise_scale_w" | "length_scale" => {
                let v = match port.kind.as_str() {
                    "noise_scale" => spec.noise_scale,
                    "noise_scale_w" => spec.noise_scale_w,
                    _ => length_scale,
                };
                crate::onnx::Tensor::f32(name, vec![1], vec![v])
            }
            other => return Err(format!("不支持的输入类型 `{other}`（输入 {name}）")),
        };
        tensors.push(tensor);
    }
    let model_path = spec.model_path(dir);
    let accel = crate::onnx::Accel::parse(&spec.accel);
    let session = session_for(&model_path.to_string_lossy(), accel)?;
    let (data, dims) = session.run(&mut tensors)?;
    if data.is_empty() {
        return Err("模型输出为空".to_string());
    }

    // 两段式：输出是 mel [1, n_mels, T] 时，送给声码器再出波形。
    let mut wave = if is_mel_output(&dims, spec) {
        run_vocoder(dir, spec, data, dims)?
    } else {
        data
    };
    if spec.sample_rate != sr {
        wave = crate::acoustic::resample_linear(&wave, spec.sample_rate, sr);
    }
    Ok(wave)
}

fn is_mel_output(dims: &[i64], spec: &OnnxSpec) -> bool {
    if spec.vocoder_file.trim().is_empty() {
        return false;
    }
    if dims.len() != 3 {
        return false;
    }
    // [1, n_mels, T] 或 [1, T, n_mels]
    dims[1] == spec.n_mels as i64 || dims[2] == spec.n_mels as i64
}

/// 把主模型输出的 mel 张量送进声码器，返回波形。
fn run_vocoder(
    dir: &Path,
    spec: &OnnxSpec,
    mel: Vec<f32>,
    dims: Vec<i64>,
) -> Result<Vec<f32>, String> {
    let voc_path = dir.join(&spec.vocoder_file);
    let accel = crate::onnx::Accel::parse(&spec.accel);
    let session = session_for(&voc_path.to_string_lossy(), accel)?;
    let name = if spec.vocoder_input.trim().is_empty() {
        "mel"
    } else {
        spec.vocoder_input.trim()
    };
    let (shape, data) = if dims[1] == spec.n_mels as i64 {
        // [1, n_mels, T] → 声码器一般要 [1, T, n_mels]，转置一下（若声明为 transpose）。
        if spec.vocoder_layout == "nt" {
            (vec![1, dims[1], dims[2]], mel)
        } else {
            let t = dims[2].max(1) as usize;
            let m = dims[1].max(1) as usize;
            let mut out = vec![0.0f32; mel.len()];
            for ti in 0..t {
                for mi in 0..m {
                    out[ti * m + mi] = mel[mi * t + ti];
                }
            }
            (vec![1, dims[2].max(1), dims[1]], out)
        }
    } else {
        (vec![1, dims[1], dims[2]], mel)
    };
    let mut tensors = vec![crate::onnx::Tensor::f32(name, shape, data)];
    let (wave, _) = session.run(&mut tensors)?;
    Ok(wave)
}

/// 多块拼接：相邻块在 `fade` 帧内交叉淡化，避免拼接处出现爆音。
fn concat_crossfade(pieces: &[Vec<f32>], fade: usize) -> Vec<f32> {
    let mut out: Vec<f32> = Vec::new();
    let fade = fade.max(16);
    for piece in pieces {
        if piece.is_empty() {
            continue;
        }
        if out.is_empty() {
            out.extend_from_slice(piece);
            continue;
        }
        let overlap = fade.min(out.len()).min(piece.len());
        let base = out.len() - overlap;
        for i in 0..overlap {
            let t = (i as f32 + 1.0) / (overlap as f32 + 1.0);
            out[base + i] = out[base + i] * (1.0 - t) + piece[i] * t;
        }
        out.extend_from_slice(&piece[overlap..]);
    }
    out
}

/// 裁掉首尾的近似静音（20 ms 帧，低于峰值 2% 视为静音），保留 30 ms 余量。
fn trim_silence(input: &[f32], sr: u32) -> Vec<f32> {
    if input.len() < 4 {
        return input.to_vec();
    }
    let frame = ((sr as usize) / 50).max(32);
    let peak = input.iter().fold(0.0f32, |a, b| a.max(b.abs()));
    if peak < 1e-5 {
        return input.to_vec();
    }
    let thr = peak * 0.02;
    let frames = input.len() / frame;
    let mut first = 0usize;
    let mut last = frames;
    for i in 0..frames {
        let seg = &input[i * frame..(i + 1) * frame];
        if seg.iter().any(|s| s.abs() > thr) {
            first = i;
            break;
        }
    }
    for i in (0..frames).rev() {
        let seg = &input[i * frame..(i + 1) * frame];
        if seg.iter().any(|s| s.abs() > thr) {
            last = i + 1;
            break;
        }
    }
    if last <= first {
        return input.to_vec();
    }
    let pad = frame / 2; // 15 ms
    let start = (first * frame).saturating_sub(pad);
    let end = ((last * frame) + pad).min(input.len());
    input[start..end].to_vec()
}

/// 升降调：改变播放速率（音高与时长一起变），再用 OLA 把时长拉回来。
/// 这不是真正的共振峰保持算法，人声会随音高略微「卡通化」，所以默认关闭。
fn pitch_shift(input: &[f32], sr: u32, semitones: f64) -> Vec<f32> {
    if semitones.abs() < 0.05 || input.is_empty() {
        return input.to_vec();
    }
    let p = 2f64.powf(semitones / 12.0);
    let from = ((sr as f64) * p).clamp(4_000.0, 192_000.0) as u32;
    let resampled = crate::acoustic::resample_linear(input, from, sr);
    let target = input.len();
    let ratio = (resampled.len() as f64 / target.max(1) as f64).clamp(0.45, 2.2);
    ola_mono(&resampled, target, ratio)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn trim_silence_keeps_content_edges() {
        let sr = 8_000u32;
        let mut data = vec![0.0f32; 4_000];
        for i in 1_000..2_000 {
            data[i] = 0.5;
        }
        let trimmed = trim_silence(&data, sr);
        // 保留 15 ms 余量：1000 帧减去 pad（8000/50/2 = 80），尾部同理。
        assert!(trimmed.len() < data.len());
        assert!(trimmed.len() > 900);
        assert!(trimmed.iter().any(|s| s.abs() > 0.4));
    }

    #[test]
    fn ola_stretch_fills_target() {
        // 输入 2 秒、目标 1 秒：压缩后整段都要有内容，不能掉成静音。
        let input: Vec<f32> = (0..16_000)
            .map(|i| (i as f32 * 0.05).sin() * 0.6)
            .collect();
        let ratio = input.len() as f64 / 8_000.0;
        let out = ola_mono(&input, 8_000, ratio);
        assert_eq!(out.len(), 8_000);
        let tail_energy: f32 = out[7_000..].iter().map(|s| s.abs()).sum();
        assert!(tail_energy > 1.0, "尾部不应为静音，实际 {tail_energy}");
    }

    #[test]
    fn concat_crossfade_keeps_level_and_length() {
        // 同相信号交叉淡化后电平必须是 1.0，不能被窗函数削出一个凹陷。
        let a = vec![1.0f32; 1_000];
        let b = vec![1.0f32; 1_000];
        let out = concat_crossfade(&[a, b], 100);
        assert_eq!(out.len(), 1_900);
        for s in &out {
            assert!((*s - 1.0).abs() < 1e-4, "电平被削到 {s}");
        }
        // 反相信号在交接处应当是平滑过渡（线性经过 0），不会跳变。
        let c = vec![1.0f32; 500];
        let d = vec![-1.0f32; 500];
        let mixed = concat_crossfade(&[c, d], 100);
        assert_eq!(mixed.len(), 900);
        let seam = &mixed[450..460];
        assert!(seam.iter().all(|s| s.abs() < 0.6), "交接过陡：{seam:?}");
    }

    #[test]
    fn mel_output_detection() {
        let mut spec = OnnxSpec {
            n_mels: 4,
            ..Default::default()
        };
        spec.vocoder_file = "voc.onnx".to_string();
        assert!(is_mel_output(&[1, 4, 32], &spec));
        assert!(is_mel_output(&[1, 32, 4], &spec));
        assert!(!is_mel_output(&[1, 1, 32], &spec));
        assert!(!is_mel_output(&[1, 4, 32], &OnnxSpec::default()));
    }
}
