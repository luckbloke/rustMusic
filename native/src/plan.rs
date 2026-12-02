use std::collections::HashMap;

use crate::model::{ChordEdit, ChordEvent, ComposeRequest, LineTiming, MixSettings, NoteEvent, SectionInfo};
use crate::rng::Rng;
use crate::text::{
    parse_lyrics, syllable_count, syllables, truncate_chars, ParsedSection, SectionKind,
};
use crate::theory::{
    bridge_progression, chord_degree_label, chorus_progression, diatonic_quality, make_chord,
    nearest_chord_tone, note_name, parse_chord_symbol, parse_key, pre_progression,
    verse_progression, voicing_for_root, ChordShape, KeyInfo, Quality,
};
use crate::voice::VoiceTimbre;

#[derive(Debug, Clone)]
pub struct StyleProfile {
    pub name: String,
    pub swing: f64,
    pub drum_density: f64,
    pub arp: bool,
    pub pad: f32,
    pub pluck: f32,
    pub lead: f32,
    pub bass: f32,
    pub reverb: f32,
    pub delay: f32,
    pub four_on_floor: bool,
    pub dreamy: bool,
}

pub fn style_profile(style: &str) -> StyleProfile {
    let s = style.to_lowercase();
    let name = if style.trim().is_empty() {
        "流行".to_string()
    } else {
        style.trim().to_string()
    };
    if s.contains("民谣") || s.contains("folk") {
        StyleProfile {
            name,
            swing: 0.0,
            drum_density: 0.55,
            arp: true,
            pad: 0.5,
            pluck: 0.72,
            lead: 0.8,
            bass: 0.68,
            reverb: 0.3,
            delay: 0.12,
            four_on_floor: false,
            dreamy: false,
        }
    } else if s.contains("电子") || s.contains("edm") || s.contains("synth") {
        StyleProfile {
            name,
            swing: 0.0,
            drum_density: 1.0,
            arp: true,
            pad: 0.7,
            pluck: 0.82,
            lead: 0.9,
            bass: 1.0,
            reverb: 0.22,
            delay: 0.24,
            four_on_floor: true,
            dreamy: false,
        }
    } else if s.contains("摇滚") || s.contains("rock") {
        StyleProfile {
            name,
            swing: 0.0,
            drum_density: 0.92,
            arp: false,
            pad: 0.3,
            pluck: 0.6,
            lead: 0.92,
            bass: 0.9,
            reverb: 0.17,
            delay: 0.08,
            four_on_floor: false,
            dreamy: false,
        }
    } else if s.contains("爵士") || s.contains("lo-fi") || s.contains("lofi") || s.contains("r&b") {
        StyleProfile {
            name,
            swing: 0.16,
            drum_density: 0.62,
            arp: true,
            pad: 0.6,
            pluck: 0.66,
            lead: 0.72,
            bass: 0.72,
            reverb: 0.32,
            delay: 0.2,
            four_on_floor: false,
            dreamy: true,
        }
    } else if s.contains("国风") || s.contains("古风") || s.contains("中国风") {
        StyleProfile {
            name,
            swing: 0.04,
            drum_density: 0.5,
            arp: true,
            pad: 0.52,
            pluck: 0.82,
            lead: 0.8,
            bass: 0.6,
            reverb: 0.36,
            delay: 0.12,
            four_on_floor: false,
            dreamy: true,
        }
    } else {
        StyleProfile {
            name,
            swing: 0.0,
            drum_density: 0.75,
            arp: false,
            pad: 0.45,
            pluck: 0.7,
            lead: 0.85,
            bass: 0.8,
            reverb: 0.22,
            delay: 0.15,
            four_on_floor: false,
            dreamy: false,
        }
    }
}

#[derive(Debug, Clone)]
pub struct PlanNote {
    pub start_beat: f64,
    pub dur_beats: f64,
    pub midi: i32,
    pub velocity: f32,
    pub syllable: String,
    pub section_name: String,
}

#[derive(Debug, Clone)]
pub struct PlanLine {
    pub text: String,
    pub start_beat: f64,
    pub beats: f64,
    pub section_name: String,
    pub notes: Vec<PlanNote>,
}

#[derive(Debug, Clone)]
pub struct PlanChord {
    pub start_beat: f64,
    pub dur_beats: f64,
    pub name: String,
    pub degree: String,
    pub root_pc: i32,
    pub voicing: Vec<i32>,
    pub bass_midi: i32,
    pub section_name: String,
}

