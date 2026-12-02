#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Quality {
    Maj,
    Min,
    Dim,
    Maj7,
    Min7,
    Dom7,
    Add9,
    Sus2,
    Sus4,
}

impl Quality {
    pub fn suffix(self) -> &'static str {
        match self {
            Quality::Maj => "",
            Quality::Min => "m",
            Quality::Dim => "dim",
            Quality::Maj7 => "maj7",
            Quality::Min7 => "m7",
            Quality::Dom7 => "7",
            Quality::Add9 => "add9",
            Quality::Sus2 => "sus2",
            Quality::Sus4 => "sus4",
        }
    }

    pub fn intervals(self) -> &'static [i32] {
        match self {
            Quality::Maj => &[0, 4, 7],
            Quality::Min => &[0, 3, 7],
            Quality::Dim => &[0, 3, 6],
            Quality::Maj7 => &[0, 4, 7, 11],
            Quality::Min7 => &[0, 3, 7, 10],
            Quality::Dom7 => &[0, 4, 7, 10],
            Quality::Add9 => &[0, 4, 7, 14],
            Quality::Sus2 => &[0, 2, 7],
            Quality::Sus4 => &[0, 5, 7],
        }
    }

    pub fn is_minorish(self) -> bool {
        matches!(self, Quality::Min | Quality::Min7 | Quality::Dim)
    }
}

#[derive(Debug, Clone)]
pub struct KeyInfo {
    pub root_pc: i32,
    pub minor: bool,
    pub name: String,
    /// Seven-note diatonic scale used for chords.
    pub diatonic: Vec<i32>,
    /// Scale used by the melody (pentatonic for 国风, diatonic otherwise).
    pub scale: Vec<i32>,
}

#[derive(Debug, Clone)]
pub struct ChordShape {
    pub name: String,
    pub degree_label: String,
    pub root_pc: i32,
    pub quality: Quality,
    pub voicing: Vec<i32>,
    pub bass_midi: i32,
}

fn pitch_class(name: &str) -> Option<i32> {
    let mut chars = name.chars();
    let base = chars.next()?.to_ascii_uppercase();
    let mut pc: i32 = match base {
        'C' => 0,
        'D' => 2,
        'E' => 4,
        'F' => 5,
        'G' => 7,
        'A' => 9,
        'B' => 11,
        _ => return None,
    };
    for c in chars {
        match c {
            '#' | '♯' => pc += 1,
            'b' | '♭' => pc -= 1,
            _ => break,
        }
    }
    Some(pc.rem_euclid(12))
}

pub fn note_name(pc: i32) -> &'static str {
    const NAMES: [&str; 12] = [
        "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B",
    ];
    NAMES[pc.rem_euclid(12) as usize]
}

fn explicit_minor(raw: &str) -> bool {
    let lower = raw.to_lowercase();
    if lower.contains("major") || lower.contains("大调") || lower.contains("maj") {
        return false;
    }
    if lower.contains("minor") || lower.contains("小调") {
        return true;
    }
    // "Am", "C#m", "Ebm" ...
    let compact = lower.replace(' ', "");
    compact.ends_with('m')
}

pub fn parse_key(raw: &str, mood: &str, style: &str) -> KeyInfo {
    let raw = raw.trim();
    let mood_sad = mood.contains("伤")
        || mood.contains("孤独")
        || mood.contains("悲")
        || mood.contains("暗")
        || mood.contains("emo");
    let minor = if raw.is_empty() {
        mood_sad
    } else {
        explicit_minor(raw) || mood_sad
    };

    let mut root_pc = 0;
    if !raw.is_empty() {
        let cleaned: String = raw
            .chars()
            .take_while(|c| c.is_ascii_alphabetic() || *c == '#' || *c == 'b' || *c == '♯' || *c == '♭')
            .collect();
        if let Some(pc) = pitch_class(&cleaned) {
            root_pc = pc;
        }
    }

    let diatonic = if minor {
        vec![0, 2, 3, 5, 7, 8, 10]
    } else {
        vec![0, 2, 4, 5, 7, 9, 11]
    };
    let pentatonic = style.contains("国风")
        || style.contains("古风")
        || style.contains("中国风")
        || style.contains("五声");
    let scale = if pentatonic {
        if minor {
            vec![0, 3, 5, 7, 10]
        } else {
            vec![0, 2, 4, 7, 9]
        }
    } else {
        diatonic.clone()
    };

    KeyInfo {
        root_pc,
        minor,
        name: format!(
            "{} {}",
            note_name(root_pc),
            if minor { "小调" } else { "大调" }
        ),
        diatonic,
        scale,
    }
}

