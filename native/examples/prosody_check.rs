//! 朗读韵律自检：分句是否合理、停顿是否真的出现在成品里。
//!
//! 跑：`cargo run --release --example prosody_check`
//!
//! 1. 用真实的歌词生成编曲计划，取出每一行的时间窗口与段落类型；
//! 2. 交给 `prosody::plan` 做分句与语速/音高规划，检查窗口不越界、停顿比例合理；
//! 3. 模拟「TTS 产出与短语同长的音频」，逐个短语写 WAV，
//!    再走真正的 `mix::mix_tts` 混进一条静音母带；
//! 4. 解码成品，统计电平低于阈值的静音段，确认停顿数量与计划一致 ——
//!    这一步证明停顿不是纸面参数，而是真的落在成品波形里。

use melody_native::model::{ComposeRequest, HarmonySettings};
use melody_native::prosody::{self, ProsodyLine, ProsodySettings};
use melody_native::{encode, mix, plan};

const SR: u32 = 44_100;

/// 立体声交织的正弦（`write_wav` 要的是交织缓冲，给单声道会被当成半长时间）。
fn sine(seconds: f64, freq: f64) -> Vec<f32> {
    let n = (seconds * SR as f64).round() as usize;
    let mut out = Vec::with_capacity(n * 2);
    for i in 0..n {
        let t = i as f64 / SR as f64;
        let v = (0.35 * (2.0 * std::f64::consts::PI * freq * t).sin()) as f32;
        out.push(v);
        out.push(v);
    }
    out
}

/// 统计低于阈值的静音段（长度 >= min_ms），返回每段的起点（秒）。
fn silent_runs(pcm: &[f32], min_ms: u32) -> Vec<(f64, f64)> {
    let frame = (SR / 100) as usize; // 10 ms
    let frames = pcm.len() / 2 / frame;
    let mut runs = Vec::new();
    let mut start: Option<usize> = None;
    for f in 0..frames {
        let mut energy = 0.0f32;
        for i in 0..frame {
            let s = pcm[(f * frame + i) * 2];
            energy += s * s;
        }
        let rms = (energy / frame as f32).sqrt();
        if rms < 0.01 {
            if start.is_none() {
                start = Some(f);
            }
        } else if let Some(s) = start.take() {
            let ms = (f - s) as u32 * 10;
            if ms >= min_ms {
                runs.push((s as f64 * 0.01, ms as f64 / 1000.0));
            }
        }
    }
    if let Some(s) = start {
        let ms = (frames - s) as u32 * 10;
        if ms >= min_ms {
            runs.push((s as f64 * 0.01, ms as f64 / 1000.0));
        }
    }
    runs
}

