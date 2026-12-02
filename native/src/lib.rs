pub mod acoustic;
pub mod encode;
pub mod harmony;
pub mod hash;
pub mod license_list;
pub mod lyrics;
pub mod midi;
pub mod mix;
pub mod model;
pub mod onnx;
pub mod phonemize;
pub mod pinyin_table;
pub mod plan;
pub mod prosody;
pub mod rng;
pub mod soulx;
pub mod style;
pub mod synth;
pub mod text;
pub mod theory;
pub mod voice;

use std::ffi::{CStr, CString};
use std::os::raw::c_char;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::path::PathBuf;
use std::time::{SystemTime, UNIX_EPOCH};

use serde::Deserialize;
use serde_json::json;

use crate::model::{ComposeRequest, ComposeResult, LyricRequest};
use crate::text::{now_seed, sanitize_filename};

const SAMPLE_RATE: u32 = 44_100;
const BITRATE_KBPS: u32 = 192;

fn read_cstr(ptr: *const c_char) -> Result<String, String> {
    if ptr.is_null() {
        return Err("null pointer".to_string());
    }
    unsafe { CStr::from_ptr(ptr) }
        .to_str()
        .map(|s| s.to_string())
        .map_err(|e| format!("invalid utf-8: {e}"))
}

fn respond(result: Result<serde_json::Value, String>) -> *mut c_char {
    let value = match result {
        Ok(data) => json!({ "ok": true, "data": data }),
        Err(error) => json!({ "ok": false, "error": error }),
    };
    let text = value.to_string();
    CString::new(text)
        .unwrap_or_else(|_| CString::new(r#"{"ok":false,"error":"nul byte"}"#).unwrap())
        .into_raw()
}

#[no_mangle]
pub extern "C" fn mn_version() -> *mut c_char {
    CString::new(format!(
        "0.4.0|rusty_mp3 1.2|{} Hz|{} kbps",
        SAMPLE_RATE, BITRATE_KBPS
    ))
    .unwrap()
    .into_raw()
}

#[no_mangle]
pub extern "C" fn mn_generate_lyrics(request_json: *const c_char) -> *mut c_char {
    let result = catch_unwind(AssertUnwindSafe(|| {
        let raw = read_cstr(request_json)?;
        let req: LyricRequest =
            serde_json::from_str(&raw).map_err(|e| format!("invalid request: {e}"))?;
        let out = lyrics::generate(&req)?;
        serde_json::to_value(out).map_err(|e| format!("serialize failed: {e}"))
    }))
    .unwrap_or_else(|_| Err("native lyric engine panicked".to_string()));
    respond(result)
}

#[no_mangle]
pub extern "C" fn mn_compose(request_json: *const c_char) -> *mut c_char {
    let result = catch_unwind(AssertUnwindSafe(|| {
        let raw = read_cstr(request_json)?;
        let req: ComposeRequest =
            serde_json::from_str(&raw).map_err(|e| format!("invalid request: {e}"))?;
        compose(&req)
    }))
    .unwrap_or_else(|_| Err("native composition engine panicked".to_string()));
    respond(result)
}

#[no_mangle]
pub extern "C" fn mn_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        unsafe {
            drop(CString::from_raw(ptr));
        }
    }
}

#[derive(Debug, Deserialize)]
struct ExportRequest {
    request: ComposeRequest,
    #[serde(default)]
    kind: String,
    #[serde(default)]
    output_dir: String,
}

#[derive(Debug, Deserialize)]
struct MixLineRequest {
    path: String,
    start: f64,
    end: f64,
}

#[derive(Debug, Deserialize)]
struct MixRequest {
    master_path: String,
    #[serde(default)]
    output_dir: String,
    #[serde(default)]
    title: String,
    #[serde(default = "default_gain")]
    gain: f32,
    #[serde(default)]
    lines: Vec<MixLineRequest>,
}

fn default_gain() -> f32 {
    1.0
}

#[derive(Debug, Deserialize)]
struct VoiceModelsRequest {
    #[serde(default)]
    dir: String,
}