pub fn diatonic_quality(key: &KeyInfo, degree: usize) -> Quality {
    let major = [
        Quality::Maj,
        Quality::Min,
        Quality::Min,
        Quality::Maj,
        Quality::Maj,
        Quality::Min,
        Quality::Dim,
    ];
    let minor = [
        Quality::Min,
        Quality::Dim,
        Quality::Maj,
        Quality::Min,
        Quality::Min,
        Quality::Maj,
        Quality::Maj,
    ];
    if key.minor {
        minor[degree % 7]
    } else {
        major[degree % 7]
    }
}

pub fn degree_label(degree: usize, quality: Quality) -> String {
    const ROMAN: [&str; 7] = ["I", "II", "III", "IV", "V", "VI", "VII"];
    let base = ROMAN[degree % 7];
    let mut out = if quality.is_minorish() {
        base.to_lowercase()
    } else {
        base.to_string()
    };
    if quality == Quality::Dim {
        out.push('°');
    }
    match quality {
        Quality::Maj7 => out.push_str("maj7"),
        Quality::Min7 => out.push_str("7"),
        Quality::Dom7 => out.push_str("7"),
        Quality::Add9 => out.push_str("add9"),
        Quality::Sus2 => out.push_str("sus2"),
        Quality::Sus4 => out.push_str("sus4"),
        _ => {}
    }
    out
}

pub fn extend_quality(quality: Quality, key: &KeyInfo, degree: usize, dreamy: bool) -> Quality {
    if dreamy {
        return match quality {
            Quality::Maj => {
                if !key.minor && degree == 4 {
                    Quality::Dom7
                } else {
                    Quality::Maj7
                }
            }
            Quality::Min => Quality::Min7,
            other => other,
        };
    }
    quality
}

fn voicing_candidates(root_pc: i32, intervals: &[i32]) -> Vec<Vec<i32>> {
    let base = 60 + root_pc;
    let mut out = Vec::new();
    for octave in [-12, 0, 12] {
        for inversion in 0..intervals.len() {
            let mut notes: Vec<i32> = intervals
                .iter()
                .map(|i| base + i + octave)
                .collect();
            for _ in 0..inversion {
                let first = notes.remove(0) + 12;
                notes.push(first);
                notes.sort_unstable();
            }
            if notes.iter().all(|n| (43..=84).contains(n)) {
                out.push(notes);
            }
        }
    }
    if out.is_empty() {
        out.push(intervals.iter().map(|i| base + i).collect());
    }
    out
}

pub fn make_chord(
    key: &KeyInfo,
    degree: usize,
    quality: Quality,
    prev: Option<&[i32]>,
    dreamy: bool,
) -> ChordShape {
    let degree = degree % 7;
    let root_pc = (key.root_pc + key.diatonic[degree]).rem_euclid(12);
    let quality = extend_quality(quality, key, degree, dreamy);
    let chosen = voicing_for_root(root_pc, quality, prev);
    let name = format!("{}{}", note_name(root_pc), quality.suffix());
    ChordShape {
        name,
        degree_label: degree_label(degree, quality),
        root_pc,
        quality,
        voicing: chosen,
        bass_midi: 36 + root_pc,
    }
}

