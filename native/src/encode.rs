use rusty_mp3::{Error, Mp3Decoder, Mp3Encoder, Mp3EncoderConfig};

pub struct DecodedAudio {
    pub samples: Vec<f32>,
    pub sample_rate: u32,
    pub channels: u16,
}

fn strip_id3(mut bytes: Vec<u8>) -> Vec<u8> {
    if bytes.starts_with(b"ID3") && bytes.len() > 10 {
        let size = ((bytes[6] as usize) << 21)
            | ((bytes[7] as usize) << 14)
            | ((bytes[8] as usize) << 7)
            | (bytes[9] as usize);
        let total = 10 + size;
        if total <= bytes.len() {
            bytes.drain(..total);
        }
    }
    bytes
}

pub fn decode_mp3(path: &str) -> Result<DecodedAudio, String> {
    let bytes = std::fs::read(path).map_err(|e| format!("cannot read {path}: {e}"))?;
    decode_mp3_bytes(&bytes)
}

/// 按文件头自动选择解码器：WAV（系统 TTS / 参考音频）或 MP3（云端 TTS）。
pub fn decode_audio(path: &str) -> Result<DecodedAudio, String> {
    let bytes = std::fs::read(path).map_err(|e| format!("cannot read {path}: {e}"))?;
    decode_audio_bytes(&bytes)
}

pub fn decode_audio_bytes(bytes: &[u8]) -> Result<DecodedAudio, String> {
    if bytes.len() > 12 && &bytes[0..4] == b"RIFF" && &bytes[8..12] == b"WAVE" {
        return decode_wav_bytes(bytes);
    }
    decode_mp3_bytes(bytes)
}

/// 解析 16-bit PCM WAV（也兼容 8/24/32-bit 整数与 32-bit 浮点）。
pub fn decode_wav_bytes(bytes: &[u8]) -> Result<DecodedAudio, String> {
    let mut pos = 12usize;
    let mut fmt: Option<(u16, u16, u32, u16)> = None; // (format, channels, rate, bits)
    let mut data: Option<&[u8]> = None;
    while pos + 8 <= bytes.len() {
        let id = &bytes[pos..pos + 4];
        let size = u32::from_le_bytes([bytes[pos + 4], bytes[pos + 5], bytes[pos + 6], bytes[pos + 7]])
            as usize;
        let body_start = pos + 8;
        let body_end = body_start.saturating_add(size).min(bytes.len());
        match id {
            b"fmt " => {
                if body_end - body_start >= 16 {
                    let body = &bytes[body_start..body_end];
                    let format = u16::from_le_bytes([body[0], body[1]]);
                    let channels = u16::from_le_bytes([body[2], body[3]]);
                    let rate = u32::from_le_bytes([body[4], body[5], body[6], body[7]]);
                    let bits = u16::from_le_bytes([body[14], body[15]]);
                    fmt = Some((format, channels, rate, bits));
                }
            }
            b"data" => data = Some(&bytes[body_start..body_end]),
            _ => {}
        }
        pos = body_end + (size & 1); // 块按偶数字节对齐
    }
    let (format, channels, rate, bits) = fmt.ok_or_else(|| "wav 缺少 fmt 块".to_string())?;
    let data = data.ok_or_else(|| "wav 缺少 data 块".to_string())?;
    if channels == 0 || channels > 2 {
        return Err(format!("不支持的声道数 {channels}"));
    }
    let mut samples: Vec<f32> = Vec::with_capacity(data.len() / (bits as usize / 8).max(1));
    match (format, bits) {
        (1, 16) => {
            for c in data.chunks_exact(2) {
                samples.push(i16::from_le_bytes([c[0], c[1]]) as f32 / 32_768.0);
            }
        }
        (1, 8) => {
            for b in data.iter() {
                samples.push((*b as f32 - 128.0) / 128.0);
            }
        }
        (1, 24) => {
            for c in data.chunks_exact(3) {
                let v = ((c[2] as i32) << 16) | ((c[1] as i32) << 8) | c[0] as i32;
                samples.push(v as f32 / 8_388_608.0);
            }
        }
        (1, 32) => {
            for c in data.chunks_exact(4) {
                let v = i32::from_le_bytes([c[0], c[1], c[2], c[3]]);
                samples.push(v as f32 / 2_147_483_648.0);
            }
        }
        (3, 32) => {
            for c in data.chunks_exact(4) {
                samples.push(f32::from_le_bytes([c[0], c[1], c[2], c[3]]));
            }
        }
        (f, b) => return Err(format!("不支持的 wav 编码 format={f} bits={b}")),
    }
    if samples.is_empty() {
        return Err("wav 没有采样数据".to_string());
    }
    Ok(DecodedAudio {
        samples,
        sample_rate: rate.max(8_000),
        channels: channels as u16,
    })
}