/// 扫描本地歌声音色包：{"dir": "<voice_models>"}。
#[no_mangle]
pub extern "C" fn mn_voice_models(request_json: *const c_char) -> *mut c_char {
    let result = catch_unwind(AssertUnwindSafe(|| {
        let raw = read_cstr(request_json)?;
        let req: VoiceModelsRequest =
            serde_json::from_str(&raw).map_err(|e| format!("invalid request: {e}"))?;
        let models = voice::list_models(&req.dir);
        let licenses = if req.dir.trim().is_empty() {
            license_list::LicenseList::builtin()
        } else {
            license_list::LicenseList::load(std::path::Path::new(req.dir.trim()))
        };
        Ok(json!({
            "dir": req.dir,
            "models": models,
            "runtime": voice::runtime_info(),
            "license_list": {
                "version": licenses.version,
                "source": if licenses.from_file { licenses.source.clone() } else { "builtin".to_string() },
                "from_file": licenses.from_file,
                "updated": licenses.updated,
                "path": licenses.path,
                "entries": licenses.entries,
            },
        }))
    }))
    .unwrap_or_else(|_| Err("native voice model scan panicked".to_string()));
    respond(result)
}

#[derive(Debug, Deserialize)]
struct SoulxStatusRequest {
    /// `voice_models/soulx-singer-int8` 的绝对路径。
    #[serde(default)]
    dir: String,
}

/// SoulX-Singer 安装状态：{"dir": "<voice_models>/soulx-singer-int8"}。
#[no_mangle]
pub extern "C" fn mn_soulx_status(request_json: *const c_char) -> *mut c_char {
    let result = catch_unwind(AssertUnwindSafe(|| {
        let raw = read_cstr(request_json)?;
        let req: SoulxStatusRequest =
            serde_json::from_str(&raw).map_err(|e| format!("invalid request: {e}"))?;
        let dir = if req.dir.trim().is_empty() {
            std::path::PathBuf::from(soulx::DIR)
        } else {
            std::path::PathBuf::from(req.dir.trim())
        };
        Ok(serde_json::to_value(soulx::status(&dir))
            .map_err(|e| format!("serialize status: {e}"))?)
    }))
    .unwrap_or_else(|_| Err("native soulx status panicked".to_string()));
    respond(result)
}

#[derive(Debug, Deserialize)]
struct AssembleRequest {
    #[serde(default)]
    output_dir: String,
    #[serde(default)]
    title: String,
    #[serde(default)]
    duration_secs: f64,
    #[serde(default = "default_gain")]
    gain: f32,
    #[serde(default)]
    lines: Vec<MixLineRequest>,
}

/// 把逐行 TTS 音频按时间轴拼成独立人声分轨（WAV）。
#[no_mangle]
pub extern "C" fn mn_assemble_tts(request_json: *const c_char) -> *mut c_char {
    let result = catch_unwind(AssertUnwindSafe(|| {
        let raw = read_cstr(request_json)?;
        let req: AssembleRequest =
            serde_json::from_str(&raw).map_err(|e| format!("invalid request: {e}"))?;
        let out_dir = req.output_dir.trim();
        if out_dir.is_empty() {
            return Err("missing output_dir".to_string());
        }
        let lines: Vec<mix::TtsLine> = req
            .lines
            .iter()
            .filter(|l| !l.path.trim().is_empty())
            .map(|l| mix::TtsLine {
                path: l.path.clone(),
                start: l.start,
                end: l.end,
            })
            .collect();
        if lines.is_empty() {
            return Err("no tts lines provided".to_string());
        }
        let stamp = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_secs())
            .unwrap_or_else(|_| now_seed());
        let stem = mix::assemble_tts_stem(
            &lines,
            out_dir,
            req.title.trim(),
            req.duration_secs,
            req.gain,
            stamp,
        )?;
        Ok(json!({
            "path": stem.path,
            "size_bytes": stem.size_bytes,
            "duration_secs": stem.duration_secs,
            "lines": stem.lines,
        }))
    }))
    .unwrap_or_else(|_| Err("native tts stem panicked".to_string()));
    respond(result)
}