/// 按根音与和弦性质生成一个与上一个和弦尽量平滑连接的排列。
pub fn voicing_for_root(root_pc: i32, quality: Quality, prev: Option<&[i32]>) -> Vec<i32> {
    let candidates = voicing_candidates(root_pc, quality.intervals());
    if let Some(prev) = prev {
        candidates
            .into_iter()
            .min_by_key(|c| {
                let mut score = 0i32;
                for (i, n) in c.iter().enumerate() {
                    let target = prev[i.min(prev.len() - 1)];
                    score += (n - target).abs();
                }
                score + ((c[0] - 60).abs() / 2)
            })
            .unwrap()
    } else {
        candidates
            .into_iter()
            .min_by_key(|c| (c[0] - 60).abs() + (c.last().unwrap_or(&60) - 67).abs())
            .unwrap()
    }
}

/// 解析和弦符号：`C`、`Am`、`F#m7`、`G7`、`Dsus4`、`Cadd9`、`Bb`、`G/B`。
/// 斜杠低音只影响显示，声部仍由根音决定。
pub fn parse_chord_symbol(raw: &str) -> Option<(i32, Quality)> {
    let mut cleaned = raw
        .trim()
        .replace('♯', "#")
        .replace('♭', "b")
        .replace('＃', "#");
    if let Some(slash) = cleaned.find('/') {
        cleaned.truncate(slash);
    }
    if cleaned.is_empty() {
        return None;
    }
    let mut idx = 0usize;
    let mut chars = cleaned.char_indices();
    let (_, first) = chars.next()?;
    if !first.is_ascii_alphabetic() {
        return None;
    }
    idx += first.len_utf8();
    for (i, c) in chars {
        if c == '#' || c == 'b' {
            idx = i + c.len_utf8();
        } else {
            break;
        }
    }
    let root = pitch_class(&cleaned[..idx])?;
    let suffix = cleaned[idx..].trim().to_lowercase();
    let quality = match suffix.as_str() {
        "" | "maj" | "major" | "major triad" => Quality::Maj,
        "m" | "min" | "minor" | "-" => Quality::Min,
        "dim" | "dim7" | "o" | "°" => Quality::Dim,
        "maj7" | "major7" | "δ7" | "m7+" => Quality::Maj7,
        "m7" | "min7" | "-7" => Quality::Min7,
        "7" | "dom7" => Quality::Dom7,
        "add9" | "add2" => Quality::Add9,
        "sus2" => Quality::Sus2,
        "sus" | "sus4" => Quality::Sus4,
        _ => return None,
    };
    Some((root, quality))
}

/// 根音在调内对应的级数（0..6），用于显示 `IV`、`vi` 之类的级数标记。
pub fn degree_for_root(key: &KeyInfo, root_pc: i32) -> Option<usize> {
    (0..7).find(|i| (key.root_pc + key.diatonic[*i]).rem_euclid(12) == root_pc)
}

pub fn chord_degree_label(key: &KeyInfo, root_pc: i32, quality: Quality) -> String {
    match degree_for_root(key, root_pc) {
        Some(degree) => degree_label(degree, quality),
        None => format!("{}{}", note_name(root_pc), quality.suffix()),
    }
}

pub fn scale_degree_to_midi(key: &KeyInfo, degree: i32, base_midi: i32) -> i32 {
    let len = key.scale.len() as i32;
    let idx = degree.rem_euclid(len);
    let oct = degree.div_euclid(len);
    base_midi + key.scale[idx as usize] + 12 * oct
}

pub fn nearest_chord_tone(target: i32, voicing: &[i32]) -> i32 {
    let pcs: Vec<i32> = voicing.iter().map(|n| n.rem_euclid(12)).collect();
    let mut best = target;
    let mut best_dist = i32::MAX;
    for delta in -12..=12 {
        let candidate = target + delta;
        if pcs.contains(&candidate.rem_euclid(12)) {
            let dist = delta.abs();
            if dist < best_dist {
                best_dist = dist;
                best = candidate;
            }
        }
    }
    best
}