pub fn decode_mp3_bytes(bytes: &[u8]) -> Result<DecodedAudio, String> {
    let bytes = strip_id3(bytes.to_vec());
    let mut decoder = Mp3Decoder::new();
    decoder.push(&bytes);
    decoder.flush();
    let mut samples: Vec<f32> = Vec::new();
    let mut sample_rate = 44_100u32;
    let mut channels = 2u16;
    loop {
        match decoder.next_frame() {
            Ok(frame) => {
                sample_rate = frame.sample_rate;
                channels = frame.channels;
                samples.extend_from_slice(&frame.samples);
            }
            Err(Error::Again) | Err(Error::Eof) => break,
            Err(e) => return Err(format!("mp3 decode failed: {e}")),
        }
    }
    if samples.is_empty() {
        return Err("mp3 decode produced no samples".to_string());
    }
    Ok(DecodedAudio {
        samples,
        sample_rate,
        channels,
    })
}

/// 解码结果统一为 44.1kHz 立体声交错样本，便于混音。
pub fn to_stereo(audio: &DecodedAudio, target_rate: u32) -> Vec<f32> {
    let ch = audio.channels.max(1) as usize;
    let frames = audio.samples.len() / ch;
    let mut interleaved = Vec::with_capacity(frames * 2);
    for i in 0..frames {
        let l = audio.samples[i * ch];
        let r = if ch > 1 { audio.samples[i * ch + 1] } else { l };
        interleaved.push(l);
        interleaved.push(r);
    }
    if audio.sample_rate == target_rate || audio.sample_rate == 0 {
        return interleaved;
    }
    let ratio = target_rate as f64 / audio.sample_rate as f64;
    let out_frames = (frames as f64 * ratio).round() as usize;
    let mut out = Vec::with_capacity(out_frames * 2);
    for i in 0..out_frames {
        let pos = i as f64 / ratio;
        let idx = pos.floor() as usize;
        let frac = (pos - idx as f64) as f32;
        let next = (idx + 1).min(frames.saturating_sub(1));
        let a = idx.min(frames.saturating_sub(1));
        out.push(interleaved[a * 2] * (1.0 - frac) + interleaved[next * 2] * frac);
        out.push(interleaved[a * 2 + 1] * (1.0 - frac) + interleaved[next * 2 + 1] * frac);
    }
    out
}

/// 写 16-bit PCM 立体声 WAV。
pub fn write_wav(path: &str, pcm: &[f32], sample_rate: u32) -> Result<(), String> {
    let channels: u16 = 2;
    let bits: u16 = 16;
    let data_len = pcm.len() * 2;
    let byte_rate = sample_rate * channels as u32 * (bits as u32 / 8);
    let block_align = channels * (bits / 8);
    let mut out = Vec::with_capacity(44 + data_len);
    out.extend_from_slice(b"RIFF");
    out.extend_from_slice(&((36 + data_len) as u32).to_le_bytes());
    out.extend_from_slice(b"WAVEfmt ");
    out.extend_from_slice(&16u32.to_le_bytes());
    out.extend_from_slice(&1u16.to_le_bytes());
    out.extend_from_slice(&channels.to_le_bytes());
    out.extend_from_slice(&sample_rate.to_le_bytes());
    out.extend_from_slice(&byte_rate.to_le_bytes());
    out.extend_from_slice(&block_align.to_le_bytes());
    out.extend_from_slice(&bits.to_le_bytes());
    out.extend_from_slice(b"data");
    out.extend_from_slice(&(data_len as u32).to_le_bytes());
    for sample in pcm {
        let v = (sample.clamp(-1.0, 1.0) * 32767.0).round() as i16;
        out.extend_from_slice(&v.to_le_bytes());
    }
    std::fs::write(path, &out).map_err(|e| format!("cannot write {path}: {e}"))
}


pub fn encode_mp3(pcm: &[f32], sample_rate: u32, bitrate_kbps: u32) -> Result<Vec<u8>, String> {
    let mut encoder = Mp3Encoder::new(Mp3EncoderConfig {
        bitrate_kbps,
        vbr_quality: None,
    });
    encoder
        .push_pcm_f32(pcm, 2, sample_rate)
        .map_err(|e| format!("mp3 push failed: {e}"))?;
    encoder.finish();
    let mut out = Vec::with_capacity(pcm.len() / 6 + 4096);
    loop {
        match encoder.next_packet() {
            Ok(packet) => out.extend_from_slice(&packet),
            Err(Error::Eof) | Err(Error::Again) => break,
            Err(e) => return Err(format!("mp3 encode failed: {e}")),
        }
    }
    if out.is_empty() {
        return Err("mp3 encoder produced no packets".to_string());
    }
    Ok(out)
}