/// 导出 MIDI / 分轨 WAV。请求：{"request": ComposeRequest, "kind": "midi"|"stems", "output_dir": "..."}
#[no_mangle]
pub extern "C" fn mn_export(request_json: *const c_char) -> *mut c_char {
    let result = catch_unwind(AssertUnwindSafe(|| {
        let raw = read_cstr(request_json)?;
        let req: ExportRequest =
            serde_json::from_str(&raw).map_err(|e| format!("invalid request: {e}"))?;
        let out_dir = if req.output_dir.trim().is_empty() {
            req.request.output_dir.clone()
        } else {
            req.output_dir.clone()
        };
        let out_dir = out_dir.trim().to_string();
        if out_dir.is_empty() {
            return Err("missing output_dir".to_string());
        }
        std::fs::create_dir_all(&out_dir)
            .map_err(|e| format!("cannot create {out_dir}: {e}"))?;
        let plan = plan::build(&req.request)?;
        let mut files: Vec<serde_json::Value> = Vec::new();

        if req.kind == "midi" {
            let bytes = midi::build_midi(&plan);
            let name = format!("{}.mid", sanitize_filename(&plan.title));
            let path = PathBuf::from(&out_dir).join(&name);
            std::fs::write(&path, &bytes)
                .map_err(|e| format!("cannot write {}: {e}", path.display()))?;
            files.push(json!({
                "kind": "midi",
                "name": name,
                "path": path.to_string_lossy(),
                "size_bytes": bytes.len() as u64,
            }));
        } else {
            const GROUPS: [(&str, &str); 5] = [
                ("drums", "鼓组"),
                ("bass", "贝斯"),
                ("chords", "和声"),
                ("lead", "主奏"),
                ("vocal", "人声"),
            ];
            for (group, label) in GROUPS {
                let mask = synth::RenderMask::only(group)
                    .ok_or_else(|| format!("unknown stem {group}"))?;
                let mut rendered = synth::render_stem(&plan, SAMPLE_RATE, mask)?;
                // 分轨文件独立使用，按 -3 dBFS 归一化，方便直接拖进 DAW。
                let peak = rendered.pcm.iter().fold(0.0f32, |a, b| a.max(b.abs()));
                if peak > 0.001 {
                    let scale = 0.7 / peak;
                    for s in rendered.pcm.iter_mut() {
                        *s *= scale;
                    }
                }
                let name = format!(
                    "{}_{}.wav",
                    sanitize_filename(&plan.title),
                    group
                );
                let path = PathBuf::from(&out_dir).join(&name);
                encode::write_wav(&path.to_string_lossy(), &rendered.pcm, SAMPLE_RATE)?;
                files.push(json!({
                    "kind": group,
                    "label": label,
                    "name": name,
                    "path": path.to_string_lossy(),
                    "size_bytes": std::fs::metadata(&path).map(|m| m.len()).unwrap_or(0),
                    "duration_secs": rendered.duration_secs,
                }));
            }
        }

        Ok(json!({
            "title": plan.title,
            "style": plan.style.name,
            "bpm": plan.bpm.round() as u32,
            "seed": plan.seed,
            "dir": out_dir,
            "files": files,
        }))
    }))
    .unwrap_or_else(|_| Err("native export panicked".to_string()));
    respond(result)
}

/// 云端 TTS 人声混音：{"master_path": "...", "lines": [{"path","start","end"}], ...}
#[no_mangle]
pub extern "C" fn mn_mix_vocals(request_json: *const c_char) -> *mut c_char {
    let result = catch_unwind(AssertUnwindSafe(|| {
        let raw = read_cstr(request_json)?;
        let req: MixRequest =
            serde_json::from_str(&raw).map_err(|e| format!("invalid request: {e}"))?;
        if req.master_path.trim().is_empty() {
            return Err("missing master_path".to_string());
        }
        let lines: Vec<mix::TtsLine> = req
            .lines
            .iter()
            .filter(|l| !l.path.trim().is_empty())
            .map(|l| mix::TtsLine {
                path: l.path.clone(),
                start: l.start,
                end: l.end,
            })
            .collect();
        if lines.is_empty() {
            return Err("no tts lines provided".to_string());
        }
        let out_dir = if req.output_dir.trim().is_empty() {
            PathBuf::from(".")
        } else {
            PathBuf::from(req.output_dir.trim())
        };
        let stamp = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_secs())
            .unwrap_or_else(|_| now_seed());
        let mixed = mix::mix_tts(
            req.master_path.trim(),
            &out_dir.to_string_lossy(),
            req.title.trim(),
            &lines,
            req.gain,
            stamp,
        )?;
        Ok(json!({
            "path": mixed.path,
            "size_bytes": mixed.size_bytes,
            "duration_secs": mixed.duration_secs,
            "lines": lines.len(),
        }))
    }))
    .unwrap_or_else(|_| Err("native tts mix panicked".to_string()));
    respond(result)
}

