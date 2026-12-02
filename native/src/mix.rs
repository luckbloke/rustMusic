//! 云端 TTS 人声混音：把逐行语音对齐到旋律时间轴，叠加到伴奏母带上。

use std::f64::consts::PI;

use crate::encode::{self, DecodedAudio};
use crate::text::sanitize_filename;

#[derive(Debug, Clone)]
pub struct TtsLine {
    pub path: String,
    pub start: f64,
    pub end: f64,
}

pub struct MixResult {
    pub path: String,
    pub size_bytes: u64,
    pub duration_secs: f64,
}

pub struct StemResult {
    pub path: String,
    pub size_bytes: u64,
    pub duration_secs: f64,
    pub lines: usize,
}

/// 帧级 OLA 时间伸缩：保持音高，只改变时长。
///
/// `ratio` = 输入帧数 / 目标帧数；比值大于 1 说明输入偏长，读入步进要相应变大。
/// 叠加时同时累加窗和做归一化，否则边界与不整除步进处会出现音量凹陷。
fn ola_fit(input: &[f32], target_frames: usize, ratio: f64) -> Vec<f32> {
    let in_frames = input.len() / 2;
    let mut out = vec![0.0f32; target_frames * 2];
    if in_frames == 0 || target_frames == 0 {
        return out;
    }
    let mut wsum = vec![0.0f32; target_frames];
    let frame = 1024usize.min(in_frames.max(64));
    let hop_out = frame / 2;
    let hop_in = ((hop_out as f64 * ratio.clamp(0.25, 4.0)) as usize).max(1);
    let mut window = vec![0.0f32; frame];
    for (i, w) in window.iter_mut().enumerate() {
        *w = (0.5 - 0.5 * (2.0 * PI * i as f64 / frame as f64).cos()) as f32;
    }
    let mut pos_in = 0usize;
    let mut pos_out = 0usize;
    while pos_out + frame <= target_frames && pos_in + frame <= in_frames {
        for k in 0..frame {
            let i = (pos_in + k) * 2;
            let o = (pos_out + k) * 2;
            out[o] += input[i] * window[k];
            out[o + 1] += input[i + 1] * window[k];
            wsum[pos_out + k] += window[k];
        }
        pos_in += hop_in;
        pos_out += hop_out;
    }
    for f in 0..target_frames {
        if wsum[f] > 1e-3 {
            let inv = 1.0 / wsum[f];
            out[f * 2] *= inv;
            out[f * 2 + 1] *= inv;
        }
    }
    // 尾部残余按 1:1 补齐，避免静音尾巴。
    if pos_out < target_frames && pos_in < in_frames {
        let n = (target_frames - pos_out).min(in_frames - pos_in);
        for k in 0..n {
            out[(pos_out + k) * 2] = input[(pos_in + k) * 2];
            out[(pos_out + k) * 2 + 1] = input[(pos_in + k) * 2 + 1];
        }
    }
    out
}

fn frame_count(samples: &[f32]) -> usize {
    samples.len() / 2
}

fn rms(samples: &[f32]) -> f32 {
    if samples.is_empty() {
        return 0.0;
    }
    let mut sum = 0.0f64;
    for s in samples {
        sum += (*s as f64) * (*s as f64);
    }
    (sum / samples.len() as f64).sqrt() as f32
}

