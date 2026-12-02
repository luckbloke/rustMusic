//! 声学前端：F0 提取与 mel 频谱，用于 So-VITS 类「声学模型 + 声码器」的输入。
//!
//! 这里的所有算法都是纯 Rust 实现，不依赖 FFTW / librosa：
//! - `fft` 是迭代式 radix-2 复数 FFT；
//! - `log_mel` 复刻 librosa 的 mel 三角滤波器组（HTK 频率刻度 + Slaney 面积归一）；
//! - `f0_contour` 是 YIN（累积均值归一化差分 + 抛物线插值），对清音返回 0。
//!
//! 归一化沿用 so-vits-svc 的训练侧约定：先按 `spec_min/spec_max` 裁剪，
//! 再线性映射到 `[-1, 1]`，这样导出的 ONNX 声学模型才能吃到分布正确的输入。

use std::f64::consts::PI;

/// 就地 radix-2 FFT。`re`/`im` 长度必须是 2 的幂。
pub fn fft(re: &mut [f32], im: &mut [f32]) {
    let n = re.len();
    if n <= 1 {
        return;
    }
    debug_assert!(n.is_power_of_two());
    // 位反转置换
    let mut j = 0usize;
    for i in 1..n {
        let mut bit = n >> 1;
        while j & bit != 0 {
            j ^= bit;
            bit >>= 1;
        }
        j |= bit;
        if i < j {
            re.swap(i, j);
            im.swap(i, j);
        }
    }
    let mut len = 2usize;
    while len <= n {
        let ang = -2.0 * PI / len as f64;
        let (wr, wi) = (ang.cos() as f32, ang.sin() as f32);
        let mut i = 0;
        while i < n {
            let mut cur_r = 1.0f32;
            let mut cur_i = 0.0f32;
            for k in 0..len / 2 {
                let (ur, ui) = (re[i + k], im[i + k]);
                let (vr, vi) = (
                    re[i + k + len / 2] * cur_r - im[i + k + len / 2] * cur_i,
                    re[i + k + len / 2] * cur_i + im[i + k + len / 2] * cur_r,
                );
                re[i + k] = ur + vr;
                im[i + k] = ui + vi;
                re[i + k + len / 2] = ur - vr;
                im[i + k + len / 2] = ui - vi;
                let next_r = cur_r * wr - cur_i * wi;
                cur_i = cur_r * wi + cur_i * wr;
                cur_r = next_r;
            }
            i += len;
        }
        len <<= 1;
    }
}

fn hann_window(n: usize) -> Vec<f32> {
    (0..n)
        .map(|i| (0.5 - 0.5 * (2.0 * PI * i as f64 / n as f64).cos()) as f32)
        .collect()
}

/// 短时傅里叶幅度谱，返回 `(数据, 帧数, 频点数)`，数据按 `frame * bins + bin` 排列。
pub fn stft_magnitude(samples: &[f32], n_fft: usize, hop: usize) -> (Vec<f32>, usize, usize) {
    let n_fft = n_fft.max(64).next_power_of_two();
    let hop = hop.max(1);
    let bins = n_fft / 2 + 1;
    if samples.len() < n_fft {
        return (vec![0.0; bins], 1, bins);
    }
    let window = hann_window(n_fft);
    let frames = (samples.len() - n_fft) / hop + 1;
    let mut out = vec![0.0f32; frames * bins];
    let mut re = vec![0.0f32; n_fft];
    let mut im = vec![0.0f32; n_fft];
    for f in 0..frames {
        let base = f * hop;
        for i in 0..n_fft {
            re[i] = samples[base + i] * window[i];
            im[i] = 0.0;
        }
        fft(&mut re, &mut im);
        for b in 0..bins {
            out[f * bins + b] = (re[b] * re[b] + im[b] * im[b]).sqrt();
        }
    }
    (out, frames, bins)
}

fn hz_to_mel(hz: f64) -> f64 {
    2595.0 * (1.0 + hz / 700.0).log10()
}

fn mel_to_hz(mel: f64) -> f64 {
    700.0 * (10f64.powf(mel / 2595.0) - 1.0)
}

