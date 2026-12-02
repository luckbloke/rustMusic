use std::f64::consts::PI;

use crate::plan::{SongPlan, StyleProfile};
use crate::rng::Rng;
use crate::text::SectionKind;

pub struct RenderOutput {
    pub pcm: Vec<f32>,
    pub waveform: Vec<f32>,
    pub peak: f32,
    pub duration_secs: f64,
    /// 人声引擎的实际状态（ONNX 失败回退时写明原因）。
    pub voice_status: String,
}

/// 分轨导出的分组开关。
#[derive(Debug, Clone, Copy)]
pub struct RenderMask {
    pub drums: bool,
    pub bass: bool,
    pub chords: bool,
    pub lead: bool,
    pub voice: bool,
}

impl RenderMask {
    pub const fn all() -> Self {
        Self {
            drums: true,
            bass: true,
            chords: true,
            lead: true,
            voice: true,
        }
    }

    pub const fn none() -> Self {
        Self {
            drums: false,
            bass: false,
            chords: false,
            lead: false,
            voice: false,
        }
    }

    pub fn only(group: &str) -> Option<Self> {
        let mut mask = Self::none();
        match group {
            "drums" => mask.drums = true,
            "bass" => mask.bass = true,
            "chords" => mask.chords = true,
            "lead" => mask.lead = true,
            "vocal" | "voice" => mask.voice = true,
            _ => return None,
        }
        Some(mask)
    }
}

pub(crate) struct StereoBuffer {
    pub(crate) sr: f64,
    /// 当前写入轨道的音量（由 `TrackGain` 在渲染前设置），用于实现调音台推子。
    pub(crate) track_gain: f32,
    l: Vec<f32>,
    r: Vec<f32>,
    send: Vec<f32>,
}

impl StereoBuffer {
    pub(crate) fn new(sr: f64, seconds: f64) -> Self {
        let n = ((seconds * sr).ceil() as usize).saturating_add(2);
        Self {
            sr,
            track_gain: 1.0,
            l: vec![0.0; n],
            r: vec![0.0; n],
            send: vec![0.0; n],
        }
    }

    pub(crate) fn set_track_gain(&mut self, gain: f32) {
        self.track_gain = gain.clamp(0.0, 2.0);
    }

    pub(crate) fn add<F: FnMut(f64) -> f32>(
        &mut self,
        start_sec: f64,
        dur_sec: f64,
        pan: f32,
        gain: f32,
        send: f32,
        mut f: F,
    ) {
        if dur_sec <= 0.0 || gain <= 0.0 || self.track_gain <= 0.0 {
            return;
        }
        let start = (start_sec * self.sr).round().max(0.0) as usize;
        let len = (dur_sec * self.sr).ceil() as usize;
        let pan = pan.clamp(-1.0, 1.0);
        let gl = if pan <= 0.0 { 1.0 } else { 1.0 - pan };
        let gr = if pan >= 0.0 { 1.0 } else { 1.0 + pan };
        let track = self.track_gain;
        for i in 0..len {
            let idx = start + i;
            if idx >= self.l.len() {
                break;
            }
            let t = i as f64 / self.sr;
            let sample = f(t);
            if !sample.is_finite() {
                continue;
            }
            let s = sample * gain * track;
            self.l[idx] += s * gl;
            self.r[idx] += s * gr;
            if send > 0.0 {
                self.send[idx] += s * send;
            }
        }
    }

    pub(crate) fn add_stereo<F: FnMut(f64) -> (f32, f32)>(
        &mut self,
        start_sec: f64,
        dur_sec: f64,
        pan: f32,
        gain: f32,
        send: f32,
        mut f: F,
    ) {
        if dur_sec <= 0.0 || gain <= 0.0 || self.track_gain <= 0.0 {
            return;
        }
        let start = (start_sec * self.sr).round().max(0.0) as usize;
        let len = (dur_sec * self.sr).ceil() as usize;
        let pan = pan.clamp(-1.0, 1.0);
        let gl = if pan <= 0.0 { 1.0 } else { 1.0 - pan };
        let gr = if pan >= 0.0 { 1.0 } else { 1.0 + pan };
        let track = self.track_gain;
        for i in 0..len {
            let idx = start + i;
            if idx >= self.l.len() {
                break;
            }
            let t = i as f64 / self.sr;
            let (a, b) = f(t);
            if !a.is_finite() || !b.is_finite() {
                continue;
            }
            let (a, b) = (a * gain * track, b * gain * track);
            self.l[idx] += a * gl;
            self.r[idx] += b * gr;
            if send > 0.0 {
                self.send[idx] += (a + b) * 0.5 * send;
            }
        }
    }
    /// 直接混入一段已经渲染好的单声道样本（ONNX 歌声走这条路）。
    ///
    /// 与 `add`/`add_stereo` 的区别：采样点来自外部缓冲而不是闭包，
    /// 但推子、声像、混响发送与首尾淡化语义保持一致。
    pub(crate) fn add_mono_slice(
        &mut self,
        start_sec: f64,
        pan: f32,
        gain: f32,
        send: f32,
        samples: &[f32],
    ) {
        if gain <= 0.0 || self.track_gain <= 0.0 || samples.is_empty() {
            return;
        }
        let start = (start_sec * self.sr).round().max(0.0) as usize;
        let pan = pan.clamp(-1.0, 1.0);
        let gl = if pan <= 0.0 { 1.0 } else { 1.0 - pan };
        let gr = if pan >= 0.0 { 1.0 } else { 1.0 + pan };
        let track = self.track_gain;
        let fade = ((0.006 * self.sr) as usize).max(1);
        let len = samples.len();
        for (i, raw) in samples.iter().enumerate() {
            let idx = start + i;
            if idx >= self.l.len() {
                break;
            }
            if !raw.is_finite() {
                continue;
            }
            let mut w = 1.0f32;
            if i < fade {
                w *= i as f32 / fade as f32;
            }
            if i + fade > len {
                w *= (len - i) as f32 / fade as f32;
            }
            let s = raw * w * gain * track;
            self.l[idx] += s * gl;
            self.r[idx] += s * gr;
            if send > 0.0 {
                self.send[idx] += s * send;
            }
        }
    }
}

