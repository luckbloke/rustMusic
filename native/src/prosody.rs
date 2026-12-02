//! 朗读韵律：按标点分句，按段落能量调配语速与语调。
//!
//! 以前 TTS 是「一行一次请求 + 整行塞进窗口」：逗号处不停、句末不停，
//! 而且不管主歌还是副歌都用同一个语速，长句会赶、短句会拖。
//!
//! 这里把一行拆成若干**短语**：
//!
//! 1. 在 `，、；：` 与 `。！？…` 处断句，标点跟着前一个短语；
//! 2. 停顿长度按标点类型给默认值（逗号 180 ms / 句末 340 ms），
//!    再从该行的可用时长里扣掉——剩下的时间按字数分配给各个短语；
//! 3. 语速、音高按段落类型（副歌更亮更快、主歌更收）微调，
//!    疑问句尾音上扬、陈述句尾音落下；
//! 4. 顺带产出一句「情感指令」，云端 TTS 支持 `instructions` 时可以直传。
//!
//! Dart 侧拿到短语窗口后逐段合成、逐段入混音；由于每段只占「说话时间」，
//! 段与段之间的空白就是真正的换气停顿。

use serde::{Deserialize, Serialize};

/// 一行歌词（对应 `LineTiming`）。
#[derive(Debug, Clone, Deserialize)]
pub struct ProsodyLine {
    #[serde(default)]
    pub text: String,
    #[serde(default)]
    pub start: f64,
    #[serde(default)]
    pub end: f64,
    #[serde(default)]
    pub section: String,
    /// `chorus` / `verse` / `pre` / `bridge` / `intro` / `outro`。
    #[serde(default)]
    pub kind: String,
}

#[derive(Debug, Clone, Deserialize)]
pub struct ProsodySettings {
    /// 标点停顿（毫秒）。
    #[serde(default = "d_comma_ms")]
    pub comma_ms: u32,
    /// 句末停顿（毫秒）。
    #[serde(default = "d_sentence_ms")]
    pub sentence_ms: u32,
    /// 单次停顿上限，避免一句里塞进过长的空白。
    #[serde(default = "d_max_pause_ms")]
    pub max_pause_ms: u32,
    /// 是否按段落能量调整语速与音高。
    #[serde(default = "d_true")]
    pub energy_tone: bool,
    /// 基准语速（乘数，1.0 为原速）。
    #[serde(default = "d_one")]
    pub base_rate: f32,
    /// 基准音高（乘数）。
    #[serde(default = "d_one")]
    pub base_pitch: f32,
    /// 情绪（温柔 / 思念 / 治愈 / 热血 / 孤独 / 浪漫），用于生成情感指令。
    #[serde(default)]
    pub mood: String,
    /// 是否生成情感指令（云端 TTS 的 `instructions`）。
    #[serde(default)]
    pub instructions: bool,
}

fn d_comma_ms() -> u32 {
    180
}
fn d_sentence_ms() -> u32 {
    340
}
fn d_max_pause_ms() -> u32 {
    700
}
fn d_one() -> f32 {
    1.0
}
fn d_true() -> bool {
    true
}

impl Default for ProsodySettings {
    fn default() -> Self {
        Self {
            comma_ms: d_comma_ms(),
            sentence_ms: d_sentence_ms(),
            max_pause_ms: d_max_pause_ms(),
            energy_tone: true,
            base_rate: 1.0,
            base_pitch: 1.0,
            mood: String::new(),
            instructions: false,
        }
    }
}

impl ProsodySettings {
    fn sanitized(&self) -> Self {
        Self {
            comma_ms: self.comma_ms.clamp(0, 1200),
            sentence_ms: self.sentence_ms.clamp(0, 1600),
            max_pause_ms: self.max_pause_ms.clamp(60, 2000),
            energy_tone: self.energy_tone,
            base_rate: if self.base_rate.is_finite() {
                self.base_rate.clamp(0.5, 2.0)
            } else {
                1.0
            },
            base_pitch: if self.base_pitch.is_finite() {
                self.base_pitch.clamp(0.5, 2.0)
            } else {
                1.0
            },
            mood: self.mood.trim().to_string(),
            instructions: self.instructions,
        }
    }
}