#[derive(Debug, Deserialize)]
struct ProbeRequest {
    #[serde(default)]
    dir: String,
}

/// 探测一个音色包里的 ONNX 模型能否真正加载：`{"dir": "<pack>"}`。
///
/// 真会创建一个 ORT 会话（因此能暴露算子缺失、模型损坏等问题），
/// 但不会跑推理，所以耗时在毫秒级。
#[no_mangle]
pub extern "C" fn mn_onnx_probe(request_json: *const c_char) -> *mut c_char {
    let result = catch_unwind(AssertUnwindSafe(|| {
        let raw = read_cstr(request_json)?;
        let req: ProbeRequest =
            serde_json::from_str(&raw).map_err(|e| format!("invalid request: {e}"))?;
        let dir = req.dir.trim();
        if dir.is_empty() {
            return Err("missing dir".to_string());
        }
        let (timbre, name) = voice::resolve_timbre(dir, "");
        let readiness = voice::check_model(&timbre);
        let runtime = voice::runtime_info();
        if !readiness.ready {
            return Ok(json!({
                "ready": false,
                "reason": readiness.reason,
                "name": name,
                "runtime": runtime,
                "license": readiness.license,
                "license_label": readiness.license_label,
                "license_url": readiness.license_url,
                "license_list_version": readiness.license_list_version,
                "license_list_source": readiness.license_list_source,
                "has_weights": readiness.has_weights,
                "sha256_ok": readiness.sha256_ok,
            }));
        }
        let path = timbre.onnx.model_path(&timbre.dir);
        // 探测与实际合成用同一套加速策略，保证「能探测通过」=「真机真的能跑」。
        let session =
            onnx::Session::load_accel(&path.to_string_lossy(), 2, onnx::Accel::parse(&timbre.onnx.accel))?;
        Ok(json!({
            "ready": true,
            "reason": "可加载",
            "name": name,
            "runtime": runtime,
            "license": readiness.license,
            "license_label": readiness.license_label,
            "license_url": readiness.license_url,
            "license_list_version": readiness.license_list_version,
            "license_list_source": readiness.license_list_source,
            "has_weights": true,
            "weights_bytes": readiness.weights_bytes,
            "sha256_ok": readiness.sha256_ok,
            "commercial": readiness.commercial,
            "attribution": readiness.attribution,
            "sample_rate": readiness.sample_rate,
            "ep": session.ep,
            "inputs": session.inputs,
            "outputs": session.outputs,
        }))
    }))
    .unwrap_or_else(|_| Err("native onnx probe panicked".to_string()));
    respond(result)
}

#[derive(Debug, Deserialize)]
struct Sha256Request {
    path: String,
}

/// 计算文件 SHA-256（流式读盘，不把整个文件读进内存）。
/// 用于下载的离线歌声模型做完整性校验——170 MB 权重没法整块进内存。
#[no_mangle]
pub extern "C" fn mn_sha256(request_json: *const c_char) -> *mut c_char {
    let result = catch_unwind(AssertUnwindSafe(|| {
        let raw = read_cstr(request_json)?;
        let req: Sha256Request =
            serde_json::from_str(&raw).map_err(|e| format!("invalid request: {e}"))?;
        let path = req.path.trim();
        if path.is_empty() {
            return Err("missing path".to_string());
        }
        let mut file =
            std::fs::File::open(path).map_err(|e| format!("open {path} failed: {e}"))?;
        let mut hasher = crate::hash::Sha256::new();
        let mut buf = vec![0u8; 1 << 20];
        let mut total: u64 = 0;
        loop {
            let n = std::io::Read::read(&mut file, &mut buf)
                .map_err(|e| format!("read {path} failed: {e}"))?;
            if n == 0 {
                break;
            }
            hasher.update(&buf[..n]);
            total += n as u64;
        }
        Ok(json!({
            "path": path,
            "bytes": total,
            "sha256": crate::hash::to_hex(hasher.finalize()),
        }))
    }))
    .unwrap_or_else(|_| Err("native sha256 panicked".to_string()));
    respond(result)
}

