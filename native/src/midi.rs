//! 标准 MIDI 文件（SMF Type 1）导出：主旋律（带歌词元事件）、和声、贝斯、鼓组。

use crate::plan::SongPlan;
use crate::text::SectionKind;

const PPQ: u32 = 480;

fn vlq(mut value: u32) -> Vec<u8> {
    let mut buffer = vec![(value & 0x7f) as u8];
    value >>= 7;
    while value > 0 {
        buffer.push(((value & 0x7f) as u8) | 0x80);
        value >>= 7;
    }
    buffer.reverse();
    buffer
}

struct Track {
    events: Vec<(u32, Vec<u8>)>,
}

impl Track {
    fn new() -> Self {
        Self { events: Vec::new() }
    }

    fn push(&mut self, tick: u32, bytes: Vec<u8>) {
        self.events.push((tick, bytes));
    }

    fn text(&mut self, tick: u32, kind: u8, text: &str) {
        let mut bytes = vec![0xff, kind];
        bytes.extend(vlq(text.len() as u32));
        bytes.extend_from_slice(text.as_bytes());
        self.push(tick, bytes);
    }

    fn render(mut self) -> Vec<u8> {
        // 稳定排序：同一 tick 内保持插入顺序。
        self.events.sort_by_key(|(tick, _)| *tick);
        let mut data = Vec::new();
        let mut last = 0u32;
        for (tick, bytes) in self.events {
            data.extend(vlq(tick.saturating_sub(last)));
            data.extend(bytes);
            last = tick;
        }
        // End of track.
        data.extend(vlq(0));
        data.extend_from_slice(&[0xff, 0x2f, 0x00]);
        let mut out = Vec::with_capacity(data.len() + 8);
        out.extend_from_slice(b"MTrk");
        out.extend_from_slice(&(data.len() as u32).to_be_bytes());
        out.extend_from_slice(&data);
        out
    }
}

fn note_on(channel: u8, midi: u8, velocity: u8) -> Vec<u8> {
    vec![0x90 | (channel & 0x0f), midi & 0x7f, velocity.clamp(1, 127)]
}

fn note_off(channel: u8, midi: u8) -> Vec<u8> {
    vec![0x80 | (channel & 0x0f), midi & 0x7f, 0x40]
}

fn program(channel: u8, program: u8) -> Vec<u8> {
    vec![0xc0 | (channel & 0x0f), program & 0x7f]
}

fn ticks(beat: f64) -> u32 {
    (beat.max(0.0) * PPQ as f64).round() as u32
}

fn key_signature(root_pc: i32, minor: bool) -> (i8, bool) {
    let major_pc = if minor { (root_pc + 3).rem_euclid(12) } else { root_pc.rem_euclid(12) };
    let sf = match major_pc {
        0 => 0,
        7 => 1,
        2 => 2,
        9 => 3,
        4 => 4,
        11 => 5,
        6 => 6,
        1 => -5,
        8 => -4,
        3 => -3,
        10 => -2,
        _ => -1,
    };
    (sf, minor)
}

