//! 两段式（文本→mel→波形）与长句分块的自检。
//!
//! ```bash
//! cargo run --release --example chain_check -- "native/testdata/chain"
//! ```
//! 目录里的模型是脚本生成的玩具模型：A 把音素 id 变成 4 通道 mel，B 把 mel 铺成波形。
//! 用途是验证「主模型 → 声码器」的会话串联、mel 布局转换与分块拼接的代码路径，
//! 不代表音质。

use melody_native::voice;

fn main() {
    let dir = std::env::args()
        .nth(1)
        .unwrap_or_else(|| "testdata/chain".to_string());
    let (timbre, name) = voice::resolve_timbre(&dir, "");
    println!("pack = {name} | n_mels = {}", timbre.onnx.n_mels);
    println!("vocoder = {:?}", timbre.onnx.vocoder_file);
    let ready = voice::check_model(&timbre);
    println!("ready = {} | {}", ready.ready, ready.reason);
    if !ready.ready {
        std::process::exit(1);
    }

    let segs: Vec<(i32, String)> = (0..24).map(|i| (60 + (i % 7), "啊".to_string())).collect();
    let sr = 8_000u32;
    let target = sr as usize;
    match voice::render_onnx_phrase(&timbre, &segs, target, sr) {
        Ok(samples) => {
            let peak = samples.iter().fold(0.0f32, |a, b| a.max(b.abs()));
            let nonzero = samples.iter().filter(|s| s.abs() > 1e-4).count();
            println!(
                "chain ok: {} samples, peak={peak:.3}, 有效样本 {nonzero}/{} ",
                samples.len(),
                samples.len()
            );
            if samples.len() != target || nonzero == 0 {
                println!("FAILED: 长度或内容异常");
                std::process::exit(2);
            }
        }
        Err(e) => {
            println!("chain failed: {e}");
            std::process::exit(3);
        }
    }
}