/// 一个短语：占有 `start..end` 的窗口，唱/说 `text`。
#[derive(Debug, Clone, Serialize)]
pub struct ProsodySegment {
    /// 所属行号（`ProsodyLine` 的下标）。
    pub line: usize,
    /// 行内序号。
    pub index: usize,
    pub text: String,
    /// 短语自身的时长（秒），不含后面那个停顿。
    pub start: f64,
    pub end: f64,
    pub speed: f32,
    pub pitch: f32,
    /// 短语之后的停顿（毫秒），最后一个短语为 0。
    pub pause_after_ms: u32,
    pub section: String,
    /// 段落能量 0..1（副歌最高）。
    pub energy: f32,
    /// 云端 TTS 的 `instructions`，仅当 `settings.instructions` 为真时非空。
    pub instruction: String,
}

#[derive(Debug, Clone, Serialize)]
pub struct ProsodyPlan {
    pub segments: Vec<ProsodySegment>,
    /// 一共插入了多少个停顿。
    pub pauses: usize,
    pub total_pause_ms: u32,
    /// 实际使用的设置（夹取后的）。
    pub settings: ProsodySettingsWire,
}

/// 序列化用的设置快照（前端要回显实际生效的停顿）。
#[derive(Debug, Clone, Serialize)]
pub struct ProsodySettingsWire {
    pub comma_ms: u32,
    pub sentence_ms: u32,
    pub max_pause_ms: u32,
    pub energy_tone: bool,
}

/// 段落能量：副歌最满，前奏/尾声最收。
pub fn section_energy(kind: &str) -> f32 {
    match kind {
        "chorus" => 0.92,
        "pre" => 0.68,
        "bridge" => 0.6,
        "verse" => 0.52,
        "outro" => 0.38,
        "intro" => 0.3,
        _ => 0.55,
    }
}

fn is_sentence_end(c: char) -> bool {
    matches!(c, '。' | '！' | '？' | '!' | '?' | '…' | '.' | ';' | '；')
}

fn is_soft_break(c: char) -> bool {
    matches!(
        c,
        '，' | '、' | ',' | '：' | ':' | '—' | '～' | '~' | '·' | ' '
    )
}

/// 把一个字符串按标点切成短语，返回 (文本, 停顿毫秒)。
pub fn split_phrases(text: &str, comma_ms: u32, sentence_ms: u32, max_pause: u32) -> Vec<(String, u32)> {
    let mut out: Vec<(String, u32)> = Vec::new();
    let mut buf = String::new();
    for c in text.chars() {
        if c == '\n' {
            if !buf.trim().is_empty() {
                out.push((buf.trim().to_string(), comma_ms));
            }
            buf.clear();
            continue;
        }
        buf.push(c);
        let pause = if is_sentence_end(c) {
            // 「…」经常连写，只算一次停顿。
            if out.last().map(|(_, p)| *p >= sentence_ms).unwrap_or(false) {
                0
            } else {
                sentence_ms
            }
        } else if is_soft_break(c) {
            comma_ms
        } else {
            0
        };
        if pause > 0 {
            let trimmed = buf.trim();
            if !trimmed.is_empty() {
                out.push((trimmed.to_string(), pause.min(max_pause)));
            }
            buf.clear();
        }
    }
    let tail = buf.trim();
    if !tail.is_empty() {
        out.push((tail.to_string(), 0));
    }
    // 太碎的短语（比如单独的「啊」）并回前一个，避免每两个字一次请求。
    let mut merged: Vec<(String, u32)> = Vec::new();
    for (text, pause) in out {
        let short = weight(&text) < 2.0 && !text.chars().any(is_sentence_end);
        if short && !merged.is_empty() {
            let last = merged.last_mut().unwrap();
            last.0.push_str(&text);
            last.1 = pause.max(last.1);
        } else {
            merged.push((text, pause));
        }
    }
    // 最后一个短语不需要停顿。
    if let Some(last) = merged.last_mut() {
        last.1 = 0;
    }
    merged.retain(|(t, _)| !t.trim().is_empty());
    merged
}

/// 字符权重：汉字算 1，标点与空格不占时间。
pub fn weight(text: &str) -> f32 {
    let mut w: f32 = 0.0;
    for c in text.chars() {
        if c.is_whitespace() {
            continue;
        }
        if is_sentence_end(c) || is_soft_break(c) {
            continue;
        }
        w += if c.is_ascii() { 0.55 } else { 1.0 };
    }
    w.max(0.5)
}