/// librosa 风格的 mel 三角滤波器组（HTK 刻度 + Slaney 面积归一），返回 `(mels, bins)` 行优先。
pub fn mel_filterbank(sr: u32, n_fft: usize, n_mels: usize, fmin: f64, fmax: f64) -> (Vec<f32>, usize, usize) {
    let bins = n_fft / 2 + 1;
    let fmax = fmax.min(sr as f64 / 2.0);
    let mel_lo = hz_to_mel(fmin.max(0.0));
    let mel_hi = hz_to_mel(fmax);
    let mut edges = vec![0.0f64; n_mels + 2];
    for (i, e) in edges.iter_mut().enumerate() {
        let m = mel_lo + (mel_hi - mel_lo) * i as f64 / (n_mels + 1) as f64;
        *e = mel_to_hz(m);
    }
    let mut fb = vec![0.0f32; n_mels * bins];
    for m in 0..n_mels {
        let (left, center, right) = (edges[m], edges[m + 1], edges[m + 2]);
        let mut sum = 0.0f64;
        for b in 0..bins {
            let freq = b as f64 * sr as f64 / n_fft as f64;
            let mut w = 0.0f64;
            if freq > left && freq < center {
                w = (freq - left) / (center - left);
            } else if freq >= center && freq < right {
                w = (right - freq) / (right - center);
            }
            fb[m * bins + b] = w as f32;
            sum += w;
        }
        // Slaney 面积归一：每个滤波器响应之和为 1。
        if sum > 1e-9 {
            let scale = (2.0 / sum) as f32;
            for b in 0..bins {
                fb[m * bins + b] *= scale;
            }
        }
    }
    (fb, n_mels, bins)
}

/// 对数 mel 谱，返回 `(数据, 帧数, mel 数)`。
pub fn log_mel(
    samples: &[f32],
    sr: u32,
    n_fft: usize,
    hop: usize,
    n_mels: usize,
    fmin: f64,
    fmax: f64,
) -> (Vec<f32>, usize, usize) {
    let (mag, frames, bins) = stft_magnitude(samples, n_fft, hop);
    let n_fft = n_fft.max(64).next_power_of_two();
    let (fb, m, _b) = mel_filterbank(sr, n_fft, n_mels, fmin, fmax);
    let mut out = vec![0.0f32; frames * m];
    for f in 0..frames {
        for i in 0..m {
            let mut acc = 0.0f64;
            for b in 0..bins {
                acc += mag[f * bins + b] as f64 * fb[i * bins + b] as f64;
            }
            out[f * m + i] = (acc.max(1e-5)).ln() as f32;
        }
    }
    (out, frames, m)
}

/// so-vits 风格归一化：裁剪到 `[spec_min, spec_max]` 后映射到 `[-1, 1]`。
pub fn normalize_spec(mel: &mut [f32], spec_min: f32, spec_max: f32) {
    let span = (spec_max - spec_min).abs().max(1e-6);
    for v in mel.iter_mut() {
        let clipped = v.clamp(spec_min.min(spec_max), spec_max.max(spec_min));
        *v = (clipped - spec_min) / span * 2.0 - 1.0;
    }
}

/// YIN 基频轮廓。清音与静音返回 0。
pub fn f0_contour(samples: &[f32], sr: u32, hop: usize, fmin: f64, fmax: f64) -> Vec<f32> {
    let tau_min = (sr as f64 / fmax.max(20.0)).floor().max(2.0) as usize;
    let tau_max = (sr as f64 / fmin.max(20.0)).ceil().min((samples.len() / 2) as f64) as usize;
    if tau_max <= tau_min + 2 {
        return Vec::new();
    }
    let hop = hop.max(1);
    let frames = samples.len().saturating_sub(tau_max) / hop + 1;
    let mut out = vec![0.0f32; frames];
    let mut diff = vec![0.0f64; tau_max + 1];
    for f in 0..frames {
        let base = f * hop;
        let window = tau_max + 1;
        if base + window * 2 > samples.len() {
            break;
        }
        // 差分函数
        diff[0] = 0.0;
        for tau in 1..=tau_max {
            let mut sum = 0.0f64;
            for i in 0..window {
                let d = samples[base + i] as f64 - samples[base + i + tau] as f64;
                sum += d * d;
            }
            diff[tau] = sum;
        }
        // 累积均值归一化
        let mut running = 0.0f64;
        let mut cmnd = vec![0.0f64; tau_max + 1];
        for tau in 1..=tau_max {
            running += diff[tau];
            cmnd[tau] = if running > 1e-12 {
                diff[tau] * tau as f64 / running
            } else {
                1.0
            };
        }
        let mut best = 0usize;
        let mut found = false;
        for tau in tau_min..=tau_max {
            if cmnd[tau] < 0.15 {
                // 找到局部最低点
                let mut t = tau;
                while t + 1 <= tau_max && cmnd[t + 1] < cmnd[t] {
                    t += 1;
                }
                best = t;
                found = true;
                break;
            }
        }
        if !found {
            out[f] = 0.0;
            continue;
        }
        // 抛物线插值
        let a = cmnd[best - 1];
        let b = cmnd[best];
        let c = cmnd.get(best + 1).copied().unwrap_or(b);
        let denom = a - 2.0 * b + c;
        let shift = if denom.abs() > 1e-9 {
            0.5 * (a - c) / denom
        } else {
            0.0
        };
        let tau = best as f64 + shift.clamp(-1.0, 1.0);
        out[f] = if tau > 0.0 { (sr as f64 / tau) as f32 } else { 0.0 };
    }
    out
}