#[derive(Debug, Deserialize)]
struct ProsodyRequest {
    #[serde(default)]
    lines: Vec<crate::prosody::ProsodyLine>,
    #[serde(default)]
    settings: crate::prosody::ProsodySettings,
}

/// 朗读韵律计划：按标点分句 + 按段落能量调语速/音高。
///
/// 入参 `{"lines": [{text,start,end,section,kind}], "settings": {...}}`，
/// 返回 `{segments:[{line,index,text,start,end,speed,pitch,pause_after_ms,...}], pauses, ...}`。
/// Dart 侧据此逐段合成，段间空白就是停顿。
#[no_mangle]
pub extern "C" fn mn_tts_plan(request_json: *const c_char) -> *mut c_char {
    let result = catch_unwind(AssertUnwindSafe(|| {
        let raw = read_cstr(request_json)?;
        let req: ProsodyRequest =
            serde_json::from_str(&raw).map_err(|e| format!("invalid request: {e}"))?;
        if req.lines.is_empty() {
            return Err("missing lines".to_string());
        }
        let plan = crate::prosody::plan(&req.lines, &req.settings);
        serde_json::to_value(plan).map_err(|e| format!("serialize failed: {e}"))
    }))
    .unwrap_or_else(|_| Err("native tts plan panicked".to_string()));
    respond(result)
}

#[derive(Debug, Deserialize)]
struct AnalyzeRequest {
    path: String,
    #[serde(default = "default_n_fft")]
    n_fft: usize,
    #[serde(default = "default_hop")]
    hop: usize,
    #[serde(default = "default_mels")]
    n_mels: usize,
    #[serde(default)]
    spec_min: f32,
    #[serde(default)]
    spec_max: f32,
}

fn default_n_fft() -> usize {
    1024
}

fn default_hop() -> usize {
    256
}

fn default_mels() -> usize {
    80
}

/// 声学分析：对一段音频算 F0 与 log-mel，返回统计值。
///
/// 用途是把「F0/mel 前端」暴露出来验证，也为后续声码器/音色转换留接口。
#[no_mangle]
pub extern "C" fn mn_analyze(request_json: *const c_char) -> *mut c_char {
    let result = catch_unwind(AssertUnwindSafe(|| {
        let raw = read_cstr(request_json)?;
        let req: AnalyzeRequest =
            serde_json::from_str(&raw).map_err(|e| format!("invalid request: {e}"))?;
        if req.path.trim().is_empty() {
            return Err("missing path".to_string());
        }
        let decoded = encode::decode_audio(req.path.trim())?;
        let stereo = encode::to_stereo(&decoded, SAMPLE_RATE);
        let mono: Vec<f32> = stereo.chunks(2).map(|c| (c[0] + c[1]) * 0.5).collect();
        let duration = mono.len() as f64 / SAMPLE_RATE as f64;
        let f0 = acoustic::f0_contour(&mono, SAMPLE_RATE, req.hop, 65.0, 1100.0);
        let voiced: Vec<f32> = f0.iter().copied().filter(|v| *v > 0.0).collect();
        let f0_mean = if voiced.is_empty() {
            0.0
        } else {
            voiced.iter().sum::<f32>() / voiced.len() as f32
        };
        let (data, frames, mels) = acoustic::log_mel(
            &mono,
            SAMPLE_RATE,
            req.n_fft,
            req.hop,
            req.n_mels,
            40.0,
            SAMPLE_RATE as f64 / 2.0,
        );
        let spec_min = data.iter().cloned().fold(f32::INFINITY, f32::min);
        let spec_max = data.iter().cloned().fold(f32::NEG_INFINITY, f32::max);
        Ok(json!({
            "duration_secs": duration,
            "sample_rate": SAMPLE_RATE,
            "f0_frames": f0.len(),
            "f0_mean": f0_mean,
            "f0_voiced_ratio": if f0.is_empty() { 0.0 } else { voiced.len() as f32 / f0.len() as f32 },
            "mel_frames": frames,
            "n_mels": mels,
            "spec_min": spec_min,
            "spec_max": spec_max,
            "declared_spec_min": req.spec_min,
            "declared_spec_max": req.spec_max,
        }))
    }))
    .unwrap_or_else(|_| Err("native analyze panicked".to_string()));
    respond(result)
}