/// 生成整首的朗读计划。
pub fn plan(lines: &[ProsodyLine], settings: &ProsodySettings) -> ProsodyPlan {
    let s = settings.sanitized();
    let mut segments = Vec::new();
    let mut pauses = 0usize;
    let mut total_pause_ms = 0u32;

    for (li, line) in lines.iter().enumerate() {
        let text = line.text.trim();
        if text.is_empty() {
            continue;
        }
        let window = (line.end - line.start).max(0.3);
        let mut phrases = split_phrases(text, s.comma_ms, s.sentence_ms, s.max_pause_ms);
        if phrases.is_empty() {
            continue;
        }

        // 停顿不能吃掉整行：内部停顿最多占 35%，不够就按比例压缩。
        let raw_pause_ms: u32 = phrases.iter().take(phrases.len() - 1).map(|p| p.1).sum();
        let budget_ms = (window * 1000.0 * 0.35) as u32;
        let scale = if raw_pause_ms > budget_ms && raw_pause_ms > 0 {
            budget_ms as f32 / raw_pause_ms as f32
        } else {
            1.0
        };
        for p in phrases.iter_mut() {
            p.1 = ((p.1 as f32 * scale).round() as u32).max(if p.1 == 0 { 0 } else { 40 });
        }
        if phrases.len() > 1 {
            if let Some(last) = phrases.last_mut() {
                last.1 = 0;
            }
        }

        let internal_pause: f64 = phrases
            .iter()
            .take(phrases.len() - 1)
            .map(|p| p.1 as f64 / 1000.0)
            .sum();
        let speech = (window - internal_pause).max(window * 0.45);
        let total_weight: f32 = phrases.iter().map(|p| weight(&p.0)).sum();

        let energy = if s.energy_tone {
            section_energy(&line.kind)
        } else {
            0.55
        };
        let instruction = if s.instructions {
            instruction_for(&s.mood, &line.kind)
        } else {
            String::new()
        };

        let mut cursor = line.start;
        let last_idx = phrases.len() - 1;
        for (pi, (phrase_text, pause_ms)) in phrases.iter().enumerate() {
            let share = if total_weight > 0.0 {
                weight(phrase_text) / total_weight
            } else {
                1.0 / phrases.len() as f32
            };
            let dur = (speech * share as f64).max(0.12);
            let questions = phrase_text.ends_with('？') || phrase_text.ends_with('?');
            let mut speed = s.base_rate;
            let mut pitch = s.base_pitch;
            if s.energy_tone {
                speed *= 0.94 + energy * 0.16;
                pitch *= 0.985 + energy * 0.03;
            }
            if questions {
                pitch *= 1.035;
            } else if pi == last_idx {
                // 陈述句收尾略微下落，听感更自然。
                pitch *= 0.992;
            }
            segments.push(ProsodySegment {
                line: li,
                index: pi,
                text: phrase_text.clone(),
                start: cursor,
                end: cursor + dur,
                speed: (speed * 100.0).round() / 100.0,
                pitch: (pitch * 1000.0).round() / 1000.0,
                pause_after_ms: *pause_ms,
                section: line.section.clone(),
                energy,
                instruction: instruction.clone(),
            });
            cursor += dur + *pause_ms as f64 / 1000.0;
            if *pause_ms > 0 {
                pauses += 1;
                total_pause_ms += *pause_ms;
            }
        }
    }

    ProsodyPlan {
        segments,
        pauses,
        total_pause_ms,
        settings: ProsodySettingsWire {
            comma_ms: s.comma_ms,
            sentence_ms: s.sentence_ms,
            max_pause_ms: s.max_pause_ms,
            energy_tone: s.energy_tone,
        },
    }
}

/// 情感指令：云端 TTS 的 `instructions` 用中文写，模型能直接理解。
pub fn instruction_for(mood: &str, kind: &str) -> String {
    let tone = match mood {
        m if m.contains('温') => "用温柔、贴近的口气朗读",
        m if m.contains('思') => "用略带思念的、放慢的口气朗读",
        m if m.contains('治') => "用温和安抚的口气朗读，句子之间留一点呼吸",
        m if m.contains('热') => "用有力量、略快的口气朗读，重音清楚",
        m if m.contains('孤') => "用低而克制的口气朗读，句尾收住",
        m if m.contains('浪') => "用轻柔带笑的口气朗读，尾音稍扬",
        _ => "用自然的口语口气朗读",
    };
    let body = match kind {
        "chorus" => "副歌部分情绪更饱满、更连贯",
        "verse" => "主歌部分保持克制，像在耳边说话",
        "pre" => "准备进副歌，语气逐渐抬起",
        "bridge" => "桥段稍作停顿，像在回味",
        _ => "保持平稳",
    };
    format!("{tone}；{body}。不要拖长尾音，按标点自然停顿。")
}

