//! ONNX 歌声链路的端到端自检（宿主运行，不依赖 Android）。
//!
//! 覆盖：
//! 1. 拼音 → 音素 id（`我们`/`世界` 之类）；
//! 2. 权重 SHA256 校验与授权白名单；
//! 3. ORT 动态加载 + 会话创建 + 张量推理；
//! 4. 波形重采样、OLA 对齐到目标时长、电平归一；
//! 5. 篡改权重 / 未知授权时必须被拒绝。
//!
//! 运行：`cargo run --release --example onnx_check`
//! 需要 ORT 动态库，默认用 pip 版 onnxruntime.dll，可用 `SHENGLAN_ORT_PATH` 覆盖。

use std::path::PathBuf;

use melody_native::voice;

fn default_ort() -> String {
    let home = std::env::var("USERPROFILE").unwrap_or_default();
    format!(
        "{home}\\.workbuddy\\binaries\\python\\versions\\3.13.12\\Lib\\site-packages\\onnxruntime\\capi\\onnxruntime.dll"
    )
}

fn main() -> Result<(), String> {
    // 必须在任何 ORT 调用之前设置，`api()` 会缓存结果。
    if std::env::var("SHENGLAN_ORT_PATH").is_err() {
        std::env::set_var("SHENGLAN_ORT_PATH", default_ort());
    }
    let pack = std::env::args()
        .nth(1)
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("testdata/pack"));
    if !pack.is_dir() {
        return Err(format!("找不到测试音色包 {}", pack.display()));
    }

    println!("== ORT 运行时 ==");
    let runtime = voice::runtime_info();
    println!("{}", serde_json::to_string(&runtime).unwrap_or_default());
    if runtime["available"] != serde_json::Value::Bool(true) {
        return Err("ONNX Runtime 未加载成功".to_string());
    }

    println!("\n== 音色包 ==");
    let (timbre, name) = voice::resolve_timbre(&pack.to_string_lossy(), "");
    let readiness = voice::check_model(&timbre);
    println!("name={name} ready={} reason={}", readiness.ready, readiness.reason);
    println!(
        "weights={} bytes sha256_ok={} license={:?} commercial={}",
        readiness.weights_bytes, readiness.sha256_ok, readiness.license, readiness.commercial
    );
    if !readiness.ready {
        return Err(format!("音色包不可用：{}", readiness.reason));
    }

    println!("\n== 会话与 IO ==");
    let path = timbre.onnx.model_path(&timbre.dir);
    let session = melody_native::onnx::Session::load(&path.to_string_lossy(), 2)?;
    println!("inputs={:?}", session.inputs);
    println!("outputs={:?}", session.outputs);

    println!("\n== 分句推理 ==");
    let segs = vec![
        (64, "我们".to_string()),
        (67, "一起".to_string()),
        (69, "走过".to_string()),
    ];
    let target = 44_100usize * 2;
    let samples = voice::render_onnx_phrase(&timbre, &segs, target, 44_100)?;
    let peak = samples.iter().fold(0.0f32, |a, b| a.max(b.abs()));
    let rms = (samples.iter().map(|s| s * s).sum::<f32>() / samples.len() as f32).sqrt();
    println!(
        "frames={} expect={} peak={peak:.3} rms={rms:.4}",
        samples.len(),
        target
    );
    if samples.len() != target {
        return Err("OLA 对齐后的长度不等于目标长度".to_string());
    }
    if peak <= 0.01 || rms <= 0.001 {
        return Err("推理输出近乎静音".to_string());
    }

    println!("\n== 授权/完整性拒绝 ==");
    let mut tampered = timbre.clone();
    tampered.onnx.weights_sha256 = "0".repeat(64);
    let bad = voice::check_model(&tampered);
    println!("tampered ready={} reason={}", bad.ready, bad.reason);
    if bad.ready {
        return Err("篡改的权重仍被接受".to_string());
    }

    let mut unlicensed = timbre.clone();
    unlicensed.onnx.license = "all-rights-reserved".to_string();
    let bad2 = voice::check_model(&unlicensed);
    println!("unlicensed ready={} reason={}", bad2.ready, bad2.reason);
    if bad2.ready {
        return Err("未知授权仍被接受".to_string());
    }

    // 缺权重文件
    let mut missing = timbre.clone();
    missing.onnx.model_file = "not-here.onnx".to_string();
    let bad3 = voice::check_model(&missing);
    println!("missing ready={} reason={}", bad3.ready, bad3.reason);
    if bad3.ready {
        return Err("缺失权重仍被接受".to_string());
    }

    println!("\nALL OK");
    Ok(())
}