#[derive(Debug, Clone)]
pub struct PlanSection {
    pub kind: SectionKind,
    pub name: String,
    pub start_beat: f64,
    pub beats: f64,
    pub energy: f32,
    pub lines: Vec<PlanLine>,
}

#[derive(Debug, Clone)]
pub struct SongPlan {
    pub title: String,
    pub style: StyleProfile,
    pub secondary_style: String,
    pub style_mix: f32,
    pub mood: String,
    pub key: KeyInfo,
    pub bpm: f64,
    pub seed: u64,
    pub vocal: bool,
    pub vocal_engine: String,
    pub sections: Vec<PlanSection>,
    pub chords: Vec<PlanChord>,
    pub notes: Vec<PlanNote>,
    pub lines: Vec<PlanLine>,
    pub total_beats: f64,
    pub lyrics_text: String,
    pub mix: MixSettings,
    pub chord_edits: Vec<ChordEdit>,
    pub timbre: VoiceTimbre,
    pub voice_model: String,
    /// 自动分配的和声声部（与 `notes` 平行，音节相同）。
    pub harmony: Vec<PlanNote>,
    pub harmony_settings: crate::model::HarmonySettings,
}

impl SongPlan {
    pub fn total_seconds(&self) -> f64 {
        self.total_beats * 60.0 / self.bpm
    }

    pub fn chord_at(&self, beat: f64) -> Option<&PlanChord> {
        self.chords
            .iter()
            .find(|c| beat >= c.start_beat && beat < c.start_beat + c.dur_beats)
            .or_else(|| self.chords.last())
    }

    pub fn section_at(&self, beat: f64) -> Option<&PlanSection> {
        self.sections
            .iter()
            .find(|s| beat >= s.start_beat && beat < s.start_beat + s.beats)
            .or_else(|| self.sections.last())
    }

    pub fn chord_events(&self) -> Vec<ChordEvent> {
        let spb = 60.0 / self.bpm;
        self.chords
            .iter()
            .map(|c| ChordEvent {
                name: c.name.clone(),
                degree: c.degree.clone(),
                start: c.start_beat * spb,
                end: (c.start_beat + c.dur_beats) * spb,
                bar: (c.start_beat / 4.0).floor() as u32,
                section: c.section_name.clone(),
            })
            .collect()
    }

    pub fn note_events(&self) -> Vec<NoteEvent> {
        let spb = 60.0 / self.bpm;
        self.notes
            .iter()
            .map(|n| NoteEvent {
                midi: n.midi.clamp(0, 127) as u8,
                start: n.start_beat * spb,
                end: (n.start_beat + n.dur_beats) * spb,
                syllable: n.syllable.clone(),
                section: n.section_name.clone(),
                velocity: n.velocity,
            })
            .collect()
    }

    pub fn harmony_events(&self) -> Vec<NoteEvent> {
        let spb = 60.0 / self.bpm;
        self.harmony
            .iter()
            .map(|n| NoteEvent {
                midi: n.midi.clamp(0, 127) as u8,
                start: n.start_beat * spb,
                end: (n.start_beat + n.dur_beats) * spb,
                syllable: n.syllable.clone(),
                section: n.section_name.clone(),
                velocity: n.velocity,
            })
            .collect()
    }

    pub fn section_infos(&self) -> Vec<SectionInfo> {
        let spb = 60.0 / self.bpm;
        self.sections
            .iter()
            .map(|s| SectionInfo {
                name: s.name.clone(),
                kind: s.kind.key().to_string(),
                start: s.start_beat * spb,
                end: (s.start_beat + s.beats) * spb,
                bars: (s.beats / 4.0).ceil() as u32,
            })
            .collect()
    }

    pub fn line_timings(&self) -> Vec<LineTiming> {
        let spb = 60.0 / self.bpm;
        self.lines
            .iter()
            .map(|l| LineTiming {
                text: l.text.clone(),
                start: l.start_beat * spb,
                end: (l.start_beat + l.beats) * spb,
                section: l.section_name.clone(),
            })
            .collect()
    }
}

fn line_beats(text: &str) -> f64 {
    let n = syllable_count(text).max(1) as f64;
    let raw = (n * 0.78 / 2.0).ceil() * 2.0;
    raw.clamp(6.0, 16.0)
}