fn compose(req: &ComposeRequest) -> Result<serde_json::Value, String> {    let plan = plan::build(req)?;
    let rendered = synth::render(&plan, SAMPLE_RATE)?;
    let mp3 = encode::encode_mp3(&rendered.pcm, SAMPLE_RATE, BITRATE_KBPS)?;
    let duration_ms = (rendered.pcm.len() as f64 / 2.0 / SAMPLE_RATE as f64 * 1000.0) as u64;
    let tag = encode::id3_tag(
        &plan.title,
        "声澜 AI",
        &format!("{} · {}", plan.style.name, plan.mood),
        &plan.style.name,
        duration_ms,
    );

    let out_dir = if req.output_dir.trim().is_empty() {
        PathBuf::from(".")
    } else {
        PathBuf::from(req.output_dir.trim())
    };
    std::fs::create_dir_all(&out_dir)
        .map_err(|e| format!("cannot create output directory {}: {e}", out_dir.display()))?;

    let stamp = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or_else(|_| now_seed());
    let file_name = format!(
        "{}_{}_{}.mp3",
        sanitize_filename(&plan.title),
        stamp,
        plan.seed % 100_000
    );
    let path = out_dir.join(&file_name);

    let mut file_bytes = Vec::with_capacity(tag.len() + mp3.len());
    file_bytes.extend_from_slice(&tag);
    file_bytes.extend_from_slice(&mp3);
    std::fs::write(&path, &file_bytes)
        .map_err(|e| format!("cannot write {}: {e}", path.display()))?;

    let result = ComposeResult {
        path: path.to_string_lossy().to_string(),
        file_name,
        title: plan.title.clone(),
        style: plan.style.name.clone(),
        secondary_style: plan.secondary_style.clone(),
        style_mix: plan.style_mix,
        mood: plan.mood.clone(),
        key: plan.key.name.clone(),
        bpm: plan.bpm.round() as u32,
        seed: plan.seed,
        duration_secs: rendered.duration_secs,
        sample_rate: SAMPLE_RATE,
        bitrate_kbps: BITRATE_KBPS,
        size_bytes: file_bytes.len() as u64,
        chords: plan.chord_events(),
        sections: plan.section_infos(),
        melody: plan.note_events(),
        timeline: plan.line_timings(),
        waveform: rendered.waveform,
        lyrics: plan.lyrics_text.clone(),
        engine: "shenglan-rust-dsp-v4".to_string(),
        vocal_engine: plan.vocal_engine.clone(),
        mix: plan.mix.clone(),
        chord_edits: plan.chord_edits.clone(),
        voice_model: plan.voice_model.clone(),
        voice_status: rendered.voice_status.clone(),
        harmony: plan.harmony_events(),
        harmony_settings: plan.harmony_settings.clone(),
        harmony_status: if plan.harmony.is_empty() {
            String::new()
        } else {
            format!(
                "和声 {} 音 · {}{}",
                plan.harmony.len(),
                match plan.harmony_settings.mode.as_str() {
                    "sixth" => "六度",
                    "octave" => "八度",
                    _ => "三度",
                },
                if plan.harmony_settings.direction == "above" {
                    "上方"
                } else {
                    "下方"
                }
            )
        },
    };
    serde_json::to_value(result).map_err(|e| format!("serialize failed: {e}"))
}

/// Host-only convenience used by the example binary and tests.
pub fn render_demo(topic: &str, output_dir: &str) -> Result<String, String> {
    let lyrics = lyrics::generate(&LyricRequest {
        topic: topic.to_string(),
        title: String::new(),
        mood: "温柔".to_string(),
        style: "流行".to_string(),
        keywords: vec!["晚风".to_string(), "星光".to_string()],
        seed: 20261130,
    })?;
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
        output_dir: output_dir.to_string(),
        vocal: true,
        vocal_engine: "synth".to_string(),
        ..Default::default()
    };
    let value = compose(&req)?;
    Ok(value
        .get("path")
        .and_then(|v| v.as_str())
        .unwrap_or_default()
        .to_string())
}
