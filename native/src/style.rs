//! 曲风 / 情绪的连续嵌入与插值。
//!
//! 每个曲风被表示为 8 维向量，插值后再映射回具体的编曲参数，
//! 因此「流行 × 电子 35%」这类混合风格可以得到平滑、连续的听感过渡。

use crate::plan::{style_profile, StyleProfile};

/// 向量轴，取值均在 0..1。
#[derive(Debug, Clone, Copy, Default)]
pub struct StyleVector {
    /// 整体能量：鼓组力度、贝斯推动感。
    pub energy: f32,
    /// 明亮度：高频与拨弦存在感。
    pub brightness: f32,
    /// 温暖度：Pad 厚度、低频包围感。
    pub warmth: f32,
    /// 律动感：切分、swing、反拍。
    pub groove: f32,
    /// 空间感：混响与延迟。
    pub space: f32,
    /// 颗粒 / 失真。
    pub grit: f32,
    /// 原声质感（民谣、国风）。
    pub acoustic: f32,
    /// 织体密度：Arp、打击乐密度。
    pub density: f32,
}

impl StyleVector {
    pub const AXES: [&'static str; 8] = [
        "energy",
        "brightness",
        "warmth",
        "groove",
        "space",
        "grit",
        "acoustic",
        "density",
    ];

    pub fn values(&self) -> [f32; 8] {
        [
            self.energy,
            self.brightness,
            self.warmth,
            self.groove,
            self.space,
            self.grit,
            self.acoustic,
            self.density,
        ]
    }

    pub fn from_values(v: [f32; 8]) -> Self {
        Self {
            energy: v[0],
            brightness: v[1],
            warmth: v[2],
            groove: v[3],
            space: v[4],
            grit: v[5],
            acoustic: v[6],
            density: v[7],
        }
    }

    pub fn lerp(&self, other: &StyleVector, t: f32) -> StyleVector {
        let t = t.clamp(0.0, 1.0);
        let a = self.values();
        let b = other.values();
        let mut out = [0.0f32; 8];
        for i in 0..8 {
            out[i] = (a[i] * (1.0 - t) + b[i] * t).clamp(0.0, 1.0);
        }
        StyleVector::from_values(out)
    }

    pub fn nudge(&mut self, axis: &str, delta: f32) {
        match axis {
            "energy" => self.energy += delta,
            "brightness" => self.brightness += delta,
            "warmth" => self.warmth += delta,
            "groove" => self.groove += delta,
            "space" => self.space += delta,
            "grit" => self.grit += delta,
            "acoustic" => self.acoustic += delta,
            "density" => self.density += delta,
            _ => return,
        }
        let v = self.values();
        let mut out = v;
        for x in out.iter_mut() {
            *x = x.clamp(0.0, 1.0);
        }
        *self = StyleVector::from_values(out);
    }
}

/// 已知曲风的嵌入坐标。
pub fn style_vector(style: &str) -> StyleVector {
    let s = style.to_lowercase();
    if s.contains("民谣") || s.contains("folk") {
        StyleVector {
            energy: 0.40,
            brightness: 0.50,
            warmth: 0.80,
            groove: 0.35,
            space: 0.45,
            grit: 0.12,
            acoustic: 0.90,
            density: 0.45,
        }
    } else if s.contains("电子") || s.contains("edm") || s.contains("synth") {
        StyleVector {
            energy: 0.92,
            brightness: 0.80,
            warmth: 0.30,
            groove: 0.72,
            space: 0.62,
            grit: 0.35,
            acoustic: 0.05,
            density: 0.92,
        }
    } else if s.contains("摇滚") || s.contains("rock") {
        StyleVector {
            energy: 0.86,
            brightness: 0.66,
            warmth: 0.38,
            groove: 0.55,
            space: 0.32,
            grit: 0.72,
            acoustic: 0.18,
            density: 0.78,
        }
    } else if s.contains("r&b") || s.contains("rnb") || s.contains("爵士") || s.contains("lofi")
        || s.contains("lo-fi")
    {
        StyleVector {
            energy: 0.52,
            brightness: 0.48,
            warmth: 0.68,
            groove: 0.80,
            space: 0.55,
            grit: 0.18,
            acoustic: 0.30,
            density: 0.60,
        }
    } else if s.contains("国风") || s.contains("古风") || s.contains("中国风") {
        StyleVector {
            energy: 0.42,
            brightness: 0.58,
            warmth: 0.78,
            groove: 0.30,
            space: 0.70,
            grit: 0.10,
            acoustic: 0.82,
            density: 0.48,
        }
    } else {
        StyleVector {
            energy: 0.62,
            brightness: 0.60,
            warmth: 0.62,
            groove: 0.45,
            space: 0.40,
            grit: 0.20,
            acoustic: 0.35,
            density: 0.55,
        }
    }
}

