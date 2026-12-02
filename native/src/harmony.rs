//! 多声部：按当前和弦给主旋律自动分配和声声部。
//!
//! 以前副歌里那条「和声」是硬编码的 `midi - 3/4`（大调减三度、小调减四度），
//! 既不看和弦也不做声部进行，碰到转位或七和弦经常出现二度撞音。
//!
//! 这里改成真正的分配逻辑：
//!
//! 1. 用调内音阶把旋律音往下（或往上）走 N 个**音级**，得到「理论上的三度/六度」；
//! 2. 把这个音吸附到当前和弦的音（和弦决定听起来协不协和）；
//! 3. 参考上一颗和声音做级进优先的声部进行，避免大跳；
//! 4. 限制在可唱音域内，且绝不给到同度。
//!
//! 输出仍是 `PlanNote`，因此可以和主旋律走同一套人声引擎（同词同音节），
//! 也可以交给 lead 音色当器乐声部。

use crate::model::HarmonySettings;
use crate::plan::{PlanChord, PlanNote, PlanSection};
use crate::text::SectionKind;
use crate::theory::{chord_pitch_classes, KeyInfo};

/// 可唱音域（含和声），超过就换八度或放弃该音。
const SING_MIN: i32 = 41; // F2
const SING_MAX: i32 = 84; // C6

/// 一个和声声部最多允许的跨度（相对旋律），超过视为不可唱。
const MAX_SPAN: i32 = 14;

/// 按调式把 `midi` 走 `steps` 个音级，返回 `dir` 方向上的落点（未吸附和弦）。
///
/// 用「绝对音级索引」计算：`绝对音级 = 八度 × 音级数 + 调内位置`，
/// 这样跨 7 个音级（一个八度）以上也能正确落八度 —— 旧实现只按最近八度取音，
/// 走 9 步和走 2 步会落进同一个八度，四声部的「十度」直接塌掉。
pub fn diatonic_step(key: &KeyInfo, midi: i32, steps: i32, dir: i32) -> i32 {
    let scale: &[i32] = if key.scale.is_empty() {
        &key.diatonic
    } else {
        &key.scale
    };
    let len = scale.len() as i32;
    if len == 0 {
        // 没有音阶信息时退化成一个可听的大三度。
        return midi + dir * (steps + 1);
    }
    let pc = midi.rem_euclid(12);
    // 旋律可能落在五声音阶上，取最近的调内音作为参照。
    let mut idx = 0usize;
    let mut best = i32::MAX;
    for (i, semi) in scale.iter().enumerate() {
        let d = (semi.rem_euclid(12) - pc + 12).rem_euclid(12);
        let d = d.min(12 - d);
        if d < best {
            best = d;
            idx = i;
        }
    }
    // 绝对音级：midi 所在八度里的调内位置 + 偏移 steps 个音级。
    let abs_idx = midi.div_euclid(12) * len + idx as i32 + dir * steps;
    let target_pc = scale[abs_idx.rem_euclid(len) as usize].rem_euclid(12);
    let target_octave = abs_idx.div_euclid(len) * 12;
    target_octave + target_pc
}

/// 把音高吸附到和弦音：优先顺着和声方向找最近的，再考虑反向。
pub fn snap_to_chord(target: i32, pcs: &[i32], dir: i32) -> i32 {
    if pcs.is_empty() || pcs.contains(&target.rem_euclid(12)) {
        return target;
    }
    for d in 1..=4 {
        let a = target + dir * d;
        if pcs.contains(&a.rem_euclid(12)) {
            return a;
        }
        let b = target - dir * d;
        if pcs.contains(&b.rem_euclid(12)) {
            return b;
        }
    }
    target
}

/// 声部进行：在目标音附近挑一个和弦音，尽量贴近上一颗和声音。
pub fn voice_lead(target: i32, prev: Option<i32>, pcs: &[i32], dir: i32, melody: i32) -> i32 {
    let Some(prev) = prev else {
        return target;
    };
    let mut best = target;
    let mut best_cost = f32::MAX;
    for delta in -2..=2 {
        let c = target + delta;
        if !pcs.is_empty() && !pcs.contains(&c.rem_euclid(12)) {
            continue;
        }
        if (c - melody).abs() < 2 {
            continue; // 不许撞同度/二度
        }
        if dir < 0 && c >= melody {
            continue;
        }
        if dir > 0 && c <= melody {
            continue;
        }
        let leap = (c - prev).abs() as f32;
        let cost = leap * 1.6 + (delta.abs() as f32) * 0.9;
        if cost < best_cost {
            best_cost = cost;
            best = c;
        }
    }
    best
}