pub fn chord_pitch_classes(voicing: &[i32]) -> Vec<i32> {
    let mut out = Vec::new();
    for n in voicing {
        let pc = n.rem_euclid(12);
        if !out.contains(&pc) {
            out.push(pc);
        }
    }
    out
}

pub fn verse_progression(key: &KeyInfo, style: &str, mood: &str) -> Vec<usize> {
    let s = style.to_lowercase();
    let m = mood.to_lowercase();
    if key.minor {
        if m.contains("梦") {
            vec![0, 5, 2, 6]
        } else if m.contains("伤") || m.contains("孤独") {
            vec![0, 3, 5, 4]
        } else {
            vec![0, 5, 2, 6]
        }
    } else if s.contains("国风") || s.contains("古风") {
        vec![0, 3, 5, 3]
    } else if s.contains("lo-fi") || s.contains("lofi") || s.contains("爵士") {
        vec![1, 4, 0, 5]
    } else if s.contains("电子") || s.contains("edm") {
        vec![5, 3, 0, 4]
    } else if s.contains("摇滚") || s.contains("rock") {
        vec![0, 3, 4, 4]
    } else if m.contains("伤") || m.contains("孤独") {
        vec![5, 3, 0, 4]
    } else if m.contains("梦") || m.contains("温柔") {
        vec![0, 5, 3, 4]
    } else {
        vec![0, 4, 5, 3]
    }
}

pub fn pre_progression(key: &KeyInfo) -> Vec<usize> {
    if key.minor {
        vec![3, 4, 0, 4]
    } else {
        vec![3, 4, 5, 4]
    }
}

pub fn chorus_progression(key: &KeyInfo, style: &str, mood: &str) -> Vec<usize> {
    let s = style.to_lowercase();
    let m = mood.to_lowercase();
    if key.minor {
        if m.contains("梦") {
            vec![5, 2, 6, 0]
        } else {
            vec![5, 3, 0, 4]
        }
    } else if s.contains("国风") || s.contains("古风") {
        vec![0, 5, 3, 0]
    } else if s.contains("电子") || s.contains("edm") {
        vec![5, 3, 0, 4]
    } else if m.contains("热烈") || m.contains("治愈") {
        vec![0, 4, 5, 3]
    } else if m.contains("梦") {
        vec![0, 5, 3, 4]
    } else {
        vec![0, 4, 5, 3]
    }
}

pub fn bridge_progression(key: &KeyInfo) -> Vec<usize> {
    if key.minor {
        vec![5, 2, 6, 0]
    } else {
        vec![3, 2, 1, 0]
    }
}

pub fn midi_name(midi: i32) -> String {
    let pc = midi.rem_euclid(12);
    let octave = midi.div_euclid(12) - 1;
    format!("{}{}", note_name(pc), octave)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_common_chord_symbols() {
        assert_eq!(parse_chord_symbol("C"), Some((0, Quality::Maj)));
        assert_eq!(parse_chord_symbol("Am7"), Some((9, Quality::Min7)));
        assert_eq!(parse_chord_symbol("F#m"), Some((6, Quality::Min)));
        assert_eq!(parse_chord_symbol("Bbmaj7"), Some((10, Quality::Maj7)));
        assert_eq!(parse_chord_symbol("G/B"), Some((7, Quality::Maj)));
        assert_eq!(parse_chord_symbol("Dsus4"), Some((2, Quality::Sus4)));
        assert_eq!(parse_chord_symbol("N.C."), None);
    }

    #[test]
    fn chord_degree_matches_key() {
        let key = parse_key("C", "", "流行");
        assert_eq!(chord_degree_label(&key, 9, Quality::Min), "vi");
        assert_eq!(chord_degree_label(&key, 5, Quality::Maj), "IV");
    }
}
