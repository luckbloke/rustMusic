use std::time::{SystemTime, UNIX_EPOCH};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SectionKind {
    Intro,
    Verse,
    PreChorus,
    Chorus,
    Bridge,
    Outro,
    Instrumental,
}

impl SectionKind {
    pub fn key(self) -> &'static str {
        match self {
            SectionKind::Intro => "intro",
            SectionKind::Verse => "verse",
            SectionKind::PreChorus => "pre",
            SectionKind::Chorus => "chorus",
            SectionKind::Bridge => "bridge",
            SectionKind::Outro => "outro",
            SectionKind::Instrumental => "instrumental",
        }
    }

    pub fn label(self) -> &'static str {
        match self {
            SectionKind::Intro => "前奏",
            SectionKind::Verse => "主歌",
            SectionKind::PreChorus => "预副歌",
            SectionKind::Chorus => "副歌",
            SectionKind::Bridge => "桥段",
            SectionKind::Outro => "尾声",
            SectionKind::Instrumental => "纯音乐",
        }
    }

    pub fn energy(self) -> f32 {
        match self {
            SectionKind::Intro => 0.35,
            SectionKind::Verse => 0.56,
            SectionKind::PreChorus => 0.76,
            SectionKind::Chorus => 1.0,
            SectionKind::Bridge => 0.5,
            SectionKind::Outro => 0.3,
            SectionKind::Instrumental => 0.5,
        }
    }

    pub fn is_vocal(self) -> bool {
        matches!(
            self,
            SectionKind::Verse
                | SectionKind::PreChorus
                | SectionKind::Chorus
                | SectionKind::Bridge
        )
    }
}

#[derive(Debug, Clone)]
pub struct ParsedSection {
    pub name: String,
    pub kind: SectionKind,
    pub lines: Vec<String>,
}

pub fn classify_section(name: &str) -> SectionKind {
    let lower = name.to_lowercase();
    let has = |needles: &[&str]| needles.iter().any(|n| lower.contains(n));
    if has(&["前奏", "间奏", "intro"]) {
        SectionKind::Intro
    } else if has(&["预副歌", "导歌", "pre-chorus", "prechorus", "pre chorus", "pre"]) {
        SectionKind::PreChorus
    } else if has(&["副歌", "chorus", "hook", "refrain"]) {
        SectionKind::Chorus
    } else if has(&["桥", "bridge", "middle 8"]) {
        SectionKind::Bridge
    } else if has(&["尾声", "尾奏", "outro", "ending"]) {
        SectionKind::Outro
    } else if has(&["纯音乐", "instrumental"]) {
        SectionKind::Instrumental
    } else {
        SectionKind::Verse
    }
}

fn header_name(line: &str) -> Option<String> {
    let t = line.trim();
    if t.is_empty() {
        return None;
    }
    let inner = if (t.starts_with('[') && t.ends_with(']'))
        || (t.starts_with('【') && t.ends_with('】'))
    {
        t[1..t.len() - 1].trim()
    } else {
        t
    };
    if inner.is_empty() {
        return None;
    }
    let has_brackets = inner.len() != t.len();
    let known = [
        "前奏", "间奏", "主歌", "预副歌", "导歌", "副歌", "桥段", "尾声", "尾奏",
        "纯音乐", "intro", "verse", "pre-chorus", "chorus", "bridge", "outro",
    ];
    let lower = inner.to_lowercase();
    if known.iter().any(|k| lower.contains(k)) && inner.chars().count() <= 18 {
        if has_brackets || inner.chars().count() <= 8 {
            return Some(inner.to_string());
        }
    }
    if has_brackets && inner.chars().count() <= 18 {
        return Some(inner.to_string());
    }
    None
}

