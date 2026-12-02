use rusty_mp3::{Error, Mp3Decoder};

fn main() {
    let path = std::env::args().nth(1).expect("usage: inspect <file.mp3>");
    let mut bytes = std::fs::read(&path).expect("read mp3");
    if bytes.starts_with(b"ID3") {
        let size = ((bytes[6] as usize) << 21)
            | ((bytes[7] as usize) << 14)
            | ((bytes[8] as usize) << 7)
            | (bytes[9] as usize);
        let total = 10 + size;
        if total <= bytes.len() {
            bytes.drain(..total);
        }
    }
    let mut dec = Mp3Decoder::new();
    dec.push(&bytes);
    dec.flush();
    let mut frames = 0usize;
    let mut samples = 0usize;
    let mut peak = 0.0f32;
    let mut sum_sq = 0.0f64;
    let mut sr = 0u32;
    let mut ch = 0u16;
    loop {
        match dec.next_frame() {
            Ok(frame) => {
                frames += 1;
                sr = frame.sample_rate;
                ch = frame.channels;
                samples += frame.samples.len();
                for s in &frame.samples {
                    peak = peak.max(s.abs());
                    sum_sq += (*s as f64) * (*s as f64);
                }
            }
            Err(Error::Again) | Err(Error::Eof) => break,
            Err(e) => {
                eprintln!("decode error: {e}");
                break;
            }
        }
    }
    let per_ch = samples / ch.max(1) as usize;
    let rms = if samples > 0 {
        (sum_sq / samples as f64).sqrt()
    } else {
        0.0
    };
    println!("file={path}");
    println!("frames={frames} sample_rate={sr} channels={ch}");
    println!("samples_per_channel={per_ch} duration={:.2}s", per_ch as f64 / sr.max(1) as f64);
    println!("peak={peak:.4} rms={rms:.4}");
    if frames == 0 || per_ch == 0 {
        std::process::exit(2);
    }
    if peak < 0.05 {
        eprintln!("warning: audio is (nearly) silent");
        std::process::exit(3);
    }
}