/// 线性重采样（模型采样率 → 工程采样率）。对歌声足够，且零依赖。
pub fn resample_linear(input: &[f32], from_sr: u32, to_sr: u32) -> Vec<f32> {
    if from_sr == to_sr || input.is_empty() {
        return input.to_vec();
    }
    let ratio = to_sr as f64 / from_sr as f64;
    let out_len = ((input.len() as f64) * ratio).round().max(1.0) as usize;
    let mut out = vec![0.0f32; out_len];
    for (i, o) in out.iter_mut().enumerate() {
        let src = i as f64 / ratio;
        let idx = src.floor() as usize;
        let frac = (src - idx as f64) as f32;
        let a = input.get(idx).copied().unwrap_or(0.0);
        let b = input.get(idx + 1).copied().unwrap_or(a);
        *o = a + (b - a) * frac;
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sine(freq: f64, sr: u32, secs: f64) -> Vec<f32> {
        let n = (sr as f64 * secs) as usize;
        (0..n)
            .map(|i| (2.0 * PI * freq * i as f64 / sr as f64).sin() as f32 * 0.5)
            .collect()
    }

    #[test]
    fn fft_peak_matches_input_frequency() {
        let sr = 16_000u32;
        let sig = sine(440.0, sr, 0.2);
        let (mag, frames, bins) = stft_magnitude(&sig, 1024, 256);
        assert!(frames > 0);
        let mut best = 0usize;
        for b in 0..bins {
            if mag[b] > mag[best] {
                best = b;
            }
        }
        let freq = best as f64 * sr as f64 / 1024.0;
        assert!((freq - 440.0).abs() < 20.0, "peak {freq} Hz");
    }

    #[test]
    fn yin_tracks_pitch_on_sine() {
        let sr = 16_000u32;
        let sig = sine(220.0, sr, 0.3);
        let f0 = f0_contour(&sig, sr, 160, 80.0, 500.0);
        let voiced: Vec<f32> = f0.iter().copied().filter(|v| *v > 0.0).collect();
        assert!(!voiced.is_empty(), "no voiced frames");
        let mean: f32 = voiced.iter().sum::<f32>() / voiced.len() as f32;
        assert!((mean - 220.0).abs() < 8.0, "mean f0 {mean}");
    }

    #[test]
    fn log_mel_has_expected_shape_and_is_finite() {
        let sr = 22_050u32;
        let sig = sine(330.0, sr, 0.25);
        let (mel, frames, mels) = log_mel(&sig, sr, 1024, 256, 80, 40.0, 11_000.0);
        assert_eq!(mels, 80);
        assert!(frames > 10);
        assert_eq!(mel.len(), frames * mels);
        assert!(mel.iter().all(|v| v.is_finite()));
    }

    #[test]
    fn normalize_spec_maps_into_range() {
        let mut spec = vec![-20.0f32, -10.0, 0.0, 10.0];
        normalize_spec(&mut spec, -12.0, 2.0);
        assert!(spec.iter().all(|v| (-1.0..=1.0).contains(v)), "{spec:?}");
        assert!((spec[0] + 1.0).abs() < 1e-5);
        assert!((spec[3] - 1.0).abs() < 1e-5);
    }

    #[test]
    fn resample_changes_length_proportionally() {
        let sig = sine(200.0, 32_000, 0.1);
        let out = resample_linear(&sig, 32_000, 44_100);
        let expect = (sig.len() as f64 * 44_100.0 / 32_000.0).round() as usize;
        assert!((out.len() as i64 - expect as i64).abs() <= 1);
    }
}