#[inline]
fn midi_freq(midi: f64) -> f64 {
    440.0 * 2f64.powf((midi - 69.0) / 12.0)
}

#[inline]
fn env_ad(t: f64, dur: f64, attack: f64, release: f64) -> f64 {
    if t < 0.0 || t > dur {
        return 0.0;
    }
    let a = if attack > 0.0 { (t / attack).min(1.0) } else { 1.0 };
    let r = if release > 0.0 {
        ((dur - t) / release).clamp(0.0, 1.0)
    } else {
        1.0
    };
    a * r
}

#[inline]
fn polyblep(t: f64, dt: f64) -> f64 {
    if dt <= 0.0 {
        return 0.0;
    }
    if t < dt {
        let x = t / dt;
        x + x - x * x - 1.0
    } else if t > 1.0 - dt {
        let x = (t - 1.0) / dt;
        x * x + x + x + 1.0
    } else {
        0.0
    }
}

#[inline]
fn white(rng: &mut Rng) -> f32 {
    rng.next_f32() * 2.0 - 1.0
}

fn add_kick(buf: &mut StereoBuffer, start: f64, gain: f32, seed: u64) {
    let sr = buf.sr;
    let mut phase = 0.0f64;
    let mut rng = Rng::new(seed);
    buf.add(start, 0.5, 0.0, gain, 0.12, move |t| {
        let f = 44.0 + 108.0 * (-t * 30.0).exp();
        phase += 2.0 * PI * f / sr;
        let body = phase.sin() * (-t * 7.0).exp();
        let click = if t < 0.012 {
            white(&mut rng) * (1.0 - t / 0.012) as f32 * 0.32
        } else {
            0.0
        };
        ((body * 0.95) as f32 + click).tanh() * 0.95
    });
}

fn add_snare(buf: &mut StereoBuffer, start: f64, gain: f32, seed: u64) {
    let sr = buf.sr;
    let mut rng = Rng::new(seed);
    let mut low = 0.0f32;
    let mut band = 0.0f32;
    let f = (2.0 * (PI * 1800.0 / sr).sin()) as f32;
    let q = 0.9f32;
    buf.add(start, 0.42, 0.0, gain, 0.32, move |t| {
        let n = white(&mut rng);
        let high = n - low - q * band;
        band += f * high;
        low += f * band;
        let noise = band * (-t * 17.0).exp() as f32;
        let body = (2.0 * PI * 185.0 * t).sin() as f32 * (-t * 22.0).exp() as f32 * 0.42;
        (noise * 0.9 + body).tanh()
    });
}

fn add_clap(buf: &mut StereoBuffer, start: f64, gain: f32, seed: u64) {
    let sr = buf.sr;
    let mut rng = Rng::new(seed);
    let mut low = 0.0f32;
    let mut band = 0.0f32;
    let f = (2.0 * (PI * 1200.0 / sr).sin()) as f32;
    buf.add(start, 0.32, 0.0, gain, 0.22, move |t| {
        let n = white(&mut rng);
        let high = n - low - 0.8 * band;
        band += f * high;
        low += f * band;
        let mut env = 0.0f64;
        for d in [0.0, 0.011, 0.022] {
            if t >= d {
                env += (-(t - d) * 120.0).exp() * if d == 0.0 { 1.0 } else { 0.65 };
            }
        }
        (band * env as f32 * 0.9).tanh()
    });
}

fn add_hat(buf: &mut StereoBuffer, start: f64, gain: f32, open: bool, seed: u64) {
    let sr = buf.sr;
    let mut rng = Rng::new(seed);
    let mut low = 0.0f32;
    let a = (1.0 - (-2.0 * PI * 7000.0 / sr).exp()) as f32;
    let decay = if open { 16.0 } else { 70.0 };
    buf.add(start, if open { 0.35 } else { 0.12 }, 0.18, gain, 0.08, move |t| {
        let n = white(&mut rng);
        low += a * (n - low);
        let hp = n - low;
        hp * (-t * decay).exp() as f32
    });
}

fn add_tambourine(buf: &mut StereoBuffer, start: f64, gain: f32, seed: u64) {
    let sr = buf.sr;
    let mut rng = Rng::new(seed);
    let mut low = 0.0f32;
    let a = (1.0 - (-2.0 * PI * 6000.0 / sr).exp()) as f32;
    buf.add(start, 0.16, -0.25, gain, 0.1, move |t| {
        let n = white(&mut rng);
        low += a * (n - low);
        let hp = n - low;
        hp * (-t * 28.0).exp() as f32
    });
}

fn add_crash(buf: &mut StereoBuffer, start: f64, gain: f32, seed: u64) {
    let sr = buf.sr;
    let mut rng = Rng::new(seed);
    let mut low = 0.0f32;
    let a = (1.0 - (-2.0 * PI * 4500.0 / sr).exp()) as f32;
    buf.add_stereo(start, 1.8, 0.0, gain, 0.42, move |t| {
        let n = white(&mut rng);
        low += a * (n - low);
        let hp = n - low;
        let env = (-t * 2.2).exp() as f32;
        let s = hp * env;
        (s * 1.1, s * 0.95)
    });
}