pub fn mix_tts(
    master_path: &str,
    out_dir: &str,
    title: &str,
    lines: &[TtsLine],
    gain: f32,
    stamp: u64,
) -> Result<MixResult, String> {
    const SR: u32 = 44_100;
    let master = encode::decode_audio(master_path)?;
    let mut mix = encode::to_stereo(&master, SR);
    let total = frame_count(&mix);

    for line in lines {
        let path = line.path.trim();
        if path.is_empty() {
            continue;
        }
        let decoded: DecodedAudio = match encode::decode_audio(path) {
            Ok(v) => v,
            Err(_) => continue,
        };
        let vocal = encode::to_stereo(&decoded, SR);
        let target_frames =
            (((line.end - line.start).max(0.35)) * SR as f64).round() as usize;
        if target_frames < 64 {
            continue;
        }
        let ratio = frame_count(&vocal) as f64 / target_frames as f64;
        let ratio = ratio.clamp(0.6, 1.6);
        let mut fitted = ola_fit(&vocal, target_frames, ratio);

        // 电平统一到约 -18 dBFS，再做轻微限幅。
        let level = rms(&fitted).max(0.0005);
        let target_level = 0.13f32 * gain.clamp(0.2, 3.0);
        let g = (target_level / level).clamp(0.25, 3.5);
        for s in fitted.iter_mut() {
            *s = (*s * g).tanh() * 0.98;
        }

        let start = (line.start.max(0.0) * SR as f64).round() as usize;
        let fade = ((0.014 * SR as f64) as usize).max(1);
        let len = fitted.len() / 2;
        for i in 0..len {
            let idx = start + i;
            if idx >= total {
                break;
            }
            let mut w = 1.0f32;
            if i < fade {
                w *= i as f32 / fade as f32;
            }
            if i + fade > len {
                w *= (len - i) as f32 / fade as f32;
            }
            mix[idx * 2] += fitted[i * 2] * w;
            mix[idx * 2 + 1] += fitted[i * 2 + 1] * w;
        }
    }

    // 母线：软限幅 + 峰值归一化。
    let mut peak = 0.0f32;
    for s in mix.iter_mut() {
        *s = (*s * 1.1).tanh() / 1.1f32.tanh();
        peak = peak.max(s.abs());
    }
    let norm = if peak > 0.001 { 0.94 / peak } else { 1.0 };
    for s in mix.iter_mut() {
        *s = (*s * norm).clamp(-1.0, 1.0);
    }

    let mp3 = encode::encode_mp3(&mix, SR, 192)?;
    let duration = mix.len() as f64 / 2.0 / SR as f64;
    let tag = encode::id3_tag(
        title,
        "声澜 AI · TTS 人声",
        &format!("{} · 云端人声混音", title),
        "AI",
        (duration * 1000.0) as u64,
    );
    std::fs::create_dir_all(out_dir)
        .map_err(|e| format!("cannot create {out_dir}: {e}"))?;
    let file_name = format!(
        "{}_tts_{}.mp3",
        sanitize_filename(title),
        stamp % 1_000_000
    );
    let path = std::path::Path::new(out_dir).join(&file_name);
    let mut bytes = Vec::with_capacity(tag.len() + mp3.len());
    bytes.extend_from_slice(&tag);
    bytes.extend_from_slice(&mp3);
    std::fs::write(&path, &bytes).map_err(|e| format!("cannot write: {e}"))?;
    Ok(MixResult {
        path: path.to_string_lossy().to_string(),
        size_bytes: bytes.len() as u64,
        duration_secs: duration,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn stereo_ramp(frames: usize) -> Vec<f32> {
        let mut v = Vec::with_capacity(frames * 2);
        for i in 0..frames {
            let x = ((i as f64 / 100.0).sin() * 0.4) as f32;
            v.push(x);
            v.push(x);
        }
        v
    }

    #[test]
    fn ola_fit_keeps_target_length_and_tail() {
        let frames = 40_000;
        let input = stereo_ramp(frames);
        let out = ola_fit(&input, frames, 1.0);
        assert_eq!(out.len(), frames * 2);
        // 尾部 100 ms 不能塌成静音：OLA 的残余补齐曾经漏掉这一段，
        // 表现为「TTS 明明不短，成品末尾却多出一截空白」。
        let tail = &out[(frames - 4410) * 2..];
        let level = rms(tail);
        assert!(level > 0.05, "尾部电平只有 {level:.3}");
    }

    #[test]
    fn ola_fit_short_input_fills_prefix_only() {
        // 输入只有目标的一半：ratio 夹到 0.6，能拉长但不能凭空补满，
        // 尾部留白是预期行为（这说明停顿来自音频不够长，而不是被裁掉）。
        let out = ola_fit(&stereo_ramp(20_000), 40_000, 0.5);
        assert_eq!(out.len(), 80_000);
        let head = rms(&out[0..20_000]);
        assert!(head > 0.05);
    }
}

/// 把云端 TTS 的逐行音频按时间轴拼成一条完整的人声分轨（WAV）。
///
/// 与 `mix_tts` 的区别：不混入伴奏，输出可拖进 DAW 的独立人声轨；
/// 所有行共享同一条时间轴，因此与母带/伴奏逐样本对齐。
pub fn assemble_tts_stem(
    lines: &[TtsLine],
    out_dir: &str,
    title: &str,
    duration_secs: f64,
    gain: f32,
    _stamp: u64,
) -> Result<StemResult, String> {
    const SR: u32 = 44_100;
    let last_end = lines
        .iter()
        .map(|l| l.end.max(0.0))
        .fold(0.0f64, f64::max);
    let total_secs = duration_secs.max(last_end + 0.5).max(1.0);
    let total_frames = (total_secs * SR as f64).round() as usize;
    let mut mix = vec![0.0f32; total_frames * 2];
    let mut used = 0usize;

    for line in lines {
        if line.path.trim().is_empty() {
            continue;
        }
        let Ok(decoded) = encode::decode_audio(&line.path) else {
            continue;
        };
        let vocal = encode::to_stereo(&decoded, SR);
        let target_frames = (((line.end - line.start).max(0.35)) * SR as f64).round() as usize;
        if target_frames < 64 {
            continue;
        }
        let ratio = (frame_count(&vocal) as f64 / target_frames as f64).clamp(0.6, 1.6);
        let mut fitted = ola_fit(&vocal, target_frames, ratio);

        let level = rms(&fitted).max(0.0005);
        let target_level = 0.14f32 * gain.clamp(0.2, 3.0);
        let g = (target_level / level).clamp(0.25, 3.5);
        for s in fitted.iter_mut() {
            *s = (*s * g).tanh() * 0.98;
        }

        let start = (line.start.max(0.0) * SR as f64).round() as usize;
        let fade = ((0.012 * SR as f64) as usize).max(1);
        let len = fitted.len() / 2;
        for i in 0..len {
            let idx = start + i;
            if idx >= total_frames {
                break;
            }
            let mut w = 1.0f32;
            if i < fade {
                w *= i as f32 / fade as f32;
            }
            if i + fade > len {
                w *= (len - i) as f32 / fade as f32;
            }
            mix[idx * 2] += fitted[i * 2] * w;
            mix[idx * 2 + 1] += fitted[i * 2 + 1] * w;
        }
        used += 1;
    }

    if used == 0 {
        return Err("no usable tts lines for stem".to_string());
    }

    // 独立分轨留一点余量，峰值归一到 -2 dBFS 左右。
    let peak = mix.iter().fold(0.0f32, |a, b| a.max(b.abs()));
    if peak > 0.001 {
        let scale = 0.79 / peak;
        for s in mix.iter_mut() {
            *s = (*s * scale).clamp(-1.0, 1.0);
        }
    }

    std::fs::create_dir_all(out_dir).map_err(|e| format!("cannot create {out_dir}: {e}"))?;
    let name = format!("{}_tts_vocal.wav", sanitize_filename(title));
    let path = std::path::Path::new(out_dir).join(&name);
    encode::write_wav(&path.to_string_lossy(), &mix, SR)?;
    let size_bytes = std::fs::metadata(&path).map(|m| m.len()).unwrap_or(0);
    Ok(StemResult {
        path: path.to_string_lossy().to_string(),
        size_bytes,
        duration_secs: total_frames as f64 / SR as f64,
        lines: used,
    })
}
