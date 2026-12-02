//! 多声部自检：验证「主旋律 + 三度和声」的自动分配是否真的跟着和弦走。
//!
//! 跑：`cargo run --release --example harmony_check`
//!
//! 检查项：
//! 1. 和声音必须落在当前和弦的音上（不协和音视为失败）；
//! 2. 与旋律音的间隔在 2..=14 个半音之间（不许撞同度，也不许超出可唱跨度）；
//! 3. 只在副歌出现（chorus_only=true）；
//! 4. 打开和声后成品的能量确实变了（说明真的混进去了），
//!    且两个声部在 vocal 分轨里可以单独听出来。
//!
//! 生成的 WAV 落在 `target/check/`，可直接试听对比。

use melody_native::model::{ComposeRequest, HarmonySettings};
use melody_native::{encode, plan, synth};

fn request(harmony: HarmonySettings) -> ComposeRequest {
    ComposeRequest {
        title: "和声自检".to_string(),
        lyrics: "[主歌]\n晚风吹过天台\n星光落进口袋\n[副歌]\n把此刻唱给你听\n让它停在心上\n[副歌]\n月光落在肩膀\n我们慢慢回家"
            .to_string(),
        style: "流行".to_string(),
        secondary_style: String::new(),
        style_mix: 0.0,
        mood: "温柔".to_string(),
        key: "C".to_string(),
        bpm: 92,
        seed: 20261201,
        output_dir: "target/check".to_string(),
        vocal: true,
        vocal_engine: "hifi".to_string(),
        harmony,
        ..Default::default()
    }
}