fn add_bass(buf: &mut StereoBuffer, start: f64, dur: f64, midi: i32, gain: f32, seed: u64) {
    let sr = buf.sr;
    let freq = midi_freq(midi as f64);
    let dt = freq / sr;
    let mut phase = 0.0f64;
    let mut low = 0.0f64;
    let mut rng = Rng::new(seed);
    buf.add(start, dur, 0.0, gain, 0.0, move |t| {
        phase = (phase + dt).fract();
        let saw = 2.0 * phase - 1.0 - polyblep(phase, dt);
        let sub = (2.0 * PI * freq * 0.5 * t).sin();
        let cutoff = 170.0 + 420.0 * (-t * 5.0).exp();
        let a = 1.0 - (-2.0 * PI * cutoff / sr).exp();
        low += a * (saw - low);
        let env = env_ad(t, dur, 0.008, 0.09) * (0.85 + 0.15 * (-t * 2.5).exp());
        let click = if t < 0.006 { white(&mut rng) * 0.06 } else { 0.0 };
        ((low * 0.78 + sub * 0.42) * env + click as f64) as f32
    });
}

fn add_pluck(buf: &mut StereoBuffer, start: f64, dur: f64, midi: i32, gain: f32, pan: f32, seed: u64) {
    let freq = midi_freq(midi as f64);
    let mut rng = Rng::new(seed);
    let attack = 0.004;
    buf.add(start, dur, pan, gain, 0.14, move |t| {
        let mut sum = 0.0f64;
        for k in 1..=6 {
            let amp = 1.0 / (k as f64).powf(1.25);
            let decay = (-t * (2.2 + k as f64 * 0.85)).exp();
            sum += (2.0 * PI * freq * k as f64 * t).sin() * amp * decay;
        }
        let env = (t / attack).min(1.0) * (-t * 1.6).exp();
        let noise = if t < 0.006 { white(&mut rng) * 0.05 } else { 0.0 };
        (sum * env * 0.55) as f32 + noise
    });
}

fn add_pad(buf: &mut StereoBuffer, start: f64, dur: f64, midi: i32, gain: f32, pan: f32, seed: u64) {
    let sr = buf.sr;
    let freq = midi_freq(midi as f64);
    let mut p1 = 0.0f64;
    let mut p2 = 0.0f64;
    let mut p3 = 0.0f64;
    let mut lp_l = 0.0f64;
    let mut lp_r = 0.0f64;
    let dt1 = freq * 0.9965 / sr;
    let dt2 = freq * 1.0035 / sr;
    let dt3 = freq * 0.9990 / sr;
    let a = 1.0 - (-2.0 * PI * 1500.0 / sr).exp();
    let mut rng = Rng::new(seed);
    buf.add_stereo(start, dur, pan, gain, 0.55, move |t| {
        p1 = (p1 + dt1).fract();
        p2 = (p2 + dt2).fract();
        p3 = (p3 + dt3).fract();
        let s1 = 2.0 * p1 - 1.0 - polyblep(p1, dt1);
        let s2 = 2.0 * p2 - 1.0 - polyblep(p2, dt2);
        let s3 = 2.0 * p3 - 1.0 - polyblep(p3, dt3);
        let mono = s1 * 0.45 + s2 * 0.33 + s3 * 0.22;
        lp_l += a * (mono - lp_l);
        lp_r += a * (mono * 0.985 - lp_r);
        let env = env_ad(t, dur, 0.55, 0.75) * 0.13;
        let hiss = white(&mut rng) * 0.0015;
        ((lp_l * env + hiss as f64) as f32, (lp_r * env * 0.98) as f32)
    });
}

fn add_lead(
    buf: &mut StereoBuffer,
    start: f64,
    dur: f64,
    midi: i32,
    gain: f32,
    pan: f32,
    seed: u64,
) {
    let sr = buf.sr;
    let freq = midi_freq(midi as f64);
    let mut phase = 0.0f64;
    let mut rng = Rng::new(seed);
    buf.add(start, dur, pan, gain, 0.28, move |t| {
        let vibrato = if t > 0.12 {
            (0.14 * (2.0 * PI * 5.3 * t).sin() * ((t - 0.12) / 0.18).min(1.0)).exp2()
        } else {
            1.0
        };
        let glide = 1.0 - 0.012 * (-t * 55.0).exp();
        let f = freq * vibrato * glide;
        phase += 2.0 * PI * f / sr;
        let p = phase;
        let mut sum = 0.0f64;
        for (k, amp) in [(1.0, 1.0), (2.0, 0.32), (3.0, 0.17), (4.0, 0.08), (5.0, 0.04)] {
            sum += (p * k).sin() * amp;
        }
        let breath = white(&mut rng) * 0.012;
        let env = env_ad(t, dur, 0.028, 0.09);
        let tone = (sum * 0.42 + breath as f64) * env;
        tone.tanh() as f32
    });
}

fn add_noise_sweep(buf: &mut StereoBuffer, start: f64, dur: f64, gain: f32, seed: u64) {
    let sr = buf.sr;
    let mut rng = Rng::new(seed);
    let mut low = 0.0f32;
    buf.add_stereo(start, dur, 0.0, gain, 0.15, move |t| {
        let n = white(&mut rng);
        let p = (t / dur).clamp(0.0, 1.0);
        let cutoff = 250.0 + 7500.0 * p * p;
        let a = (1.0 - (-2.0 * PI * cutoff / sr).exp()) as f32;
        low += a * (n - low);
        let env = if p < 0.9 { p / 0.9 } else { (1.0 - p) / 0.1 };
        let s = low * env as f32;
        (s, s * 0.92)
    });
}

fn add_reverb(l: &mut [f32], r: &mut [f32], send: &[f32], sr: f64, amount: f32) {
    if amount <= 0.0 {
        return;
    }
    let scale = sr / 44100.0;
    let comb_delays = [1557usize, 1617, 1491, 1422, 1277, 1356];
    let ap_delays = [225usize, 556, 441, 341];
    let mut combs: Vec<Comb> = comb_delays
        .iter()
        .map(|d| Comb::new(((*d as f64) * scale).max(1.0) as usize, 0.76, 0.25))
        .collect();
    let mut allpasses: Vec<Allpass> = ap_delays
        .iter()
        .map(|d| Allpass::new(((*d as f64) * scale).max(1.0) as usize, 0.5))
        .collect();
    for i in 0..l.len().min(send.len()) {
        let input = send[i];
        if input == 0.0 {
            continue;
        }
        let mut wet = 0.0;
        for c in combs.iter_mut() {
            wet += c.process(input);
        }
        wet *= 0.17;
        for ap in allpasses.iter_mut() {
            wet = ap.process(wet);
        }
        l[i] += wet * amount;
        r[i] += wet * amount * 0.92;
    }
}