fn main() {
    let out = std::path::PathBuf::from("target/check/prosody");
    let _ = std::fs::remove_dir_all(&out);
    std::fs::create_dir_all(&out).unwrap();

    let req = ComposeRequest {
        title: "韵律自检".to_string(),
        lyrics: "[主歌]\n晚风吹过天台，星光落进口袋\n路灯把影子拉长，谁在楼下等待\n\
                 [副歌]\n把此刻唱给你听，让它停在心上\n月光落在肩膀，我们慢慢回家\n\
                 [副歌]\n如果时间会停在，这一秒的温柔\n那就别说话，听风穿过楼顶"
            .to_string(),
        style: "流行".to_string(),
        mood: "温柔".to_string(),
        key: "C".to_string(),
        bpm: 92,
        seed: 20261202,
        output_dir: out.to_string_lossy().to_string(),
        vocal: true,
        vocal_engine: "synth".to_string(),
        harmony: HarmonySettings::default(),
        ..Default::default()
    };
    let built = plan::build(&req).unwrap();

    // 1) 把 LineTiming 转成韵律输入，段落种类按名字查。
    let kind_of = |name: &str| -> String {
        built
            .sections
            .iter()
            .find(|s| s.name == name)
            .map(|s| s.kind.key().to_string())
            .unwrap_or_default()
    };
    let lines = built
        .line_timings()
        .into_iter()
        .filter(|l| !l.text.trim().is_empty() && l.end > l.start + 0.2)
        .map(|l| ProsodyLine {
            text: l.text.clone(),
            start: l.start,
            end: l.end,
            section: l.section.clone(),
            kind: kind_of(&l.section),
        })
        .collect::<Vec<_>>();
    println!("歌词行数 = {}", lines.len());
    assert!(!lines.is_empty());

    let settings = ProsodySettings::default();
    let p = prosody::plan(&lines, &settings);
    println!(
        "短语 {} 个 · 停顿 {} 处 · 总停顿 {:.2}s",
        p.segments.len(),
        p.pauses,
        p.total_pause_ms as f64 / 1000.0
    );
    assert!(p.segments.len() > lines.len(), "分句后短语数应多于行数");
    assert!(p.pauses >= p.segments.len() - lines.len());

    // 2) 不许越界、不许倒序、停顿长度符合设置。
    for (i, seg) in p.segments.iter().enumerate() {
        let line = &lines[seg.line];
        assert!(
            seg.start >= line.start - 0.02 && seg.end <= line.end + 0.02,
            "短语 {i} [{:.2},{:.2}] 越出第 {} 行 [{:.2},{:.2}]",
            seg.start,
            seg.end,
            seg.line,
            line.start,
            line.end
        );
        assert!(seg.end > seg.start, "短语 {i} 时长为零");
        assert!(seg.pause_after_ms <= settings.max_pause_ms);
        assert!(
            (0.8..=1.25).contains(&seg.speed),
            "语速 {:.2} 超出可懂度范围",
            seg.speed
        );
        if i > 0 {
            let prev = &p.segments[i - 1];
            if prev.line == seg.line {
                assert!(
                    seg.start >= prev.end - 0.001,
                    "同一行内短语重叠：{:.3} < {:.3}",
                    seg.start,
                    prev.end
                );
            }
        }
    }

    // 副歌语速应快于主歌。
    let avg = |kind: &str| -> f64 {
        let mut sum = 0.0;
        let mut n = 0;
        for seg in &p.segments {
            if lines[seg.line].kind == kind {
                sum += seg.speed as f64;
                n += 1;
            }
        }
        if n == 0 {
            0.0
        } else {
            sum / n as f64
        }
    };
    let (chorus, verse) = (avg("chorus"), avg("verse"));
    println!("平均语速：副歌 {chorus:.3} / 主歌 {verse:.3}");
    assert!(chorus > verse, "副歌应比主歌快");

    // 3) 逐短语写「TTS 音频」，再走真正的混音。
    let total = built.total_seconds() + 1.6;
    let master_path = out.join("guide.wav");
    encode::write_wav(
        &master_path.to_string_lossy(),
        &vec![0.0f32; (total * SR as f64) as usize * 2],
        SR,
    )
    .unwrap();

    let mut mix_lines = Vec::new();
    for (i, seg) in p.segments.iter().enumerate() {
        let dur = (seg.end - seg.start).max(0.12);
        let pcm = sine(dur, 220.0 + (seg.line % 5) as f64 * 40.0);
        let path = out.join(format!("phr_{i:03}.wav"));
        encode::write_wav(&path.to_string_lossy(), &pcm, SR).unwrap();
        mix_lines.push(mix::TtsLine {
            path: path.to_string_lossy().to_string(),
            start: seg.start,
            end: seg.end,
        });
    }
    let mixed = mix::mix_tts(
        &master_path.to_string_lossy(),
        &out.to_string_lossy(),
        "韵律自检",
        &mix_lines,
        1.0,
        7,
    )
    .unwrap();
    println!(
        "混音成品 {:.2}s · {} bytes · {}",
        mixed.duration_secs, mixed.size_bytes, mixed.path
    );

    // 4) 解码成品，数静音段。
    let decoded = encode::decode_audio(&mixed.path).unwrap();
    let runs = silent_runs(&decoded.samples, 90);
    // 成品首尾的静音不算（母带本身预留了淡入淡出）。
    let inner: Vec<(f64, f64)> = runs
        .into_iter()
        .filter(|(start, _)| *start > 1.0 && *start < mixed.duration_secs - 1.5)
        .collect();
    println!("检出内部停顿 {} 处（计划 {} 处）", inner.len(), p.pauses);
    for (start, dur) in inner.iter().take(8) {
        println!("  · {start:.2}s 静音 {dur:.2}s");
    }
    // 逐个核对：每个带停顿的短语，其结束点之后应该紧跟着一段静音。
    let mut matched = 0usize;
    let mut checked = 0usize;
    for seg in &p.segments {
        if seg.pause_after_ms < 40 {
            continue;
        }
        checked += 1;
        let hit = inner
            .iter()
            .any(|(start, _)| (*start - seg.end).abs() < 0.25);
        if hit {
            matched += 1;
        } else {
            println!(
                "  ! 短语「{}」结束于 {:.2}s，其后没有找到静音",
                seg.text, seg.end
            );
        }
    }
    println!("带停顿的短语 {checked} 个，成品里对上了 {matched} 个");
    assert_eq!(checked, p.pauses, "计划的停顿数与带停顿短语数应一致");
    assert!(
        matched as f64 >= checked as f64 * 0.9,
        "绝大多数停顿必须真的落在成品里（{matched}/{checked}）"
    );

    // 关闭分句（整行一段）时停顿应该明显减少。
    let one_shot = p
        .segments
        .iter()
        .filter(|s| s.index == 0)
        .count();
    println!(
        "对照：整行合成时最多 {} 处停顿（计划 {} 处）",
        one_shot.saturating_sub(1),
        p.pauses
    );
    assert!(p.pauses > one_shot.saturating_sub(1));
    println!("OK");
}