fn main() {
    let out = std::path::PathBuf::from("target/check");
    std::fs::create_dir_all(&out).unwrap();

    let settings = HarmonySettings {
        mode: "third".to_string(),
        direction: "below".to_string(),
        chorus_only: true,
        gain: 0.55,
        engine: "voice".to_string(),
        voices: 1,
        ..Default::default()
    };
    let with = plan::build(&request(settings.clone())).unwrap();
    let without = plan::build(&request(HarmonySettings {
        mode: "off".to_string(),
        ..settings.clone()
    }))
    .unwrap();

    println!(
        "melody={} harmony={} chords={}（关闭和声时 harmony={}）",
        with.notes.len(),
        with.harmony.len(),
        with.chords.len(),
        without.harmony.len()
    );
    assert!(without.harmony.is_empty(), "mode=off 必须没有和声音");
    assert!(!with.harmony.is_empty(), "副歌里应该分配到和声");

    // 和弦音一致性、音程、声部归属。
    let mut bad_tone = 0usize;
    let mut bad_span = 0usize;
    let mut outside_chorus = 0usize;
    for h in &with.harmony {
        let chord = with
            .chord_at(h.start_beat)
            .expect("和声音必须有对应和弦");
        let pcs: Vec<i32> = chord
            .voicing
            .iter()
            .map(|n| n.rem_euclid(12))
            .collect();
        if !pcs.contains(&h.midi.rem_euclid(12)) {
            bad_tone += 1;
            println!(
                "  不协和：{} @{} 不在 {} 里（{:?}）",
                melody_native::theory::midi_name(h.midi),
                h.start_beat,
                chord.name,
                chord.voicing
            );
        }
        let melody = with
            .notes
            .iter()
            .find(|n| (n.start_beat - h.start_beat).abs() < 1e-9 && !n.syllable.is_empty());
        if let Some(m) = melody {
            let span = (m.midi - h.midi).abs();
            if !(2..=14).contains(&span) {
                bad_span += 1;
                println!(
                    "  跨度异常：{} vs {} = {span} 半音",
                    melody_native::theory::midi_name(m.midi),
                    melody_native::theory::midi_name(h.midi)
                );
            }
        }
        let section = with
            .sections
            .iter()
            .find(|s| s.name == h.section_name)
            .expect("section");
        if section.kind != melody_native::text::SectionKind::Chorus {
            outside_chorus += 1;
        }
    }
    println!("和弦音不符={bad_tone} 跨度异常={bad_span} 副歌外={outside_chorus}");
    assert_eq!(bad_tone, 0, "和声音必须是和弦音");
    assert_eq!(bad_span, 0, "和声音与旋律的跨度必须可唱");
    assert_eq!(outside_chorus, 0, "chorus_only 之外不该有和声");

    // 抽样打印前 8 颗，肉眼确认「跟着和弦变」。
    for h in with.harmony.iter().take(8) {
        let chord = with.chord_at(h.start_beat).map(|c| c.name.clone());
        let melody = with
            .notes
            .iter()
            .find(|n| (n.start_beat - h.start_beat).abs() < 1e-9 && !n.syllable.is_empty());
        println!(
            "  {} @{:.1}拍  旋律 {} → 和声 {}  [和弦 {}]",
            h.syllable,
            h.start_beat,
            melody
                .map(|m| melody_native::theory::midi_name(m.midi))
                .unwrap_or_else(|| "-".to_string()),
            melody_native::theory::midi_name(h.midi),
            chord.unwrap_or_else(|| "-".to_string())
        );
    }

    // 听感侧：两条 renders 都写盘，并用「差值信号」测出和声真的进了人声分轨。
    let mask = synth::RenderMask::only("vocal").unwrap();
    let on = synth::render_stem(&with, 44100, mask).unwrap();
    let off = synth::render_stem(&without, 44100, mask).unwrap();
    assert_eq!(
        on.pcm.len(),
        off.pcm.len(),
        "两次渲染长度应一致才能做差值对比"
    );
    let rms = |s: &[f32]| (s.iter().map(|x| x * x).sum::<f32>() / s.len() as f32).sqrt();
    let diff: Vec<f32> = on
        .pcm
        .iter()
        .zip(off.pcm.iter())
        .map(|(a, b)| a - b)
        .collect();
    let rms_on = rms(&on.pcm);
    let rms_off = rms(&off.pcm);
    let rms_diff = rms(&diff);
    println!(
        "vocal rms: 开={rms_on:.4} 关={rms_off:.4} 差值={rms_diff:.4}（占比 {:.1}%）",
        rms_diff / rms_off.max(1e-6) * 100.0
    );
    assert!(
        rms_diff > 0.01,
        "和声必须真的混进人声分轨（差值 RMS 太小：{rms_diff:.4}）"
    );
    assert!(
        rms_on > rms_off,
        "打开和声后人声分轨能量应上升"
    );

    for (label, p) in [("on", &with), ("off", &without)] {
        let stem = synth::render_stem(p, 44100, mask).unwrap();
        let path = out.join(format!("harmony_{label}_vocal.wav"));
        encode::write_wav(&path.to_string_lossy(), &stem.pcm, 44100).unwrap();
        let master = synth::render(p, 44100).unwrap();
        let mpath = out.join(format!("harmony_{label}_master.wav"));
        encode::write_wav(&mpath.to_string_lossy(), &master.pcm, 44100).unwrap();
        println!(
            "vocal[{label}]: peak={:.3} -> {}",
            master.peak,
            mpath.display()
        );
    }

    // 单声部 vs 双声部的和声音数。
    let two = plan::build(&request(HarmonySettings {
        voices: 2,
        ..settings.clone()
    }))
    .unwrap();
    println!(
        "voices=1 → {} 音；voices=2 → {} 音",
        with.harmony.len(),
        two.harmony.len()
    );
    assert_eq!(two.harmony.len(), with.harmony.len() * 2);

    // 上方和声。
    let above = plan::build(&request(HarmonySettings {
        direction: "above".to_string(),
        ..settings.clone()
    }))
    .unwrap();
    let all_above = above
        .harmony
        .iter()
        .all(|h| with.notes.iter().any(|n| (n.start_beat - h.start_beat).abs() < 1e-9 && n.midi < h.midi));
    println!("direction=above 全部高于旋律：{all_above}");
    assert!(all_above, "上方和声必须高于旋律");
    println!("OK");
}