/// 立体声乒乓延迟：右声道反馈到左、左反馈到右，带一阶高频衰减。
fn add_delay(l: &mut [f32], r: &mut [f32], send: &[f32], sr: f64, amount: f32, bpm: f64) {
    if amount <= 0.0 {
        return;
    }
    // 附点八分音符，比较接近流行歌的人声/主奏延迟。
    let delay_secs = (0.75 * 60.0 / bpm.max(40.0)).clamp(0.12, 0.9);
    let len = ((delay_secs * sr) as usize).max(1);
    let mut dl = vec![0.0f32; len];
    let mut dr = vec![0.0f32; len];
    let mut idx = 0usize;
    let mut lp_l = 0.0f32;
    let mut lp_r = 0.0f32;
    let feedback = 0.36f32;
    for i in 0..l.len().min(send.len()) {
        let yl = dl[idx];
        let yr = dr[idx];
        lp_l += 0.32 * (yl - lp_l);
        lp_r += 0.32 * (yr - lp_r);
        dl[idx] = send[i] + lp_r * feedback;
        dr[idx] = send[i] * 0.82 + lp_l * feedback;
        idx += 1;
        if idx >= len {
            idx = 0;
        }
        l[i] += yl * amount;
        r[i] += yr * amount * 0.94;
    }
}

struct Comb {    buf: Vec<f32>,
    idx: usize,
    feedback: f32,
    damp: f32,
    store: f32,
}

impl Comb {
    fn new(len: usize, feedback: f32, damp: f32) -> Self {
        Self {
            buf: vec![0.0; len.max(1)],
            idx: 0,
            feedback,
            damp,
            store: 0.0,
        }
    }

    fn process(&mut self, x: f32) -> f32 {
        let y = self.buf[self.idx];
        self.store = y * (1.0 - self.damp) + self.store * self.damp;
        self.buf[self.idx] = x + self.store * self.feedback;
        self.idx = (self.idx + 1) % self.buf.len();
        y
    }
}

struct Allpass {
    buf: Vec<f32>,
    idx: usize,
    feedback: f32,
}

impl Allpass {
    fn new(len: usize, feedback: f32) -> Self {
        Self {
            buf: vec![0.0; len.max(1)],
            idx: 0,
            feedback,
        }
    }

    fn process(&mut self, x: f32) -> f32 {
        let y = self.buf[self.idx];
        let out = -x + y;
        self.buf[self.idx] = x + y * self.feedback;
        self.idx = (self.idx + 1) % self.buf.len();
        out
    }
}

fn section_energy(plan: &SongPlan, beat: f64) -> f32 {
    plan.section_at(beat).map(|s| s.energy).unwrap_or(0.5)
}

fn chord_bass_pattern(style: &StyleProfile) -> &'static [(f64, f64, i32)] {
    if style.four_on_floor {
        &[(0.0, 0.45, 0), (1.0, 0.45, 0), (2.0, 0.45, 0), (3.0, 0.45, 0)]
    } else if style.drum_density > 0.85 {
        &[(0.0, 0.7, 0), (1.0, 0.7, 0), (2.0, 0.7, 0), (2.75, 0.5, 0), (3.0, 0.7, 12)]
    } else if style.swing > 0.1 {
        &[(0.0, 1.2, 0), (2.0, 0.9, 0), (3.5, 0.5, 0)]
    } else if style.dreamy {
        &[(0.0, 1.8, 0), (2.5, 1.2, 0), (3.5, 0.4, 7)]
    } else {
        &[(0.0, 1.4, 0), (2.0, 0.8, 0), (3.0, 0.7, 7), (3.5, 0.4, 0)]
    }
}