fn chord_at(chords: &[PlanChord], beat: f64) -> Option<&PlanChord> {
    chords
        .iter()
        .find(|c| beat >= c.start_beat && beat < c.start_beat + c.dur_beats)
        .or_else(|| chords.last())
}

fn is_chorus(sections: &[PlanSection], name: &str) -> bool {
    sections
        .iter()
        .find(|s| s.name == name)
        .map(|s| s.kind == SectionKind::Chorus)
        .unwrap_or(false)
}

/// 把 `[start, start + dur)` 按和弦变化切成段。
///
/// `rhythm = chord` 时和声跟着和弦换音：即使旋律是一个长音，和声也会在
/// 和弦边界处重新吸附到新和弦上（听起来像「和声切分」）。
/// 少于 0.24 拍的碎片并入上一段；同一段里同一和弦只出现一次。
fn chord_segments<'a>(
    chords: &'a [PlanChord],
    start: f64,
    dur: f64,
) -> Vec<(f64, f64, &'a PlanChord)> {
    let end = start + dur;
    let mut segs: Vec<(f64, f64, &'a PlanChord)> = Vec::new();
    for c in chords {
        let ce = c.start_beat + c.dur_beats;
        if ce <= start || c.start_beat >= end {
            continue;
        }
        let s = c.start_beat.max(start);
        let e = ce.min(end);
        if let Some(last) = segs.last_mut() {
            if std::ptr::eq(last.2, c) {
                last.1 = e;
                continue;
            }
        }
        if e - s < 0.24 {
            if let Some(last) = segs.last_mut() {
                last.1 = e;
            }
            continue;
        }
        segs.push((s, e, c));
    }
    if segs.is_empty() {
        if let Some(c) = chord_at(chords, start) {
            segs.push((start, end, c));
        }
    }
    segs
}

/// 各声部的叠置音程（相对旋律的半音数，`dir` 方向）。
///
/// 三度模式：三度 / 五度 / 八度 / 十度 —— 经典的「往下叠」堆法，
/// 避免了旧实现 `steps * (v+1)` 在 v=2 时撞出三全音的问题。
fn span_table(mode: &str) -> [i32; 4] {
    match mode {
        "sixth" => [5, 7, 9, 12],
        "octave" => [7, 9, 11, 12],
        _ => [2, 4, 7, 9], // third
    }
}

/// 在调内音阶里挑一个级进经过音：从 `from` 走向 `to`（相距三度）时插在中间。
fn passing_pitch(key: &KeyInfo, from: i32, to: i32) -> i32 {
    let scale: &[i32] = if key.scale.is_empty() {
        &key.diatonic
    } else {
        &key.scale
    };
    let step = (to - from).signum();
    // 优先取距离 1 的那个音级，不在调内就退到距离 2 的。
    for d in [1, 2] {
        let cand = from + step * d;
        if scale.is_empty() || scale.iter().any(|s| s.rem_euclid(12) == cand.rem_euclid(12)) {
            return cand;
        }
    }
    from + step
}

/// 生成和声声部。空输入、`mode = off` 或无旋律音节时返回空。
pub fn build(
    melody: &[PlanNote],
    chords: &[PlanChord],
    sections: &[PlanSection],
    key: &KeyInfo,
    settings: &HarmonySettings,
) -> Vec<PlanNote> {
    let s = settings.sanitized();
    if s.mode == "off" || melody.is_empty() || chords.is_empty() {
        return Vec::new();
    }
    let dir: i32 = if s.direction == "above" { 1 } else { -1 };
    let voices = s.voices.clamp(1, 4) as usize;
    let spans = span_table(&s.mode);
    let follow_chords = s.rhythm == "chord";
    // 每个声部单独收集，便于做延留音 / 经过音的声部内处理。
    let mut voice_notes: Vec<Vec<PlanNote>> = vec![Vec::new(); voices];
    // 声部内的「上一颗音」与它所属的和弦：延留音只在换和弦处触发。
    let mut prev_pitch: Vec<Option<i32>> = vec![None; voices];
    let mut prev_chord: Vec<usize> = vec![usize::MAX; voices];

    for note in melody {
        if note.syllable.is_empty() || note.dur_beats < 0.24 {
            continue;
        }
        if s.chorus_only && !is_chorus(sections, &note.section_name) {
            continue;
        }
        // 和声声部跟旋律的时间对齐方式：跟旋律 = 一个音一颗；跟和弦 = 按和弦切段。
        let segments = if follow_chords {
            chord_segments(chords, note.start_beat, note.dur_beats)
        } else {
            let seg_dur = (note.dur_beats * 0.97).max(0.12);
            chord_at(chords, note.start_beat).map(|c| vec![(note.start_beat, note.start_beat + seg_dur, c)])
                .unwrap_or_default()
        };
        for (seg_start, seg_end, chord) in segments {
            let seg_dur = (seg_end - seg_start).max(0.12);
            let pcs = {
                let pcs = chord_pitch_classes(&chord.voicing);
                if pcs.is_empty() {
                    pcs_from_root(chord.root_pc)
                } else {
                    pcs
                }
            };
            // 这一拍已经被谁占了：旋律 + 本段里已放好的和声声部，防止撞音。
            let mut placed: Vec<i32> = vec![note.midi];
            let chord_id = chord as *const PlanChord as usize;
            for v in 0..voices {
                let mut target = diatonic_step(key, note.midi, spans[v], dir);
                target = snap_to_chord(target, &pcs, dir);
                target = voice_lead(target, prev_pitch[v], &pcs, dir, note.midi);
                // 音域与跨度：超出就压回八度，仍不合适则放弃该声部这一颗音。
                let mut fixed = target;
                while fixed > SING_MAX && fixed - 12 >= SING_MIN {
                    fixed -= 12;
                }
                while fixed < SING_MIN && fixed + 12 <= SING_MAX {
                    fixed += 12;
                }
                if fixed < SING_MIN || fixed > SING_MAX {
                    continue;
                }
                if (fixed - note.midi).abs() > (MAX_SPAN).max(spans[v] + 9)
                    || (fixed - note.midi).abs() < 2
                {
                    continue;
                }
                // 声部间不许撞：跟旋律或更低声部距离小于 2 个半音就跳过。
                if placed.iter().any(|p| (*p - fixed).abs() < 2) {
                    continue;
                }

                let gain_v = (note.velocity * 0.72).clamp(0.05, 1.0);
                // 延留音：换和弦后新目标和声离上一颗只差 1-2 个半音、且上一颗
                // 不在新和弦里 —— 先保持旧音制造不协和，再解决到新和弦音。
                let suspending = s.suspension
                    && seg_dur >= 0.8
                    && prev_chord[v] != chord_id
                    && prev_pitch[v].is_some()
                    && (prev_pitch[v].unwrap() - fixed).abs() <= 2
                    && (prev_pitch[v].unwrap() - fixed).abs() >= 1
                    && !pcs.contains(&prev_pitch[v].unwrap().rem_euclid(12));
                if suspending {
                    let held = prev_pitch[v].unwrap();
                    let hold_dur = seg_dur * 0.35;
                    voice_notes[v].push(PlanNote {
                        start_beat: seg_start,
                        dur_beats: hold_dur,
                        midi: held,
                        velocity: gain_v * 0.6,
                        syllable: note.syllable.clone(),
                        section_name: note.section_name.clone(),
                    });
                    voice_notes[v].push(PlanNote {
                        start_beat: seg_start + hold_dur,
                        dur_beats: seg_dur - hold_dur,
                        midi: fixed,
                        velocity: gain_v,
                        syllable: note.syllable.clone(),
                        section_name: note.section_name.clone(),
                    });
                } else {
                    voice_notes[v].push(PlanNote {
                        start_beat: seg_start,
                        dur_beats: seg_dur,
                        midi: fixed,
                        velocity: gain_v,
                        syllable: note.syllable.clone(),
                        section_name: note.section_name.clone(),
                    });
                }
                prev_pitch[v] = Some(fixed);
                prev_chord[v] = chord_id;
                placed.push(fixed);
            }
        }
    }

    // 经过音：同一声部里首尾相接、相距三度的两颗长音之间，插一颗级进音。
    if s.passing {
        for v in 0..voices {
            let notes = &mut voice_notes[v];
            let mut out: Vec<PlanNote> = Vec::with_capacity(notes.len() + 2);
            for i in 0..notes.len() {
                let a = notes[i].clone();
                let next = notes.get(i + 1);
                let contiguous = next
                    .map(|b| (b.start_beat - (a.start_beat + a.dur_beats)).abs() < 0.1)
                    .unwrap_or(false);
                let interval = next.map(|b| b.midi - a.midi).unwrap_or(0);
                let interval = interval.abs();
                if contiguous && a.dur_beats >= 0.5 && (interval == 3 || interval == 4) {
                    let b = next.unwrap();
                    let keep = a.dur_beats * 0.55;
                    let p = passing_pitch(key, a.midi, b.midi);
                    // 经过音不许贴着旋律或超出音域，不行就保留原来的完整长音。
                    if (p - a.midi).abs() >= 1
                        && (p - b.midi).abs() >= 1
                        && p >= SING_MIN
                        && p <= SING_MAX
                    {
                        let mut a2 = a.clone();
                        a2.dur_beats = keep;
                        out.push(a2);
                        out.push(PlanNote {
                            start_beat: a.start_beat + keep,
                            dur_beats: a.dur_beats - keep,
                            midi: p,
                            velocity: a.velocity * 0.6,
                            syllable: a.syllable.clone(),
                            section_name: a.section_name.clone(),
                        });
                    } else {
                        out.push(a);
                    }
                } else {
                    out.push(a);
                }
            }
            voice_notes[v] = out;
        }
    }

    let mut out: Vec<PlanNote> = voice_notes.into_iter().flatten().collect();
    out.sort_by(|a, b| {
        a.start_beat
            .partial_cmp(&b.start_beat)
            .unwrap_or(std::cmp::Ordering::Equal)
            .then(a.midi.cmp(&b.midi))
    });
    out
}

/// 三和弦兜底（voicing 为空时用根音构一个）。
fn pcs_from_root(root_pc: i32) -> Vec<i32> {
    vec![
        root_pc.rem_euclid(12),
        (root_pc + 4).rem_euclid(12),
        (root_pc + 7).rem_euclid(12),
    ]
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::theory::parse_key;

    fn note(beat: f64, midi: i32, syl: &str, section: &str) -> PlanNote {
        PlanNote {
            start_beat: beat,
            dur_beats: 1.0,
            midi,
            velocity: 0.8,
            syllable: syl.to_string(),
            section_name: section.to_string(),
        }
    }

    fn chord(beat: f64, root_pc: i32, voicing: Vec<i32>) -> PlanChord {
        PlanChord {
            start_beat: beat,
            dur_beats: 4.0,
            name: "test".to_string(),
            degree: "I".to_string(),
            root_pc,
            voicing,
            bass_midi: 36 + root_pc,
            section_name: "副歌".to_string(),
        }
    }

    fn settings(mode: &str) -> HarmonySettings {
        HarmonySettings {
            mode: mode.to_string(),
            direction: "below".to_string(),
            chorus_only: false,
            gain: 0.55,
            engine: "voice".to_string(),
            voices: 1,
            passing: false,
            suspension: false,
            rhythm: "melody".to_string(),
        }
    }

    #[test]
    fn third_below_lands_on_chord_tone() {
        let key = parse_key("C", "温柔", "流行");
        let chords = vec![chord(0.0, 0, vec![60, 64, 67])]; // C
        let melody = vec![note(0.0, 76, "啦", "副歌")]; // E5
        let out = build(&melody, &chords, &[], &key, &settings("third"));
        assert_eq!(out.len(), 1);
        // C 和弦里 E5 下方的三度只能是 C5（不是 A4，A 不在和弦里）。
        assert_eq!(out[0].midi, 72);
        assert_eq!(out[0].syllable, "啦");
    }

    #[test]
    fn harmony_follows_chord_changes_not_fixed_interval() {
        let key = parse_key("C", "温柔", "流行");
        // 前半 C、后半 G：同一个旋律音 E5 应该得到不同的和声音（C5 → B4）。
        let chords = vec![
            chord(0.0, 0, vec![60, 64, 67]),
            PlanChord {
                start_beat: 4.0,
                dur_beats: 4.0,
                name: "G".to_string(),
                degree: "V".to_string(),
                root_pc: 7,
                voicing: vec![59, 62, 67],
                bass_midi: 43,
                section_name: "副歌".to_string(),
            },
        ];
        let melody = vec![note(0.0, 76, "啦", "副歌"), note(4.0, 76, "啦", "副歌")];
        let out = build(&melody, &chords, &[], &key, &settings("third"));
        assert_eq!(out.len(), 2);
        assert_eq!(out[0].midi, 72); // C 和弦 → C5
        assert_eq!(out[1].midi, 71); // G 和弦 → B4（C 不是和弦音）
        assert_ne!(out[0].midi, out[1].midi);
    }

    #[test]
    fn chorus_only_filters_verses() {
        let key = parse_key("G", "温柔", "流行");
        let chords = vec![chord(0.0, 7, vec![59, 62, 67])];
        let sections = vec![
            PlanSection {
                kind: SectionKind::Verse,
                name: "主歌".to_string(),
                start_beat: 0.0,
                beats: 4.0,
                energy: 0.4,
                lines: Vec::new(),
            },
            PlanSection {
                kind: SectionKind::Chorus,
                name: "副歌".to_string(),
                start_beat: 4.0,
                beats: 4.0,
                energy: 0.9,
                lines: Vec::new(),
            },
        ];
        let melody = vec![note(0.0, 71, "啊", "主歌"), note(4.0, 71, "啊", "副歌")];
        let mut s = settings("third");
        s.chorus_only = true;
        let out = build(&melody, &chords, &sections, &key, &s);
        assert_eq!(out.len(), 1);
        assert_eq!(out[0].section_name, "副歌");
    }

    #[test]
    fn two_voices_stack_thirds() {
        let key = parse_key("C", "温柔", "流行");
        let chords = vec![chord(0.0, 0, vec![60, 64, 67])];
        let melody = vec![note(0.0, 79, "啦", "副歌")]; // G5
        let mut s = settings("third");
        s.voices = 2;
        let out = build(&melody, &chords, &[], &key, &s);
        assert_eq!(out.len(), 2);
        // 两个声部必须都比旋律低且互不相同。
        assert!(out.iter().all(|n| n.midi < 79));
        assert_ne!(out[0].midi, out[1].midi);
    }

    #[test]
    fn mode_off_returns_nothing() {
        let key = parse_key("C", "温柔", "流行");
        let chords = vec![chord(0.0, 0, vec![60, 64, 67])];
        let melody = vec![note(0.0, 72, "啦", "副歌")];
        assert!(build(&melody, &chords, &[], &key, &settings("off")).is_empty());
    }

    fn settings_full(mode: &str) -> HarmonySettings {
        HarmonySettings {
            mode: mode.to_string(),
            direction: "below".to_string(),
            chorus_only: false,
            gain: 0.55,
            engine: "voice".to_string(),
            voices: 4,
            passing: false,
            suspension: false,
            rhythm: "melody".to_string(),
        }
    }

    #[test]
    fn four_voices_stay_distinct_and_below() {
        let key = parse_key("C", "温柔", "流行");
        let chords = vec![chord(0.0, 0, vec![60, 64, 67])];
        let melody = vec![note(0.0, 81, "啦", "副歌")]; // A5
        let s = settings_full("third");
        let out = build(&melody, &chords, &[], &key, &s);
        assert_eq!(out.len(), 4, "四声部 = 三度/五度/八度/十度");
        let mut midis: Vec<i32> = out.iter().map(|n| n.midi).collect();
        midis.sort();
        midis.dedup();
        assert_eq!(midis.len(), 4, "四个声部音高互不相同：{:?}", midis);
        assert!(out.iter().all(|n| n.midi < 81));
        // 相邻声部之间至少隔一个全音，不许挤成一坨。
        for w in midis.windows(2) {
            assert!(w[1] - w[0] >= 2);
        }
    }

    /// 带自定义时值的长音（横跨多个和弦）。
    fn long_note(beat: f64, dur: f64, midi: i32, syl: &str, section: &str) -> PlanNote {
        PlanNote {
            start_beat: beat,
            dur_beats: dur,
            midi,
            velocity: 0.8,
            syllable: syl.to_string(),
            section_name: section.to_string(),
        }
    }

    #[test]
    fn chord_rhythm_splits_long_note_on_chord_change() {
        let key = parse_key("C", "温柔", "流行");
        let chords = vec![
            chord(0.0, 0, vec![60, 64, 67]), // C：0-2 拍
            PlanChord {
                start_beat: 2.0,
                dur_beats: 4.0,
                name: "G".to_string(),
                degree: "V".to_string(),
                root_pc: 7,
                voicing: vec![59, 62, 67],
                bass_midi: 43,
                section_name: "副歌".to_string(),
            },
        ];
        // 一个 4 拍长音横跨 C → G 两个和弦。
        let melody = vec![long_note(0.0, 4.0, 76, "啦", "副歌")];
        let mut s = settings_full("third");
        s.voices = 1;
        s.rhythm = "chord".to_string();
        let out = build(&melody, &chords, &[], &key, &s);
        assert_eq!(out.len(), 2, "跟随和弦节奏应切成两颗音：{:?}", out.iter().map(|n| (n.start_beat, n.midi)).collect::<Vec<_>>());
        assert!((out[0].start_beat - 0.0).abs() < 1e-6);
        assert!((out[1].start_beat - 2.0).abs() < 1e-6);
        assert_ne!(out[0].midi, out[1].midi, "两段应吸附到不同和弦音");
        // 跟旋律模式则保持一颗长音。
        s.rhythm = "melody".to_string();
        let out2 = build(&melody, &chords, &[], &key, &s);
        assert_eq!(out2.len(), 1);
    }

    #[test]
    fn suspension_holds_then_resolves() {
        let key = parse_key("C", "温柔", "流行");
        let chords = vec![
            chord(0.0, 0, vec![60, 64, 67]), // C
            PlanChord {
                start_beat: 4.0,
                dur_beats: 4.0,
                name: "F".to_string(),
                degree: "IV".to_string(),
                root_pc: 5,
                voicing: vec![53, 57, 60],
                bass_midi: 41,
                section_name: "副歌".to_string(),
            },
        ];
        // 旋律持续 A5：C 和弦下和声是 G5；换 F 和弦后 G 不再是和弦音，
        // 目标和声吸附到 F5（与 G5 相邻）→ 触发延留音（保持 + 解决）。
        let melody = vec![note(0.0, 81, "啦", "副歌"), note(4.0, 81, "啦", "副歌")];
        let mut s = settings_full("third");
        s.voices = 1;
        s.suspension = true;
        let out = build(&melody, &chords, &[], &key, &s);
        assert!(
            out.len() >= 2,
            "第二颗音应被切成延留音 + 解决：{:?}",
            out.iter().map(|n| (n.start_beat, n.midi)).collect::<Vec<_>>()
        );
        // 延留音先唱旧音再唱新音，且两颗音加起来覆盖整拍。
        let held = &out[out.len() - 2];
        let resolved = &out[out.len() - 1];
        assert!((held.start_beat - 4.0).abs() < 1e-6);
        // 两颗音覆盖该旋律音的有效时长（dur × 0.97）。
        assert!((resolved.start_beat + resolved.dur_beats - 4.97).abs() < 0.05);
        assert_ne!(held.midi, resolved.midi);
    }

    #[test]
    fn passing_tone_fills_third_between_contiguous_notes() {
        let key = parse_key("C", "温柔", "流行");
        let chords = vec![chord(0.0, 0, vec![60, 64, 67])];
        // 两颗连续旋律音 B5 → A5，和声吸附到 G5 → E5（相距三度）→ 中间插经过音。
        let melody = vec![note(0.0, 83, "啦", "副歌"), note(1.0, 81, "啦", "副歌")];
        let mut s = settings_full("third");
        s.voices = 1;
        s.passing = true;
        let out = build(&melody, &chords, &[], &key, &s);
        assert!(
            out.len() >= 3,
            "两颗和声之间应有经过音：{:?}",
            out.iter().map(|n| n.midi).collect::<Vec<_>>()
        );
        // 经过音夹在两颗和声之间，音高级进。
        let mid = &out[1];
        assert!(mid.start_beat > 0.0 && mid.start_beat < 1.0);
        let step1 = (mid.midi - out[0].midi).abs();
        let step2 = (out[2].midi - mid.midi).abs();
        assert!(step1 >= 1 && step2 >= 1 && step1 + step2 <= 5);
    }
}