fn normalize_sections(mut parsed: Vec<ParsedSection>) -> Vec<ParsedSection> {
    parsed.retain(|s| s.kind != SectionKind::Intro || !s.lines.is_empty());
    if parsed.is_empty() {
        return parsed;
    }
    let has_chorus = parsed.iter().any(|s| s.kind == SectionKind::Chorus);
    if !has_chorus {
        if let Some(last) = parsed.last_mut() {
            last.kind = SectionKind::Chorus;
            last.name = "副歌".to_string();
        }
    }
    parsed
}

fn rhythm(rng: &mut Rng, n: usize, total: f64, style: &StyleProfile) -> Vec<f64> {
    if n == 0 {
        return Vec::new();
    }
    let pattern: &[f64] = if style.four_on_floor {
        &[0.5, 0.5, 1.0, 0.5, 0.5, 1.0, 2.0, 0.75]
    } else if style.swing > 0.1 {
        &[1.0, 0.6, 1.4, 0.8, 1.2, 0.6, 1.6, 0.75]
    } else if style.dreamy {
        &[1.0, 1.0, 2.0, 0.75, 1.25, 2.0, 0.5, 1.5]
    } else {
        &[0.75, 0.5, 1.0, 0.75, 0.5, 1.25, 2.0, 0.5]
    };
    let mut weights = Vec::with_capacity(n);
    for i in 0..n {
        let p = pattern[(i + rng.range(pattern.len())) % pattern.len()];
        weights.push(p * (0.82 + rng.next_f64() * 0.36));
    }
    let sum: f64 = weights.iter().sum();
    let mut durs: Vec<f64> = weights
        .iter()
        .map(|w| (((total * w / sum) * 4.0).round() / 4.0).max(0.25))
        .collect();
    let mut current: f64 = durs.iter().sum();
    let mut guard = 0;
    while (current - total).abs() > 0.01 && guard < 2000 {
        guard += 1;
        let i = rng.range(n);
        if current < total {
            durs[i] += 0.25;
            current += 0.25;
        } else if durs[i] > 0.25 {
            durs[i] -= 0.25;
            current -= 0.25;
        }
    }
    durs
}

fn chord_for_beat<'a>(chords: &'a [PlanChord], beat: f64) -> &'a PlanChord {
    chords
        .iter()
        .find(|c| beat >= c.start_beat && beat < c.start_beat + c.dur_beats)
        .unwrap_or_else(|| chords.last().expect("plan always has chords"))
}

/// 把谱面拖拽的音高覆盖到旋律上：`start_beat` 匹配容差 0.05 拍。
/// 没有匹配到音符的编辑会被忽略（比如音符位置因 seed 变化而漂移）。
fn apply_melody_edits(mut notes: Vec<PlanNote>, edits: &[crate::model::MelodyEdit]) -> Vec<PlanNote> {
    if edits.is_empty() {
        return notes;
    }
    for note in notes.iter_mut() {
        if let Some(edit) = edits
            .iter()
            .find(|e| (e.start_beat - note.start_beat).abs() <= 0.05)
        {
            note.midi = edit.midi;
        }
    }
    notes
}