fn add_drums(buf: &mut StereoBuffer, plan: &SongPlan, seed: u64) {
    let spb = 60.0 / plan.bpm;
    let bars = (plan.total_beats / 4.0).ceil() as usize;
    let style = &plan.style;
    for bar in 0..bars {
        let bar_beat = bar as f64 * 4.0;
        let section = match plan.section_at(bar_beat + 0.05) {
            Some(s) => s,
            None => continue,
        };
        let kind = section.kind;
        let bar_in = ((bar_beat - section.start_beat) / 4.0).floor() as usize;
        let section_bars = (section.beats / 4.0).ceil() as usize;
        let energy = section.energy;
        let start = bar_beat * spb;

        if kind == SectionKind::Intro && bar_in < 2 {
            continue;
        }
        if kind == SectionKind::Bridge {
            if bar_in == 0 {
                add_kick(buf, start, 0.35, seed ^ bar as u64);
            }
            continue;
        }
        if kind == SectionKind::Outro {
            if bar_in < 2 {
                add_kick(buf, start, 0.28, seed ^ bar as u64);
                add_hat(buf, start + 2.0 * spb, 0.12, false, seed ^ 0x77 ^ bar as u64);
            }
            continue;
        }

        let kick_offsets: &[f64] = if style.four_on_floor {
            &[0.0, 1.0, 2.0, 3.0]
        } else if style.drum_density > 0.85 {
            &[0.0, 2.0, 2.5]
        } else if kind == SectionKind::Chorus {
            &[0.0, 2.0, 2.75]
        } else {
            &[0.0, 2.0]
        };
        for &off in kick_offsets {
            add_kick(
                buf,
                start + off * spb,
                0.75 * energy,
                seed ^ ((bar as u64) << 8) ^ (off * 10.0) as u64,
            );
        }

        for off in [1.0, 3.0] {
            add_snare(
                buf,
                start + off * spb,
                (0.48 + energy * 0.2) * if kind == SectionKind::Verse { 0.7 } else { 1.0 },
                seed ^ 0x51A3 ^ (bar as u64) ^ (off as u64),
            );
        }
        if kind == SectionKind::Chorus {
            add_clap(buf, start + spb, 0.24, seed ^ 0xCAFE ^ bar as u64);
            add_clap(buf, start + 3.0 * spb, 0.2, seed ^ 0xCAFE ^ bar as u64 + 1);
        }

        let hat_step = if style.four_on_floor || (kind == SectionKind::Chorus && energy > 0.9) {
            0.25
        } else {
            0.5
        };
        let mut h = 0.0f64;
        while h < 4.0 {
            let open = (h - 3.5).abs() < 0.01 && kind == SectionKind::Chorus;
            let swing = if style.swing > 0.1 && (h * 2.0).fract() > 0.1 {
                style.swing * 0.12
            } else {
                0.0
            };
            add_hat(
                buf,
                start + (h + swing) * spb,
                (0.18 + energy * 0.12) * if h.fract() == 0.0 { 1.0 } else { 0.7 },
                open,
                seed ^ 0x77 ^ (bar as u64) ^ (h * 100.0) as u64,
            );
            h += hat_step;
        }

        if (style.name.contains("民谣") || kind == SectionKind::Chorus) && bar % 2 == 0 {
            add_tambourine(buf, start + 0.5 * spb, 0.12, seed ^ 0x1234 ^ bar as u64);
        }

        // Fill into the next section.
        if section_bars > 0 && bar_in + 1 == section_bars {
            if matches!(kind, SectionKind::Verse | SectionKind::PreChorus) {
                for k in 0..4 {
                    add_snare(
                        buf,
                        start + (2.0 + k as f64 * 0.5) * spb,
                        0.18 + k as f32 * 0.05,
                        seed ^ 0xF111 ^ (bar as u64) ^ k,
                    );
                }
            }
        }
    }
}

fn add_risers(buf: &mut StereoBuffer, plan: &SongPlan, seed: u64) {
    let spb = 60.0 / plan.bpm;
    for section in &plan.sections {
        if section.kind == SectionKind::Chorus {
            let start = section.start_beat * spb;
            add_crash(buf, start, 0.35, seed ^ section.start_beat as u64);
            let prev = plan.section_at(section.start_beat - 0.1);
            if let Some(prev) = prev {
                if prev.kind == SectionKind::PreChorus || prev.kind == SectionKind::Verse {
                    add_noise_sweep(
                        buf,
                        (section.start_beat - 2.0) * spb,
                        2.0 * spb,
                        0.3,
                        seed ^ 0x9999 ^ section.start_beat as u64,
                    );
                }
            }
        }
    }
    // A soft reverse-like swell into the outro.
    if let Some(outro) = plan.sections.iter().find(|s| s.kind == SectionKind::Outro) {
        add_noise_sweep(
            buf,
            (outro.start_beat - 1.0).max(0.0) * spb,
            1.0 * spb,
            0.12,
            seed ^ 0x0177_0A00,
        );
    }
}

fn add_leads(buf: &mut StereoBuffer, plan: &SongPlan, seed: u64, mask: RenderMask) -> String {
    if !mask.lead && !mask.voice {
        return String::new();
    }
    let spb = 60.0 / plan.bpm;
    let style = &plan.style;
    let cloud_vocal = plan.vocal_engine == "tts";
    let voice_off = plan.vocal_engine == "off";
    let hifi = plan.vocal_engine == "hifi";
    let onnx = plan.vocal_engine == "onnx";
    let soulx = plan.vocal_engine == "soulx";
    let vocal_gain = plan.mix.vocal;
    let lead_gain = plan.mix.lead;
    let mut prev_vocal: Option<(i32, f64, String)> = None;

    // ONNX / SoulX 歌声按「整句」推理：先分组渲染，再逐音符跳过人声。
    let mut voice_status = String::new();
    if (onnx || soulx) && mask.voice && !voice_off {
        buf.set_track_gain(vocal_gain);
        voice_status = render_onnx_voice(buf, plan, seed, &plan.notes, 1.0);
    }

    for note in &plan.notes {
        let start = note.start_beat * spb;
        let dur = (note.dur_beats * spb).max(0.08);
        let energy = section_energy(plan, note.start_beat);
        let is_vocal = !note.syllable.is_empty();

        if is_vocal {
            if !voice_off && mask.voice && !onnx && !soulx {
                buf.set_track_gain(vocal_gain);
                if cloud_vocal {
                    // TTS 模式下保留一条很轻的旋律引导，方便对词。
                    add_lead(
                        buf,
                        start,
                        dur,
                        note.midi,
                        0.16 * note.velocity,
                        0.0,
                        seed ^ 0x7A11 ^ note.start_beat as u64,
                    );
                } else {
                    let gain = (0.24 + energy * 0.20) * note.velocity;
                    let prev = prev_vocal.as_ref().and_then(|(midi, end, _)| {
                        if note.start_beat - *end < 1.2 {
                            Some(*midi)
                        } else {
                            None
                        }
                    });
                    let prev_syl = prev_vocal
                        .as_ref()
                        .and_then(|(_, end, syl)| {
                            if note.start_beat - *end < 1.2 {
                                Some(syl.as_str())
                            } else {
                                None
                            }
                        });
                    let pan = if note.midi % 2 == 0 { -0.05 } else { 0.05 };
                    let note_seed = seed ^ note.start_beat as u64 ^ (note.midi as u64) << 4;
                    if hifi {
                        crate::voice::add_vocal_hifi(
                            buf,
                            start,
                            dur,
                            note.midi,
                            &note.syllable,
                            gain,
                            pan,
                            note_seed,
                            prev,
                            prev_syl,
                            &plan.timbre,
                        );
                    } else {
                        crate::voice::add_vocal(
                            buf,
                            start,
                            dur,
                            note.midi,
                            &note.syllable,
                            gain,
                            pan,
                            note_seed,
                            prev,
                        );
                    }
                }
            }
            prev_vocal = Some((
                note.midi,
                note.start_beat + note.dur_beats,
                note.syllable.clone(),
            ));
        } else if mask.lead {
            buf.set_track_gain(lead_gain);
            let gain = style.lead * (0.16 + energy * 0.16) * note.velocity * 0.72;
            add_lead(
                buf,
                start,
                dur,
                note.midi,
                gain,
                if note.midi % 2 == 0 { -0.06 } else { 0.06 },
                seed ^ note.start_beat as u64 ^ (note.midi as u64) << 4,
            );
        }

        // 副歌的和声与延迟铺底始终归入 lead 分轨。
        if !mask.lead {
            continue;
        }
        buf.set_track_gain(lead_gain);
        let section = plan.section_at(note.start_beat);
        if let Some(section) = section {
            if section.kind == SectionKind::Chorus {
                let gain = if is_vocal {
                    (0.24 + energy * 0.20) * note.velocity
                } else {
                    style.lead * (0.16 + energy * 0.16) * note.velocity * 0.5
                };
                // 自动和声分配接管之后，这条固定音程的老和声让位，否则会撞音。
                if !plan.harmony_settings.enabled() {
                    let harmony = note.midi - if plan.key.minor { 3 } else { 4 };
                    add_lead(
                        buf,
                        start,
                        dur * 0.96,
                        harmony,
                        gain * 0.26,
                        -0.24,
                        seed ^ 0xA11CE ^ note.start_beat as u64,
                    );
                }
                add_lead(
                    buf,
                    start + 0.75 * spb,
                    dur * 0.8,
                    note.midi,
                    gain * 0.16,
                    0.32,
                    seed ^ 0xEC40 ^ note.start_beat as u64,
                );
            }
        }
    }
    let harmony_status = add_harmony(buf, plan, seed, mask);
    if !harmony_status.is_empty() {
        if voice_status.is_empty() {
            voice_status = harmony_status;
        } else {
            voice_status.push_str(" · ");
            voice_status.push_str(&harmony_status);
        }
    }
    voice_status
}