/// 生成 MIDI 字节流。
pub fn build_midi(plan: &SongPlan) -> Vec<u8> {
    let mut conductor = Track::new();
    conductor.text(0, 0x03, &plan.title);
    conductor.text(0, 0x01, "声澜音乐 · Shenglan Music");
    // Tempo.
    let us_per_quarter = (60_000_000.0 / plan.bpm).round() as u32;
    conductor.push(
        0,
        vec![
            0xff,
            0x51,
            0x03,
            ((us_per_quarter >> 16) & 0xff) as u8,
            ((us_per_quarter >> 8) & 0xff) as u8,
            (us_per_quarter & 0xff) as u8,
        ],
    );
    // 4/4.
    conductor.push(0, vec![0xff, 0x58, 0x04, 4, 2, 24, 8]);
    let (sf, minor) = key_signature(plan.key.root_pc, plan.key.minor);
    conductor.push(0, vec![0xff, 0x59, 0x02, sf as u8, minor as u8]);
    for section in &plan.sections {
        conductor.text(ticks(section.start_beat), 0x06, &section.name);
    }

    // Melody / vocal.
    let mut melody = Track::new();
    melody.text(0, 0x03, "主旋律 / 人声");
    melody.push(0, program(0, 73));
    for note in &plan.notes {
        if note.syllable.is_empty() {
            continue;
        }
        let start = ticks(note.start_beat);
        let end = ticks(note.start_beat + note.dur_beats.max(0.05));
        melody.text(start, 0x05, &note.syllable);
        let velocity = (note.velocity * 118.0).clamp(30.0, 127.0) as u8;
        melody.push(start, note_on(0, note.midi.clamp(0, 127) as u8, velocity));
        melody.push(end, note_off(0, note.midi.clamp(0, 127) as u8));
    }

    // Harmony voice (a second vocal line assigned from the chords).
    let mut harmony: Option<Track> = None;
    if !plan.harmony.is_empty() {
        let mut track = Track::new();
        track.text(0, 0x03, "和声 / Harmony");
        // GM 54 = Synth Voice，贴近人声，方便在 DAW 里替换成合唱音色。
        track.push(0, program(3, 54));
        for note in &plan.harmony {
            let start = ticks(note.start_beat);
            let end = ticks(note.start_beat + note.dur_beats.max(0.05));
            track.text(start, 0x05, &note.syllable);
            let velocity = (note.velocity * 104.0).clamp(20.0, 127.0) as u8;
            track.push(start, note_on(3, note.midi.clamp(0, 127) as u8, velocity));
            track.push(end, note_off(3, note.midi.clamp(0, 127) as u8));
        }
        harmony = Some(track);
    }

    // Chords.
    let mut chords = Track::new();
    chords.text(0, 0x03, "和声");
    chords.push(0, program(1, 4));
    for chord in &plan.chords {
        let start = ticks(chord.start_beat);
        let end = ticks(chord.start_beat + chord.dur_beats);
        for midi in &chord.voicing {
            let m = (*midi).clamp(0, 127) as u8;
            chords.push(start, note_on(1, m, 74));
            chords.push(end, note_off(1, m));
        }
    }

    // Bass.
    let mut bass = Track::new();
    bass.text(0, 0x03, "贝斯");
    bass.push(0, program(2, 33));
    for chord in &plan.chords {
        let mut offs: Vec<(f64, f64)> = vec![(0.0, 1.9)];
        if plan.style.four_on_floor {
            offs = vec![(0.0, 0.9), (1.0, 0.9), (2.0, 0.9), (3.0, 0.9)];
        } else if plan.style.drum_density > 0.8 {
            offs = vec![(0.0, 1.4), (2.0, 0.9), (3.0, 0.9)];
        }
        for (off, len) in offs {
            if off >= chord.dur_beats {
                continue;
            }
            let start = ticks(chord.start_beat + off);
            let end = ticks(chord.start_beat + off + len.min(chord.dur_beats - off));
            let m = chord.bass_midi.clamp(0, 127) as u8;
            bass.push(start, note_on(2, m, 92));
            bass.push(end, note_off(2, m));
        }
    }

    // Drums (GM channel 10).
    let mut drums = Track::new();
    drums.text(0, 0x03, "鼓组");
    let bars = (plan.total_beats / 4.0).ceil() as usize;
    for bar in 0..bars {
        let base = bar as f64 * 4.0;
        let section = plan.section_at(base + 0.01);
        let kind = section.map(|s| s.kind).unwrap_or(SectionKind::Verse);
        let energy = section.map(|s| s.energy).unwrap_or(0.6);
        if kind == SectionKind::Intro && bar < 2 {
            continue;
        }
        let kick_offsets: &[f64] = if plan.style.four_on_floor {
            &[0.0, 1.0, 2.0, 3.0]
        } else if kind == SectionKind::Chorus {
            &[0.0, 2.0, 2.75]
        } else {
            &[0.0, 2.0]
        };
        for off in kick_offsets {
            let t = ticks(base + off);
            drums.push(t, note_on(9, 36, (100.0 * energy) as u8));
            drums.push(t + 24, note_off(9, 36));
        }
        for off in [1.0, 3.0] {
            let t = ticks(base + off);
            drums.push(t, note_on(9, 38, (86.0 * energy) as u8));
            drums.push(t + 24, note_off(9, 38));
        }
        let hat_step = if plan.style.four_on_floor { 0.5 } else { 1.0 };
        let mut h = 0.0;
        while h < 4.0 {
            let t = ticks(base + h);
            drums.push(t, note_on(9, 42, (52.0 + energy * 30.0) as u8));
            drums.push(t + 12, note_off(9, 42));
            h += hat_step;
        }
        if kind == SectionKind::Chorus && bar % 4 == 0 {
            let t = ticks(base);
            drums.push(t, note_on(9, 49, 70));
            drums.push(t + 48, note_off(9, 49));
        }
    }

    let mut tracks = vec![conductor, melody];
    if let Some(harmony) = harmony {
        tracks.push(harmony);
    }
    tracks.push(chords);
    tracks.push(bass);
    tracks.push(drums);
    let mut out = Vec::new();
    out.extend_from_slice(b"MThd");
    out.extend_from_slice(&6u32.to_be_bytes());
    out.extend_from_slice(&1u16.to_be_bytes());
    out.extend_from_slice(&(tracks.len() as u16).to_be_bytes());
    out.extend_from_slice(&PPQ.to_be_bytes());
    for track in tracks {
        out.extend(track.render());
    }
    out
}