/// Parses either explicitly tagged lyrics (`[主歌]`, `[副歌]`) or plain
/// stanzas. Plain stanzas are mapped to verse/chorus alternately so that an
/// edited lyric still produces a sensible song form.
pub fn parse_lyrics(text: &str) -> Vec<ParsedSection> {
    let normalized = text.replace("\r\n", "\n").replace('\r', "\n");
    let raw_lines: Vec<&str> = normalized.lines().collect();
    let has_headers = raw_lines.iter().any(|l| header_name(l).is_some());

    if has_headers {
        let mut out = Vec::new();
        let mut current_name = String::from("主歌");
        let mut current_kind = SectionKind::Verse;
        let mut current_lines: Vec<String> = Vec::new();

        let flush = |out: &mut Vec<ParsedSection>,
                     name: &mut String,
                     kind: &mut SectionKind,
                     lines: &mut Vec<String>| {
            if lines.is_empty() {
                return;
            }
            out.push(ParsedSection {
                name: name.clone(),
                kind: *kind,
                lines: std::mem::take(lines),
            });
        };

        for raw in &raw_lines {
            if let Some(name) = header_name(raw) {
                flush(
                    &mut out,
                    &mut current_name,
                    &mut current_kind,
                    &mut current_lines,
                );
                current_kind = classify_section(&name);
                current_name = name;
                continue;
            }
            let line = raw.trim();
            if !line.is_empty() {
                current_lines.push(line.to_string());
            }
        }
        flush(
            &mut out,
            &mut current_name,
            &mut current_kind,
            &mut current_lines,
        );
        if !out.is_empty() {
            return out;
        }
    }

    // No usable headers: split by blank lines, then by groups of four lines.
    let mut stanzas: Vec<Vec<String>> = Vec::new();
    let mut stanza: Vec<String> = Vec::new();
    for raw in raw_lines {
        let line = raw.trim();
        if line.is_empty() {
            if !stanza.is_empty() {
                stanzas.push(std::mem::take(&mut stanza));
            }
        } else {
            stanza.push(line.to_string());
        }
    }
    if !stanza.is_empty() {
        stanzas.push(stanza);
    }
    if stanzas.is_empty() {
        return Vec::new();
    }
    if stanzas.len() == 1 && stanzas[0].len() > 6 {
        let lines = std::mem::take(&mut stanzas[0]);
        for chunk in lines.chunks(4) {
            stanzas.push(chunk.to_vec());
        }
    }
    if stanzas.len() == 1 {
        let lines = std::mem::take(&mut stanzas[0]);
        if lines.len() >= 4 {
            let mid = lines.len() / 2;
            stanzas.push(lines[..mid].to_vec());
            stanzas.push(lines[mid..].to_vec());
        } else {
            stanzas.push(lines);
        }
    }

    let mut out = Vec::new();
    for (i, lines) in stanzas.into_iter().enumerate() {
        if lines.is_empty() {
            continue;
        }
        let kind = if i % 2 == 0 {
            SectionKind::Verse
        } else {
            SectionKind::Chorus
        };
        out.push(ParsedSection {
            name: kind.label().to_string(),
            kind,
            lines,
        });
    }
    out
}

pub fn render_lyrics(sections: &[(String, Vec<String>)]) -> String {
    let mut out = String::new();
    for (i, (name, lines)) in sections.iter().enumerate() {
        if i > 0 {
            out.push('\n');
        }
        out.push('[');
        out.push_str(name);
        out.push_str("]\n");
        for line in lines {
            out.push_str(line);
            out.push('\n');
        }
    }
    out.trim_end().to_string()
}

#[inline]
pub fn is_cjk(ch: char) -> bool {
    matches!(ch,
        '\u{3400}'..='\u{4DBF}'
        | '\u{4E00}'..='\u{9FFF}'
        | '\u{F900}'..='\u{FAFF}'
    )
}

/// Returns singable units. Every CJK character is one unit; a run of Latin
/// letters/digits is treated as one unit (one word, one note).
pub fn syllables(text: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut latin = String::new();
    for ch in text.chars() {
        if is_cjk(ch) {
            if !latin.is_empty() {
                out.push(std::mem::take(&mut latin));
            }
            out.push(ch.to_string());
        } else if ch.is_ascii_alphanumeric() {
            latin.push(ch);
        } else if ch == '\'' && !latin.is_empty() {
            latin.push(ch);
        } else if !latin.is_empty() {
            out.push(std::mem::take(&mut latin));
        }
    }
    if !latin.is_empty() {
        out.push(latin);
    }
    out
}

pub fn syllable_count(text: &str) -> usize {
    syllables(text).len()
}

pub fn clean_topic(input: &str) -> String {
    let mut s: String = input
        .trim()
        .trim_matches(|c: char| c.is_whitespace() || "#，。！？、,.!?;；:：\"'“”‘’".contains(c))
        .chars()
        .take(12)
        .collect();
    s = s.replace(['\n', '\r', '\t'], " ");
    let s = s.trim().to_string();
    if s.is_empty() {
        "晚风".to_string()
    } else {
        s
    }
}

pub fn sanitize_filename(input: &str) -> String {
    let mut out = String::new();
    for ch in input.chars() {
        if is_cjk(ch) || ch.is_ascii_alphanumeric() || ch == '-' || ch == '_' {
            out.push(ch);
        } else if ch.is_whitespace() {
            out.push('_');
        }
        if out.chars().count() >= 48 {
            break;
        }
    }
    let trimmed = out.trim_matches('_').to_string();
    if trimmed.is_empty() {
        "song".to_string()
    } else {
        trimmed
    }
}

pub fn now_seed() -> u64 {
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_nanos() as u64)
        .unwrap_or(0x1234_5678_9ABC_DEF0);
    nanos ^ (std::process::id() as u64).rotate_left(32)
}

pub fn truncate_chars(s: &str, max: usize) -> String {
    s.chars().take(max).collect()
}