/// 渲染自动分配出来的和声声部。
///
/// 人声引擎能唱就同词同音节地唱（音色一致、pan 分到两侧），
/// 云 TTS / 纯器乐模式下退成 lead 音色的器乐声部，保证副歌依然有厚度。
fn add_harmony(
    buf: &mut StereoBuffer,
    plan: &SongPlan,
    seed: u64,
    mask: RenderMask,
) -> String {
    let settings = &plan.harmony_settings;
    if plan.harmony.is_empty() || !settings.enabled() {
        return String::new();
    }
    let spb = 60.0 / plan.bpm;
    let gain = settings.gain;
    let mode_label = match settings.mode.as_str() {
        "sixth" => "六度",
        "octave" => "八度",
        _ => "三度",
    };
    let dir_label = if settings.direction == "above" { "上方" } else { "下方" };
    let head = format!(
        "和声 {} 音 · {mode_label}{dir_label}",
        plan.harmony.len()
    );

    let mut engine = settings.engine.clone();
    // 云 TTS 的人声不在引擎里，DSP 唱和声会和它对不上，退成器乐声部。
    if engine == "voice" && (plan.vocal_engine == "tts" || plan.vocal_engine == "off") {
        engine = "instrument".to_string();
    }

    if engine == "voice" {
        if !mask.voice {
            return String::new();
        }
        buf.set_track_gain(plan.mix.vocal);
        if plan.vocal_engine == "onnx" || plan.vocal_engine == "soulx" {
            let status = render_onnx_voice(buf, plan, seed ^ 0x4815, &plan.harmony, gain * 0.9);
            return format!("{head}（{}：{status}）", plan.vocal_engine);
        }
        let hifi = plan.vocal_engine == "hifi";
        let mut prev: Option<i32> = None;
        for note in &plan.harmony {
            let start = note.start_beat * spb;
            let dur = (note.dur_beats * spb).max(0.08);
            let energy = section_energy(plan, note.start_beat);
            let g = (0.24 + energy * 0.20) * note.velocity * gain;
            let pan = if settings.direction == "above" { -0.26 } else { 0.26 };
            let note_seed = seed ^ 0x4815 ^ note.start_beat as u64 ^ (note.midi as u64) << 4;
            if hifi {
                crate::voice::add_vocal_hifi(
                    buf,
                    start,
                    dur,
                    note.midi,
                    &note.syllable,
                    g,
                    pan,
                    note_seed,
                    prev,
                    None,
                    &plan.timbre,
                );
            } else {
                crate::voice::add_vocal(
                    buf,
                    start,
                    dur,
                    note.midi,
                    &note.syllable,
                    g,
                    pan,
                    note_seed,
                    prev,
                );
            }
            prev = Some(note.midi);
        }
        return format!("{head}（人声）");
    }

    // 器乐声部：跟 lead 分轨一起走。
    if !mask.lead {
        return String::new();
    }
    buf.set_track_gain(plan.mix.lead);
    for note in &plan.harmony {
        let start = note.start_beat * spb;
        let dur = (note.dur_beats * spb).max(0.08);
        let energy = section_energy(plan, note.start_beat);
        let g = plan.style.lead * (0.16 + energy * 0.16) * note.velocity * gain * 0.8;
        add_lead(
            buf,
            start,
            dur,
            note.midi,
            g,
            if settings.direction == "above" { -0.28 } else { 0.28 },
            seed ^ 0x4815 ^ note.start_beat as u64,
        );
    }
    format!("{head}（器乐）")
}