/// 把用户在工程/播放页修改的和弦覆盖到自动生成的进行上。
/// 同一小节出现多条编辑时以最后一条为准；非法符号会被忽略。
fn apply_chord_edits(key: &KeyInfo, chords: &mut Vec<PlanChord>, edits: &[ChordEdit]) {    if edits.is_empty() {
        return;
    }
    // 绝对拍位置 → 新和弦名。同一个小节可以有多个覆盖点（半小节/拍内）。
    let mut points: Vec<(f64, String)> = edits
        .iter()
        .filter_map(|e| {
            let name = e.name.trim();
            if name.is_empty() {
                return None;
            }
            let beat = if e.beat.is_finite() {
                e.beat.clamp(0.0, 3.99)
            } else {
                0.0
            };
            Some((e.bar as f64 * 4.0 + beat, name.to_string()))
        })
        .collect();
    if points.is_empty() {
        return;
    }
    points.sort_by(|a, b| a.0.partial_cmp(&b.0).unwrap_or(std::cmp::Ordering::Equal));

    let original = std::mem::take(chords);
    let mut prev: Option<Vec<i32>> = None;
    for chord in original {
        let chord_end = chord.start_beat + chord.dur_beats;
        // 落在这一小节内部的覆盖点：起点可以正好落在和弦起点。
        let mut bounds: Vec<(f64, Option<&str>)> = vec![(chord.start_beat, None)];
        for (pos, name) in &points {
            if *pos < chord.start_beat - 0.01 || *pos >= chord_end - 0.01 {
                continue;
            }
            if (*pos - chord.start_beat).abs() < 0.01 {
                bounds[0].1 = Some(name.as_str());
            } else if let Some(slot) = bounds.iter_mut().find(|(p, _)| (*p - *pos).abs() < 0.01)
            {
                slot.1 = Some(name.as_str());
            } else {
                bounds.push((*pos, Some(name.as_str())));
            }
        }
        bounds.sort_by(|a, b| a.0.partial_cmp(&b.0).unwrap_or(std::cmp::Ordering::Equal));

        for i in 0..bounds.len() {
            let seg_start = bounds[i].0;
            let seg_end = bounds.get(i + 1).map(|b| b.0).unwrap_or(chord_end);
            if seg_end - seg_start < 0.08 {
                continue;
            }
            let mut seg = chord.clone();
            seg.start_beat = seg_start;
            seg.dur_beats = seg_end - seg_start;
            if let Some(name) = bounds[i].1 {
                if let Some((root_pc, quality)) = parse_chord_symbol(name) {
                    seg.voicing = voicing_for_root(root_pc, quality, prev.as_deref());
                    seg.name = format!("{}{}", note_name(root_pc), quality.suffix());
                    seg.degree = chord_degree_label(key, root_pc, quality);
                    seg.root_pc = root_pc;
                    seg.bass_midi = (36 + root_pc).clamp(28, 55);
                }
            }
            prev = Some(seg.voicing.clone());
            chords.push(seg);
        }
    }
}

fn generate_line_notes(
    rng: &mut Rng,
    key: &KeyInfo,
    chords: &[PlanChord],
    text: &str,
    start_beat: f64,
    beats: f64,
    chorus: bool,
    style: &StyleProfile,
    section_name: &str,
    base_midi: i32,
) -> Vec<PlanNote> {
    let units = syllables(text);
    if units.is_empty() {
        return Vec::new();
    }
    let n = units.len().min(26);
    let total = (beats - 0.75).max(2.0);
    let durs = rhythm(rng, n, total, style);
    let scale_pcs: Vec<i32> = key
        .scale
        .iter()
        .map(|i| (key.root_pc + i).rem_euclid(12))
        .collect();
    let center = base_midi + 6;
    let mut notes = Vec::with_capacity(n);
    let mut current = nearest_chord_tone(
        center - 2,
        &chord_for_beat(chords, start_beat).voicing,
    );
    let mut beat = start_beat;

    for i in 0..n {
        let chord = chord_for_beat(chords, beat);
        let strong = ((beat - start_beat) % 2.0).abs() < 0.01;
        let last = i + 1 == n;
        if i == 0 {
            current = nearest_chord_tone(center - 2, &chord.voicing);
        } else if last {
            let mut target = nearest_chord_tone(current, &chord.voicing);
            if chorus {
                let tonic = nearest_chord_tone(base_midi, &chord.voicing);
                if (tonic - current).abs() <= 7 {
                    target = tonic;
                }
            }
            current = target;
        } else if strong {
            current = nearest_chord_tone(current, &chord.voicing);
        } else {
            // Weighted stepwise motion with a gentle pull back to the centre.
            let intervals = [-3, -2, -1, -1, -1, 0, 1, 1, 1, 2, 3];
            let mut best = current;
            let mut best_score = f64::MIN;
            for _ in 0..7 {
                let step = intervals[rng.range(intervals.len())];
                let candidate = current + step;
                if candidate < base_midi - 5 || candidate > base_midi + 15 {
                    continue;
                }
                let pc = candidate.rem_euclid(12);
                if !scale_pcs.contains(&pc) {
                    continue;
                }
                let contour = ((i as f64 / n as f64) * std::f64::consts::PI).sin();
                let target = base_midi as f64 + 3.0 + contour * 5.0;
                let mut score = -(candidate as f64 - target).abs() * 0.22
                    + rng.next_f64() * 1.4
                    - (step.abs() as f64) * 0.12;
                if chord.voicing.iter().any(|v| v.rem_euclid(12) == pc) {
                    score += 0.55;
                }
                if score > best_score {
                    best_score = score;
                    best = candidate;
                }
            }
            current = best;
        }
        current = current.clamp(base_midi - 6, base_midi + 16);
        let dur = durs[i];
        let vel = (0.58 + style.lead * 0.16 + if strong { 0.05 } else { 0.0 }
            + rng.next_f32() * 0.08)
            .clamp(0.35, 1.0);
        notes.push(PlanNote {
            start_beat: beat,
            dur_beats: dur * 0.94,
            midi: current,
            velocity: vel,
            syllable: units[i].clone(),
            section_name: section_name.to_string(),
        });
        beat += dur;
    }
    notes
}

