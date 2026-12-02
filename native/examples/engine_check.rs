use melody_native::model::{ChordEdit, ComposeRequest, MixSettings};
use melody_native::{encode, midi, mix, plan, synth};

fn main() {
    let out = std::path::PathBuf::from("target/check");
    std::fs::create_dir_all(&out).unwrap();

    let req = ComposeRequest {
        title: "引擎自检".to_string(),
        lyrics: "[主歌]\n晚风吹过天台\n星光落进口袋\n[副歌]\n把此刻唱给你听\n让它停在心上"
            .to_string(),
        style: "流行".to_string(),
        secondary_style: "电子".to_string(),
        style_mix: 0.35,
        mood: "温柔".to_string(),
        key: "C".to_string(),
        bpm: 96,
        seed: 42,
        output_dir: out.to_string_lossy().to_string(),
        vocal: true,
        vocal_engine: "hifi".to_string(),
        mix: MixSettings {
            drums: 0.92,
            bass: 1.0,
            chords: 1.08,
            lead: 0.95,
            vocal: 1.15,
            reverb_send: 1.2,
            delay_send: 0.9,
            master_gain: 0.98,
            width: 1.15,
        },
        chord_edits: vec![ChordEdit {
            bar: 4,
            beat: 0.0,
            name: "Am7".to_string(),
        }],
        ..Default::default()
    };
    let built = plan::build(&req).unwrap();
    println!(
        "style={} bpm={} beats={} notes={} chords={}",
        built.style.name,
        built.bpm,
        built.total_beats,
        built.notes.len(),
        built.chords.len()
    );

    let rendered = synth::render(&built, 44100).unwrap();
    println!(
        "render: {:.2}s peak_norm={:.3} samples={}",
        rendered.duration_secs, rendered.peak, rendered.pcm.len()
    );
    let bar4 = built
        .chords
        .iter()
        .find(|c| (c.start_beat / 4.0) as u32 == 4)
        .map(|c| c.name.clone())
        .unwrap_or_default();
    println!(
        "voice={} model={:?} mix_drums={:.2} bar4={}",
        built.vocal_engine, built.voice_model, built.mix.drums, bar4
    );

    let mid = midi::build_midi(&built);
    let mid_path = out.join("check.mid");
    std::fs::write(&mid_path, &mid).unwrap();
    println!("midi: {} bytes -> {:?}", mid.len(), mid_path);

    for group in ["drums", "bass", "chords", "lead", "vocal"] {
        let mask = synth::RenderMask::only(group).unwrap();
        let stem = synth::render_stem(&built, 44100, mask).unwrap();
        let path = out.join(format!("stem_{group}.wav"));
        encode::write_wav(&path.to_string_lossy(), &stem.pcm, 44100).unwrap();
        let peak = stem.pcm.iter().fold(0.0f32, |a, b| a.max(b.abs()));
        println!("stem {group}: peak={peak:.3} -> {:?}", path);
    }

    let mp3 = encode::encode_mp3(&rendered.pcm, 44100, 192).unwrap();
    let master = out.join("master.mp3");
    std::fs::write(&master, &mp3).unwrap();

    let lines = vec![
        mix::TtsLine {
            path: master.to_string_lossy().to_string(),
            start: 2.0,
            end: 5.0,
        },
        mix::TtsLine {
            path: master.to_string_lossy().to_string(),
            start: 20.0,
            end: 23.0,
        },
    ];
    let mixed = mix::mix_tts(
        &master.to_string_lossy(),
        &out.to_string_lossy(),
        "混音自检",
        &lines,
        1.0,
        7,
    )
    .unwrap();
    println!(
        "tts mix: {:.2}s {} bytes -> {}",
        mixed.duration_secs, mixed.size_bytes, mixed.path
    );
    let decoded = encode::decode_mp3(&mixed.path).unwrap();
    let frames = decoded.samples.len() / 2;
    let peak = decoded.samples.iter().fold(0.0f32, |a, b| a.max(b.abs()));
    println!(
        "mix decode: frames={frames} sr={} peak={peak:.3}",
        decoded.sample_rate
    );

    let stem = mix::assemble_tts_stem(
        &lines,
        &out.to_string_lossy(),
        "分轨自检",
        rendered.duration_secs,
        1.0,
        9,
    )
    .unwrap();
    println!(
        "tts stem: {:.2}s lines={} {} bytes -> {}",
        stem.duration_secs, stem.lines, stem.size_bytes, stem.path
    );
}