/// 把连续的人声音符切成「句子」，每句一次 ONNX 推理。
///
/// 失败时（缺权重、授权不合规、模型报错）整段回退到内置高保真 DSP，
/// 并把原因写到 `voice_status` 里，避免用户只听到声音"变差"却不知道发生了什么。
///
/// `notes` 通常是主旋律 `plan.notes`，也可以传 `plan.harmony` 让和声声部用
/// 同一个音色演唱（`gain_scale` 用来压低和声音量）。
fn render_onnx_voice(
    buf: &mut StereoBuffer,
    plan: &SongPlan,
    seed: u64,
    notes: &[crate::plan::PlanNote],
    gain_scale: f32,
) -> String {
    let spb = 60.0 / plan.bpm;
    let mut groups: Vec<Vec<&crate::plan::PlanNote>> = Vec::new();
    let mut current: Vec<&crate::plan::PlanNote> = Vec::new();
    let mut last_end = f64::NEG_INFINITY;
    for note in notes {
        if note.syllable.is_empty() {
            if !current.is_empty() {
                groups.push(std::mem::take(&mut current));
            }
            last_end = f64::NEG_INFINITY;
            continue;
        }
        if !current.is_empty() && note.start_beat - last_end > 1.2 {
            groups.push(std::mem::take(&mut current));
        }
        current.push(note);
        last_end = note.start_beat + note.dur_beats;
    }
    if !current.is_empty() {
        groups.push(current);
    }

    let mut first_error = String::new();
    let mut ok = 0usize;
    let mut failed = 0usize;
    for group in groups {
        let start_beat = group[0].start_beat;
        let end_beat = group
            .iter()
            .map(|n| n.start_beat + n.dur_beats)
            .fold(start_beat, f64::max);
        let start = start_beat * spb;
        let dur = ((end_beat - start_beat) * spb).max(0.12);
        let target_frames = (dur * buf.sr).round() as usize;
        let energy = section_energy(plan, start_beat);
        let gain = (0.26 + energy * 0.22).max(0.18) * gain_scale;
        let rendered: Result<Vec<f32>, String> = if plan.timbre.onnx.is_soulx() {
            let phrase: Vec<crate::soulx::PhraseNote> = group
                .iter()
                .map(|n| crate::soulx::PhraseNote {
                    start_beat: n.start_beat,
                    dur_beats: n.dur_beats,
                    midi: n.midi,
                    syllable: n.syllable.clone(),
                    slur: false,
                })
                .collect();
            let steps = if plan.timbre.onnx.diff_steps > 0 {
                plan.timbre.onnx.diff_steps
            } else {
                crate::soulx::MOBILE_STEPS
            };
            crate::soulx::render(
                &plan.timbre.dir,
                &phrase,
                plan.bpm,
                steps,
                seed ^ (start_beat.to_bits() & 0xffff),
            )
            .map(|samples| {
                crate::acoustic::resample_linear(
                    &samples,
                    crate::soulx::SAMPLE_RATE as u32,
                    buf.sr as u32,
                )
            })
        } else {
            let segments: Vec<(i32, String)> =
                group.iter().map(|n| (n.midi, n.syllable.clone())).collect();
            crate::voice::render_onnx_phrase(
                &plan.timbre,
                &segments,
                target_frames,
                buf.sr as u32,
            )
        };
        match rendered {
            Ok(samples) => {
                buf.add_mono_slice(start, 0.0, gain, 0.3, &samples);
                ok += 1;
            }
            Err(reason) => {
                if first_error.is_empty() {
                    first_error = reason;
                }
                failed += 1;
                // 兜底：这一句用 DSP 唱，保证成品完整。
                let mut prev: Option<i32> = None;
                for note in &group {
                    let n_start = note.start_beat * spb;
                    let n_dur = (note.dur_beats * spb).max(0.08);
                    crate::voice::add_vocal_hifi(
                        buf,
                        n_start,
                        n_dur,
                        note.midi,
                        &note.syllable,
                        (0.24 + energy * 0.20) * note.velocity * gain_scale,
                        0.0,
                        seed ^ note.start_beat as u64,
                        prev,
                        None,
                        &plan.timbre,
                    );
                    prev = Some(note.midi);
                }
            }
        }
    }
    let label = if plan.timbre.onnx.is_soulx() {
        "soulx"
    } else {
        "onnx"
    };
    if failed == 0 {
        // 展示实际生效的加速方式：XNNPACK/NNAPI 命中与否一目了然。
        let ep = crate::voice::last_session_ep();
        format!(
            "{label}: {ok} 句{}",
            if ep.is_empty() {
                String::new()
            } else {
                format!(" · 加速：{ep}")
            }
        )
    } else if ok == 0 {
        format!("{label} 失败（已回退 DSP）：{first_error}")
    } else {
        format!("{label}: {ok} 句成功，{failed} 句回退（{first_error}）")
    }
}