fn generate_instrumental_notes(
    rng: &mut Rng,
    chords: &[PlanChord],
    start_beat: f64,
    beats: f64,
    section_name: &str,
    base_midi: i32,
) -> Vec<PlanNote> {
    let mut notes = Vec::new();
    let bars = (beats / 4.0).ceil() as usize;
    for bar in 0..bars {
        let bar_beat = start_beat + bar as f64 * 4.0;
        if bar_beat >= start_beat + beats {
            break;
        }
        let chord = chord_for_beat(chords, bar_beat);
        let high: Vec<i32> = chord.voicing.iter().map(|n| n + 12).collect();
        let pattern = [0usize, 2, 1, 2];
        for (k, idx) in pattern.iter().enumerate() {
            let note_beat = bar_beat + k as f64 * 0.75;
            if note_beat >= start_beat + beats {
                break;
            }
            let midi = high[*idx % high.len()].max(base_midi);
            notes.push(PlanNote {
                start_beat: note_beat,
                dur_beats: 0.7,
                midi,
                velocity: 0.48 + rng.next_f32() * 0.12,
                syllable: String::new(),
                section_name: section_name.to_string(),
            });
        }
    }
    notes
}

pub fn build(req: &ComposeRequest) -> Result<SongPlan, String> {
    let seed = if req.seed == 0 {
        crate::text::now_seed()
    } else {
        req.seed
    };
    let mut rng = Rng::new(seed ^ 0x1F3D_5B79_2468_ACE1);
    let bpm = if req.bpm == 0 {
        92.0
    } else {
        req.bpm.clamp(50, 180) as f64
    };
    let mood = if req.mood.trim().is_empty() {
        "温柔".to_string()
    } else {
        req.mood.trim().to_string()
    };
    let style = crate::style::blended_profile(&req.style, &req.secondary_style, req.style_mix, &mood);
    let vocal_engine = match req.vocal_engine.trim().to_lowercase().as_str() {
        "tts" | "cloud" | "cloud-tts" => "tts".to_string(),
        "off" | "none" => "off".to_string(),
        "onnx" | "vits-onnx" | "onnx-vits" | "onnx-model" => "onnx".to_string(),
        "soulx" | "soul-x" | "soulx-singer" | "soulx_singer" | "soulx-singer-int8" => {
            "soulx".to_string()
        }
        "hifi" | "hi-fi" | "neural" | "vits" | "so-vits" | "so_vits" | "model" => {
            "hifi".to_string()
        }
        _ => "synth".to_string(),
    };
    let mix = req.mix.sanitized();
    let (mut timbre, voice_model) = if vocal_engine == "hifi"
        || vocal_engine == "onnx"
        || vocal_engine == "soulx"
    {
        crate::voice::resolve_timbre(&req.voice_model, &req.voice_models_dir)
    } else {
        (VoiceTimbre::default(), String::new())
    };
    if vocal_engine == "soulx" && req.voice_diff_steps > 0 {
        timbre.onnx.diff_steps = req.voice_diff_steps.clamp(2, 64);
    }
    let key = parse_key(&req.key, &mood, &req.style);
    let dreamy = style.dreamy || mood.contains("梦") || mood.contains("温柔");

    let mut parsed = if req.vocal {
        normalize_sections(parse_lyrics(&req.lyrics))
    } else {
        Vec::new()
    };
    if parsed.is_empty() {
        parsed.push(ParsedSection {
            name: "纯音乐".to_string(),
            kind: SectionKind::Instrumental,
            lines: Vec::new(),
        });
    }

    // Build the song form with a short intro and outro.
    let mut form: Vec<(SectionKind, String, Vec<String>, f64)> = Vec::new();
    if parsed.first().map(|s| s.kind) != Some(SectionKind::Intro) {
        form.push((SectionKind::Intro, "前奏".to_string(), Vec::new(), 16.0));
    }
    for s in parsed {
        let beats = if s.lines.is_empty() {
            16.0
        } else {
            let total: f64 = s.lines.iter().map(|l| line_beats(l)).sum();
            ((total / 4.0).ceil() * 4.0).max(8.0)
        };
        form.push((s.kind, s.name, s.lines, beats));
    }
    if form.last().map(|s| s.0) != Some(SectionKind::Outro) {
        form.push((SectionKind::Outro, "尾声".to_string(), Vec::new(), 16.0));
    }

    let chorus_prog = chorus_progression(&key, &req.style, &mood);
    let verse_prog = verse_progression(&key, &req.style, &mood);
    let pre_prog = pre_progression(&key);
    let bridge_prog = bridge_progression(&key);

    let mut sections: Vec<PlanSection> = Vec::new();
    let mut chords: Vec<PlanChord> = Vec::new();
    let mut lines: Vec<PlanLine> = Vec::new();
    let mut cursor = 0.0f64;
    let mut prev_voicing: Option<Vec<i32>> = None;

    for (kind, name, lyric_lines, beats) in &form {
        let start = cursor;
        let bars = (*beats / 4.0).ceil() as usize;
        let prog: Vec<usize> = match kind {
            SectionKind::Intro | SectionKind::Outro | SectionKind::Instrumental => {
                chorus_prog.clone()
            }
            SectionKind::Verse => verse_prog.clone(),
            SectionKind::PreChorus => pre_prog.clone(),
            SectionKind::Chorus => chorus_prog.clone(),
            SectionKind::Bridge => bridge_prog.clone(),
        };
        let mut section_lines = Vec::new();
        let mut line_cursor = start;
        for text in lyric_lines {
            let lb = line_beats(text);
            section_lines.push(PlanLine {
                text: text.clone(),
                start_beat: line_cursor,
                beats: lb,
                section_name: name.clone(),
                notes: Vec::new(),
            });
            line_cursor += lb;
        }

        for bar in 0..bars {
            let bar_beat = start + bar as f64 * 4.0;
            let mut degree = prog[bar % prog.len()];
            if bar + 1 == bars {
                if matches!(kind, SectionKind::Chorus | SectionKind::Outro) {
                    degree = 0;
                } else if *kind != SectionKind::Intro {
                    degree = 4;
                }
            }
            let mut quality: Quality = diatonic_quality(&key, degree);
            if dreamy {
                quality = crate::theory::extend_quality(quality, &key, degree, true);
            }
            let shape: ChordShape = make_chord(
                &key,
                degree,
                quality,
                prev_voicing.as_deref(),
                style.dreamy,
            );
            prev_voicing = Some(shape.voicing.clone());
            chords.push(PlanChord {
                start_beat: bar_beat,
                dur_beats: 4.0,
                name: shape.name,
                degree: shape.degree_label,
                root_pc: shape.root_pc,
                voicing: shape.voicing,
                bass_midi: shape.bass_midi,
                section_name: name.clone(),
            });
        }

        sections.push(PlanSection {
            kind: *kind,
            name: name.clone(),
            start_beat: start,
            beats: *beats,
            energy: kind.energy(),
            lines: section_lines,
        });
        cursor += *beats;
    }

    // 用户逐小节修改的和弦在这里覆盖自动进行，再交给旋律生成。
    apply_chord_edits(&key, &mut chords, &req.chord_edits);

    // Melody, with exact reuse of a repeated chorus so the hook is memorable.
    let mut melody_cache: HashMap<String, Vec<PlanNote>> = HashMap::new();
    let base_midi = 62 + key.root_pc;
    for section in sections.iter_mut() {
        if section.kind == SectionKind::Instrumental {
            let notes = generate_instrumental_notes(
                &mut rng,
                &chords,
                section.start_beat,
                section.beats,
                &section.name,
                base_midi,
            );
            section.lines = Vec::new();
            section.lines.push(PlanLine {
                text: String::new(),
                start_beat: section.start_beat,
                beats: section.beats,
                section_name: section.name.clone(),
                notes: notes.clone(),
            });
            continue;
        }
        if section.lines.is_empty() {
            continue;
        }
        let cache_key = format!(
            "{}|{}",
            section.kind.key(),
            section
                .lines
                .iter()
                .map(|l| l.text.as_str())
                .collect::<Vec<_>>()
                .join("\u{1f}")
        );
        let cached = melody_cache.get(&cache_key).cloned();
        if let Some(cached) = cached {
            let offset = section.start_beat;
            for line in section.lines.iter_mut() {
                let rel_start = line.start_beat - section.start_beat;
                let rel_end = rel_start + line.beats;
                line.notes = cached
                    .iter()
                    .filter(|n| n.start_beat >= rel_start - 0.01 && n.start_beat < rel_end - 0.01)
                    .cloned()
                    .map(|mut n| {
                        n.start_beat += offset;
                        n.section_name = section.name.clone();
                        n
                    })
                    .collect();
            }
            continue;
        }
        let chorus = section.kind == SectionKind::Chorus;
        let mut all_notes = Vec::new();
        for line in section.lines.iter_mut() {
            let notes = generate_line_notes(
                &mut rng,
                &key,
                &chords,
                &line.text,
                line.start_beat,
                line.beats,
                chorus,
                &style,
                &section.name,
                base_midi,
            );
            line.notes = notes.clone();
            all_notes.extend(notes);
        }
        let relative: Vec<PlanNote> = all_notes
            .into_iter()
            .map(|mut n| {
                n.start_beat -= section.start_beat;
                n
            })
            .collect();
        melody_cache.insert(cache_key, relative);
    }

    for section in &sections {
        for line in &section.lines {
            if !line.text.is_empty() {
                lines.push(line.clone());
            }
        }
    }
    let notes: Vec<PlanNote> = sections
        .iter()
        .flat_map(|s| s.lines.iter().flat_map(|l| l.notes.clone()))
        .collect();
    // 谱面拖拽改音高：按 start_beat 覆盖旋律音（容差 0.05 拍）。
    let notes = apply_melody_edits(notes, &req.melody_edits);

    let title = if !req.title.trim().is_empty() {
        truncate_chars(req.title.trim(), 24)
    } else if let Some(first) = lines.first() {
        truncate_chars(&first.text.replace('，', " "), 20)
    } else {
        "未命名旋律".to_string()
    };

    let lyrics_text = if req.vocal && !lines.is_empty() {
        let mut out = String::new();
        let mut last_section = String::new();
        for line in &lines {
            if line.section_name != last_section {
                if !out.is_empty() {
                    out.push('\n');
                }
                out.push('[');
                out.push_str(&line.section_name);
                out.push_str("]\n");
                last_section = line.section_name.clone();
            }
            out.push_str(&line.text);
            out.push('\n');
        }
        out.trim_end().to_string()
    } else {
        String::new()
    };

    // 多声部：按和弦给旋律配和声（默认只加在副歌）。
    let harmony_settings = req.harmony.sanitized();
    let harmony = crate::harmony::build(&notes, &chords, &sections, &key, &harmony_settings);

    Ok(SongPlan {
        title,
        style,
        secondary_style: req.secondary_style.trim().to_string(),
        style_mix: req.style_mix.clamp(0.0, 1.0),
        mood,
        key,
        bpm,
        seed,
        vocal: req.vocal,
        vocal_engine,
        sections,
        chords,
        notes,
        lines,
        total_beats: cursor.max(16.0),
        lyrics_text,
        mix,
        chord_edits: req.chord_edits.clone(),
        timbre,
        voice_model,
        harmony,
        harmony_settings,
    })
}