/// 情绪对嵌入的偏移量（可叠加）。
fn mood_offsets(mood: &str) -> Vec<(&'static str, f32)> {
    let m = mood.to_lowercase();
    let mut out: Vec<(&'static str, f32)> = Vec::new();
    if m.contains("温") || m.contains("暖") || m.contains("柔") {
        out.push(("warmth", 0.10));
        out.push(("energy", -0.06));
        out.push(("space", 0.08));
    }
    if m.contains("思") || m.contains("念") || m.contains("怀") {
        out.push(("space", 0.14));
        out.push(("brightness", -0.06));
    }
    if m.contains("治") || m.contains("愈") {
        out.push(("warmth", 0.10));
        out.push(("grit", -0.10));
    }
    if m.contains("热") || m.contains("燃") || m.contains("快") {
        out.push(("energy", 0.16));
        out.push(("grit", 0.10));
        out.push(("density", 0.06));
    }
    if m.contains("孤") || m.contains("独") || m.contains("忧") || m.contains("丧") {
        out.push(("space", 0.16));
        out.push(("brightness", -0.10));
        out.push(("energy", -0.06));
    }
    if m.contains("浪") || m.contains("甜") {
        out.push(("warmth", 0.08));
        out.push(("groove", 0.06));
    }
    out
}

fn apply_mood(vector: &mut StyleVector, mood: &str) {
    for (axis, delta) in mood_offsets(mood) {
        vector.nudge(axis, delta);
    }
}

/// 把嵌入映射成具体的合成 / 编曲参数。
pub fn profile_from_vector(vector: &StyleVector, name: String) -> StyleProfile {
    let v = *vector;
    let four_on_floor = v.energy > 0.84 && v.density > 0.72 && v.acoustic < 0.35;
    let arp = v.density > 0.55 && v.acoustic < 0.72;
    StyleProfile {
        name,
        swing: (v.groove * 0.22) as f64,
        drum_density: (0.38 + v.energy * 0.62).clamp(0.0, 1.0) as f64,
        arp,
        pad: (0.22 + v.space * 0.55 + v.warmth * 0.15).clamp(0.1, 1.0),
        pluck: (0.42 + v.brightness * 0.45).clamp(0.1, 1.0),
        lead: (0.55 + v.energy * 0.40).clamp(0.1, 1.0),
        bass: (0.42 + v.energy * 0.55).clamp(0.1, 1.0),
        reverb: (0.08 + v.space * 0.48).clamp(0.0, 0.6),
        delay: (0.04 + v.space * 0.32).clamp(0.0, 0.4),
        four_on_floor,
        dreamy: v.space > 0.52 && v.grit < 0.32,
    }
}

/// 主曲风 + 次曲风按 `mix` 比例插值，并叠加情绪偏移。
pub fn blended_profile(primary: &str, secondary: &str, mix: f32, mood: &str) -> StyleProfile {
    let primary_name = if primary.trim().is_empty() {
        "流行".to_string()
    } else {
        primary.trim().to_string()
    };
    let secondary_name = secondary.trim().to_string();
    let t = mix.clamp(0.0, 1.0);
    let label = if secondary_name.is_empty() || t <= 0.02 {
        primary_name.clone()
    } else if t >= 0.98 {
        secondary_name.clone()
    } else {
        format!(
            "{}×{} {:.0}/{:.0}",
            primary_name,
            secondary_name,
            (1.0 - t) * 100.0,
            t * 100.0
        )
    };

    let mut vector = if secondary_name.is_empty() {
        style_vector(&primary_name)
    } else {
        style_vector(&primary_name).lerp(&style_vector(&secondary_name), t)
    };
    apply_mood(&mut vector, mood);
    profile_from_vector(&vector, label)
}

/// 兼容旧调用：单曲风。
pub fn single_profile(style: &str, mood: &str) -> StyleProfile {
    let profile = style_profile(style);
    let mut vector = style_vector(style);
    apply_mood(&mut vector, mood);
    let mixed = profile_from_vector(&vector, profile.name);
    mixed
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn blend_is_continuous() {
        let a = blended_profile("流行", "电子", 0.0, "温柔");
        let b = blended_profile("流行", "电子", 1.0, "温柔");
        let m = blended_profile("流行", "电子", 0.5, "温柔");
        assert!(a.drum_density <= m.drum_density + 1e-6);
        assert!(m.drum_density <= b.drum_density + 1e-6);
        assert_ne!(a.name, b.name);
        assert!(m.name.contains('×'));
    }

    #[test]
    fn extreme_moods_stay_in_range() {
        let p = blended_profile("摇滚", "国风", 0.5, "孤独治愈热血");
        assert!((0.0..=1.0).contains(&p.pad));
        assert!((0.0..=1.0).contains(&p.pluck));
        assert!((0.0..=0.6).contains(&p.reverb));
    }
}