fn add_chords_and_bass(buf: &mut StereoBuffer, plan: &SongPlan, seed: u64, mask: RenderMask) {
    let spb = 60.0 / plan.bpm;
    let style = &plan.style;
    let chords_gain = plan.mix.chords;
    let bass_gain = plan.mix.bass;
    for chord in &plan.chords {
        let start = chord.start_beat * spb;
        let dur = chord.dur_beats * spb;
        let energy = section_energy(plan, chord.start_beat);
        let section = plan.section_at(chord.start_beat);
        let kind = section.map(|s| s.kind).unwrap_or(SectionKind::Verse);

        let pad_gain = style.pad * (0.035 + energy * 0.035);
        buf.set_track_gain(chords_gain);
        if mask.chords {
            for (i, midi) in chord.voicing.iter().enumerate() {
                add_pad(
                    buf,
                    start,
                    dur + 0.35,
                    *midi,
                    pad_gain,
                    if i % 2 == 0 { -0.18 } else { 0.18 },
                    seed ^ chord.start_beat as u64 ^ (*midi as u64) << 3,
                );
            }

            if style.arp {
                let pattern = [0usize, 1, 2, 3, 2, 1, 2, 3];
                for k in 0..8 {
                    let off = k as f64 * 0.5;
                    if off >= chord.dur_beats {
                        break;
                    }
                    let idx = pattern[k % pattern.len()] % chord.voicing.len();
                    let midi = chord.voicing[idx] + 12;
                    let g = style.pluck * (0.055 + energy * 0.05);
                    add_pluck(
                        buf,
                        start + off * spb,
                        0.55 * spb,
                        midi,
                        g,
                        if k % 2 == 0 { -0.3 } else { 0.3 },
                        seed ^ 0xA2B3 ^ (chord.start_beat as u64) ^ k as u64,
                    );
                }
            } else if kind != SectionKind::Intro || energy > 0.3 {
                for off in [0.0, 2.0] {
                    if off >= chord.dur_beats {
                        continue;
                    }
                    for (i, midi) in chord.voicing.iter().enumerate() {
                        let g = style.pluck * (0.045 + energy * 0.045);
                        add_pluck(
                            buf,
                            start + off * spb,
                            1.4 * spb,
                            *midi,
                            g,
                            if i % 2 == 0 { -0.15 } else { 0.15 },
                            seed ^ 0xB4C5 ^ (chord.start_beat as u64) ^ (off as u64) ^ (*midi as u64),
                        );
                    }
                }
            }
        }

        buf.set_track_gain(bass_gain);
        if mask.bass {
            let bass_pattern = chord_bass_pattern(style);
            for (off, len, semi) in bass_pattern {
                if *off >= chord.dur_beats {
                    continue;
                }
                add_bass(
                    buf,
                    start + off * spb,
                    (len * spb).max(0.1),
                    chord.bass_midi + semi,
                    (0.32 + energy * 0.2) * style.bass,
                    seed ^ 0xC6D7 ^ (chord.start_beat as u64) ^ (*off as u64),
                );
            }
        }
    }
}

pub fn render(plan: &SongPlan, sample_rate: u32) -> Result<RenderOutput, String> {
    render_with(plan, sample_rate, RenderMask::all(), true)
}

/// 分轨渲染：不做整体归一化，保证各分轨之间的相对电平一致。
pub fn render_stem(
    plan: &SongPlan,
    sample_rate: u32,
    mask: RenderMask,
) -> Result<RenderOutput, String> {
    render_with(plan, sample_rate, mask, false)
}

pub fn render_with(
    plan: &SongPlan,
    sample_rate: u32,
    mask: RenderMask,
    normalize: bool,
) -> Result<RenderOutput, String> {
    if plan.chords.is_empty() {
        return Err("arrangement has no chords".to_string());
    }
    let sr = sample_rate as f64;
    let duration = plan.total_seconds() + 1.6;
    let mut buf = StereoBuffer::new(sr, duration);
    let seed = plan.seed ^ 0x9E37_79B9_7F4A_7C15;
    let mix = &plan.mix;

    add_chords_and_bass(&mut buf, plan, seed, mask);
    if mask.drums {
        buf.set_track_gain(mix.drums);
        add_drums(&mut buf, plan, seed);
        add_risers(&mut buf, plan, seed);
    }
    let voice_status = add_leads(&mut buf, plan, seed, mask);

    add_reverb(
        &mut buf.l,
        &mut buf.r,
        &buf.send,
        sr,
        plan.style.reverb * mix.reverb_send * 0.9,
    );
    let delay_amount = (0.16 + plan.style.delay) * mix.delay_send * 0.62;
    add_delay(&mut buf.l, &mut buf.r, &buf.send, sr, delay_amount, plan.bpm);

    // Master: gentle saturation, normalise, fades, master gain & stereo width.
    let n = buf.l.len();
    let fade_in = (0.3 * sr) as usize;
    let fade_out = (1.2 * sr) as usize;
    let master = mix.master_gain;
    let width = mix.width;
    let mut peak = 0.0f32;
    for i in 0..n {
        let a = (buf.l[i] * 1.15).tanh() / 1.15f32.tanh();
        let b = (buf.r[i] * 1.15).tanh() / 1.15f32.tanh();
        buf.l[i] = a;
        buf.r[i] = b;
        peak = peak.max(a.abs()).max(b.abs());
    }
    let norm = if normalize && peak > 0.0001 {
        0.89 / peak
    } else {
        1.0
    };
    for i in 0..n {
        let mut fade = 1.0f32;
        if i < fade_in {
            fade *= i as f32 / fade_in as f32;
        }
        if i + fade_out > n {
            fade *= (n - i) as f32 / fade_out as f32;
        }
        let mid = (buf.l[i] + buf.r[i]) * 0.5;
        let side = (buf.l[i] - buf.r[i]) * 0.5 * width;
        let gain = norm * fade * master;
        buf.l[i] = ((mid + side) * gain).clamp(-1.0, 1.0);
        buf.r[i] = ((mid - side) * gain).clamp(-1.0, 1.0);
    }

    let mut pcm = Vec::with_capacity(n * 2);
    for i in 0..n {
        pcm.push(buf.l[i].clamp(-1.0, 1.0));
        pcm.push(buf.r[i].clamp(-1.0, 1.0));
    }

    // 256 peak bins for the player's waveform strip.
    let bins = 256usize;
    let mut waveform = vec![0.0f32; bins];
    for (i, w) in waveform.iter_mut().enumerate() {
        let a = i * n / bins;
        let b = ((i + 1) * n / bins).max(a + 1);
        let mut m = 0.0f32;
        for j in a..b.min(n) {
            m = m.max(buf.l[j].abs()).max(buf.r[j].abs());
        }
        *w = m;
    }
    let wmax = waveform.iter().cloned().fold(0.0f32, f32::max).max(0.001);
    for w in waveform.iter_mut() {
        *w = (*w / wmax).clamp(0.0, 1.0);
    }

    Ok(RenderOutput {
        pcm,
        waveform,
        peak: norm,
        duration_secs: duration,
        voice_status,
    })
}