#[cfg(test)]
mod tests {
    use super::*;

    fn line(text: &str, start: f64, end: f64, kind: &str) -> ProsodyLine {
        ProsodyLine {
            text: text.to_string(),
            start,
            end,
            section: if kind == "chorus" { "副歌" } else { "主歌" }.to_string(),
            kind: kind.to_string(),
        }
    }

    #[test]
    fn splits_on_punctuation_and_keeps_it() {
        let phrases = split_phrases("晚风吹过天台，星光落进口袋。", 180, 340, 700);
        assert_eq!(phrases.len(), 2);
        assert_eq!(phrases[0].0, "晚风吹过天台，");
        assert_eq!(phrases[0].1, 180);
        assert_eq!(phrases[1].0, "星光落进口袋。");
        assert_eq!(phrases[1].1, 0, "最后一个短语不带停顿");
    }

    #[test]
    fn windows_cover_the_line_without_overlap() {
        let lines = vec![line("把此刻唱给你听，让它停在心上。", 4.0, 8.0, "chorus")];
        let plan = plan(&lines, &ProsodySettings::default());
        assert_eq!(plan.segments.len(), 2);
        let a = &plan.segments[0];
        let b = &plan.segments[1];
        assert!(a.start >= 3.99 && a.start <= 4.01);
        // 中间留出停顿：b 的起点 = a 的终点 + 停顿
        let gap = b.start - a.end;
        assert!(
            (gap - a.pause_after_ms as f64 / 1000.0).abs() < 0.02,
            "停顿 {gap:.3}s 应等于 {}ms",
            a.pause_after_ms
        );
        assert!(b.end <= 8.01, "不能超出该行的窗口");
    }

    #[test]
    fn pauses_are_capped_inside_short_lines() {
        // 一行 8 个字却塞了 3 个逗号：停顿要被压缩，不能吃掉整行。
        let lines = vec![line("一，二，三，四", 0.0, 1.2, "verse")];
        let plan = plan(&lines, &ProsodySettings::default());
        let speech: f64 = plan
            .segments
            .iter()
            .map(|s| s.end - s.start)
            .sum();
        assert!(
            speech >= 1.2 * 0.4,
            "说话时间至少占四成，实际 {speech:.2}s"
        );
        let pauses: f64 = plan.segments.iter().map(|s| s.pause_after_ms as f64 / 1000.0).sum();
        assert!(pauses <= 1.2 * 0.36, "停顿不该超过 36%，实际 {pauses:.2}s");
    }

    #[test]
    fn chorus_speaks_faster_and_higher_than_verse() {
        let verse = plan(
            &[line("把此刻唱给你听", 0.0, 3.0, "verse")],
            &ProsodySettings::default(),
        );
        let chorus = plan(
            &[line("把此刻唱给你听", 0.0, 3.0, "chorus")],
            &ProsodySettings::default(),
        );
        assert!(chorus.segments[0].speed > verse.segments[0].speed);
        assert!(chorus.segments[0].pitch > verse.segments[0].pitch);
    }

    #[test]
    fn question_tail_rises_and_statement_tail_falls() {
        let q = plan(&[line("你还在吗？", 0.0, 2.0, "verse")], &ProsodySettings::default());
        let s = plan(&[line("我还在这里。", 0.0, 2.0, "verse")], &ProsodySettings::default());
        assert!(q.segments[0].pitch > s.segments[0].pitch);
    }

    #[test]
    fn instruction_is_empty_unless_requested() {
        let mut settings = ProsodySettings {
            mood: "温柔".to_string(),
            ..Default::default()
        };
        assert!(plan(&[line("晚风吹过天台", 0.0, 2.0, "verse")], &settings)
            .segments[0]
            .instruction
            .is_empty());
        settings.instructions = true;
        let text = plan(&[line("晚风吹过天台", 0.0, 2.0, "verse")], &settings).segments[0]
            .instruction
            .clone();
        assert!(text.contains("温柔"));
        assert!(text.contains("停顿"));
    }
}
