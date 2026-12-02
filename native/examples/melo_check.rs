//! MeloTTS / VITS 歌声模型自检。
//!
//! 用法：
//! ```bash
//! cargo run --release --example melo_check -- "D:/path/to/tts_model"
//! ```
//! 目录里需要有 `model.onnx` + `tokens.txt`（MeloTTS 导出的标准结构），
//! 或者一个写了 `model.json` 的音色包。程序会打印就绪状态、跑一段真实推理，
//! 并把波形写到 `target/melo_out.wav`。

use melody_native::voice;

fn main() {
    let dir = std::env::args()
        .nth(1)
        .or_else(|| std::env::var("MELO_DIR").ok())
        .unwrap_or_else(|| "testdata/melo".to_string());

    println!("dir = {dir}");
    let (timbre, name) = voice::resolve_timbre(&dir, "");
    println!("name = {name} | frontend = {}", timbre.onnx.frontend);
    println!("model = {:?}", timbre.onnx.model_file);
    println!("sample_rate = {} | add_blank = {}", timbre.onnx.sample_rate, timbre.onnx.add_blank);
    println!("license = {} | attribution = {}", timbre.onnx.license, timbre.onnx.attribution);
    let symbols = timbre.onnx.symbols_or_default(&timbre.dir);
    println!("symbols = {}", symbols.len());

    let ready = voice::check_model(&timbre);
    println!("ready = {} | {}", ready.ready, ready.reason);
    if !ready.ready {
        std::process::exit(1);
    }

    let segs: Vec<(i32, String)> = vec![
        (60, "你好".to_string()),
        (62, "世界".to_string()),
        (64, "歌声".to_string()),
    ];
    let sr = 44_100u32;
    let target = (2.4 * sr as f64) as usize;
    // 第一次包含建会话（约 1–3 秒），第二次才是稳态速度。
    for round in 1..=2 {
        let started = std::time::Instant::now();
        match voice::render_onnx_phrase(&timbre, &segs, target, sr) {
            Ok(samples) => {
                let elapsed = started.elapsed().as_secs_f64();
                let peak = samples.iter().fold(0.0f32, |a, b| a.max(b.abs()));
                let rms = (samples.iter().map(|s| (*s as f64).powi(2)).sum::<f64>()
                    / samples.len().max(1) as f64)
                    .sqrt();
                println!(
                    "round {round}: {} samples ({:.2}s) in {:.2}s ({:.1}x) | peak={peak:.3} rms={rms:.4}",
                    samples.len(),
                    samples.len() as f64 / sr as f64,
                    elapsed,
                    (samples.len() as f64 / sr as f64) / elapsed.max(0.001)
                );
                if round == 2 {
                    write_wav("target/melo_out.wav", &samples, sr);
                }
            }
            Err(e) => {
                println!("render failed: {e}");
                std::process::exit(2);
            }
        }
    }
}

fn write_wav(path: &str, samples: &[f32], sr: u32) {
    if let Some(parent) = std::path::Path::new(path).parent() {
        let _ = std::fs::create_dir_all(parent);
    }
    let data: Vec<i16> = samples
        .iter()
        .map(|s| (s.clamp(-1.0, 1.0) * 32767.0) as i16)
        .collect();
    let bytes: Vec<u8> = data.iter().flat_map(|s| s.to_le_bytes()).collect();
    let mut out = Vec::with_capacity(44 + bytes.len());
    out.extend_from_slice(b"RIFF");
    out.extend_from_slice(&((36 + bytes.len()) as u32).to_le_bytes());
    out.extend_from_slice(b"WAVEfmt ");
    out.extend_from_slice(&16u32.to_le_bytes());
    out.extend_from_slice(&1u16.to_le_bytes());
    out.extend_from_slice(&1u16.to_le_bytes());
    out.extend_from_slice(&sr.to_le_bytes());
    out.extend_from_slice(&(sr * 2).to_le_bytes());
    out.extend_from_slice(&2u16.to_le_bytes());
    out.extend_from_slice(&16u16.to_le_bytes());
    out.extend_from_slice(b"data");
    out.extend_from_slice(&(bytes.len() as u32).to_le_bytes());
    out.extend_from_slice(&bytes);
    match std::fs::write(path, &out) {
        Ok(_) => println!("wrote {path} ({} bytes)", out.len()),
        Err(e) => println!("write failed: {e}"),
    }
}