/// A helper used by the host demo and tests.
pub fn demo_plan(topic: &str) -> Result<SongPlan, String> {
    let lyric_req = crate::model::LyricRequest {
        topic: topic.to_string(),
        title: String::new(),
        mood: "温柔".to_string(),
        style: "流行".to_string(),
        keywords: vec!["晚风".to_string(), "星光".to_string()],
        seed: 20261130,
    };
    let lyrics = crate::lyrics::generate(&lyric_req)?;
    let req = ComposeRequest {
        title: lyrics.title.clone(),
        lyrics: lyrics.full_text,
        style: "流行".to_string(),
        secondary_style: String::new(),
        style_mix: 0.0,
        mood: "温柔".to_string(),
        key: "C".to_string(),
        bpm: 92,
        seed: 20261130,
        output_dir: ".".to_string(),
        vocal: true,
        vocal_engine: "synth".to_string(),
        ..Default::default()
    };
    build(&req)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn melody_edits_override_pitch_by_start_beat() {
        let base = ComposeRequest {
            lyrics: "晚风吹过天台\n星光落进口袋".to_string(),
            style: "流行".to_string(),
            key: "C".to_string(),
            bpm: 96,
            seed: 11,
            vocal: true,
            vocal_engine: "hifi".to_string(),
            ..Default::default()
        };
        let plain = build(&base).unwrap();
        assert!(!plain.notes.is_empty());
        // 把第二颗音改到固定的 midi，容差内能命中、容差外忽略。
        let target = plain.notes[1].start_beat;
        let midi = plain.notes[1].midi;
        let req = ComposeRequest {
            melody_edits: vec![crate::model::MelodyEdit {
                start_beat: target,
                midi: 77,
            }],
            ..base.clone()
        };
        let edited = build(&req).unwrap();
        assert_eq!(edited.notes[1].midi, 77);
        assert_eq!(edited.notes[1].start_beat, plain.notes[1].start_beat);
        // 其它音符不受影响。
        assert_eq!(edited.notes[0].midi, plain.notes[0].midi);
        assert_ne!(midi, 77, "样例假定原音高与目标不同");
        // 不存在的位置：整体不变。
        let miss = ComposeRequest {
            melody_edits: vec![crate::model::MelodyEdit {
                start_beat: 99999.0,
                midi: 60,
            }],
            ..base.clone()
        };
        let untouched = build(&miss).unwrap();
        assert_eq!(untouched.notes[1].midi, plain.notes[1].midi);
    }

    #[test]
    fn chord_edits_override_arrangement() {        let req = ComposeRequest {
            title: "测试".to_string(),
            lyrics: "[主歌]\n晚风吹过天台\n星光落进口袋".to_string(),
            style: "流行".to_string(),
            key: "C".to_string(),
            bpm: 96,
            seed: 7,
            vocal: true,
            vocal_engine: "hifi".to_string(),
            chord_edits: vec![ChordEdit {
                bar: 0,
                beat: 0.0,
                name: "Am7".to_string(),
            }],
            ..Default::default()
        };
        let built = build(&req).unwrap();
        assert_eq!(built.chords[0].name, "Am7");
        assert_eq!(built.chords[0].degree, "vi7");
        assert_eq!(built.vocal_engine, "hifi");
    }

    #[test]
    fn half_bar_edit_splits_chord() {
        let req = ComposeRequest {
            lyrics: "晚风吹过天台\n星光落进口袋".to_string(),
            style: "流行".to_string(),
            key: "C".to_string(),
            bpm: 96,
            seed: 3,
            chord_edits: vec![ChordEdit {
                bar: 1,
                beat: 2.0,
                name: "G".to_string(),
            }],
            ..Default::default()
        };
        let built = build(&req).unwrap();
        // 第 1 小节被切成两段：前半段保留原和弦，后半段是 G。
        let bar1: Vec<_> = built
            .chords
            .iter()
            .filter(|c| c.start_beat >= 4.0 - 0.01 && c.start_beat < 8.0 - 0.01)
            .collect();
        assert_eq!(bar1.len(), 2, "第 1 小节应被切成两段");
        assert!((bar1[0].start_beat - 4.0).abs() < 0.01);
        assert!((bar1[1].start_beat - 6.0).abs() < 0.01);
        assert_eq!(bar1[1].name, "G");
        assert!((bar1[1].dur_beats - 2.0).abs() < 0.01);
        // 后半段不能改变总小节数的时间轴
        let total: f64 = built.chords.iter().map(|c| c.dur_beats).sum();
        assert!(total > 0.0);
    }

    #[test]
    fn mix_settings_are_sanitized() {
        let mut req = ComposeRequest {
            lyrics: "晚风吹过天台".to_string(),
            style: "流行".to_string(),
            bpm: 90,
            seed: 1,
            ..Default::default()
        };
        req.mix.drums = 9.0;
        req.mix.width = 4.0;
        let built = build(&req).unwrap();
        assert!(built.mix.drums <= 2.0);
        assert!(built.mix.width <= 1.8);
    }
}