fn syncsafe(n: usize) -> [u8; 4] {
    [
        ((n >> 21) & 0x7f) as u8,
        ((n >> 14) & 0x7f) as u8,
        ((n >> 7) & 0x7f) as u8,
        (n & 0x7f) as u8,
    ]
}

fn text_frame(id: &[u8; 4], text: &str) -> Vec<u8> {
    let mut payload = Vec::with_capacity(text.len() + 1);
    payload.push(0x03); // UTF-8 (ID3v2.4)
    payload.extend_from_slice(text.as_bytes());
    let mut frame = Vec::with_capacity(payload.len() + 10);
    frame.extend_from_slice(id);
    frame.extend_from_slice(&syncsafe(payload.len()));
    frame.extend_from_slice(&[0x00, 0x00]);
    frame.extend_from_slice(&payload);
    frame
}

/// Minimal ID3v2.4 tag with UTF-8 text frames. Android's media stack and the
/// bundled just_audio player both read this without extra metadata libraries.
pub fn id3_tag(title: &str, artist: &str, album: &str, genre: &str, ms: u64) -> Vec<u8> {
    let mut frames = Vec::new();
    frames.extend(text_frame(b"TIT2", title));
    frames.extend(text_frame(b"TPE1", artist));
    frames.extend(text_frame(b"TALB", album));
    frames.extend(text_frame(b"TCON", genre));
    frames.extend(text_frame(b"TLEN", &ms.to_string()));
    frames.extend(text_frame(b"TSSE", "Shenglan Rust Engine"));
    let mut tag = Vec::with_capacity(frames.len() + 10);
    tag.extend_from_slice(b"ID3");
    tag.extend_from_slice(&[0x04, 0x00, 0x00]);
    tag.extend_from_slice(&syncsafe(frames.len()));
    tag.extend_from_slice(&frames);
    tag
}

#[cfg(test)]
mod tests {
    use super::*;

    fn wav_of(samples: &[f32], rate: u32, channels: u16) -> Vec<u8> {
        let interleaved: Vec<f32> = if channels == 1 {
            samples.to_vec()
        } else {
            samples.iter().flat_map(|s| [*s, *s]).collect()
        };
        let data: Vec<i16> = interleaved
            .iter()
            .map(|s| (s.clamp(-1.0, 1.0) * 32767.0) as i16)
            .collect();
        let bytes: Vec<u8> = data.iter().flat_map(|s| s.to_le_bytes()).collect();
        let mut out = Vec::new();
        out.extend_from_slice(b"RIFF");
        out.extend_from_slice(&((36 + bytes.len()) as u32).to_le_bytes());
        out.extend_from_slice(b"WAVEfmt ");
        out.extend_from_slice(&16u32.to_le_bytes());
        out.extend_from_slice(&1u16.to_le_bytes());
        out.extend_from_slice(&channels.to_le_bytes());
        out.extend_from_slice(&rate.to_le_bytes());
        out.extend_from_slice(&(rate * channels as u32 * 2).to_le_bytes());
        out.extend_from_slice(&(channels * 2).to_le_bytes());
        out.extend_from_slice(&16u16.to_le_bytes());
        out.extend_from_slice(b"data");
        out.extend_from_slice(&(bytes.len() as u32).to_le_bytes());
        out.extend_from_slice(&bytes);
        out
    }

    #[test]
    fn wav_roundtrip_mono() {
        let src: Vec<f32> = (0..1024)
            .map(|i| (i as f32 / 1024.0 * 6.28).sin() * 0.5)
            .collect();
        let bytes = wav_of(&src, 24_000, 1);
        let dec = decode_wav_bytes(&bytes).expect("decode");
        assert_eq!(dec.sample_rate, 24_000);
        assert_eq!(dec.channels, 1);
        assert_eq!(dec.samples.len(), 1024);
        for (a, b) in src.iter().zip(dec.samples.iter()) {
            assert!((a - b).abs() < 0.001, "{a} vs {b}");
        }
    }

    #[test]
    fn wav_roundtrip_stereo_and_sniff() {
        let src: Vec<f32> = (0..256).map(|i| (i as f32 / 256.0) * 2.0 - 1.0).collect();
        let bytes = wav_of(&src, 44_100, 2);
        // 走自动嗅探，确认 RIFF 头被识别为 WAV 而不是丢给 MP3 解码器。
        let dec = decode_audio_bytes(&bytes).expect("sniff");
        assert_eq!(dec.channels, 2);
        assert_eq!(dec.samples.len(), 512);
        assert_eq!(dec.sample_rate, 44_100);
    }

    #[test]
    fn rejects_wav_without_data_chunk() {
        let mut bytes = wav_of(&[0.1, 0.2], 16_000, 1);
        let n = bytes.len();
        bytes.truncate(n - 8);
        assert!(decode_wav_bytes(&bytes).is_err());
    }
}
