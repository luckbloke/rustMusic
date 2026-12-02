//! 拼音音素化：汉字/标点/字母 → 音素序列 → 符号 id。
//!
//! 中文歌声模型（vits_chinese、so-vits-svc 中文版等）的文本前端约定基本一致：
//! 每个字的读音拆成「声母 + 韵母 + 声调」，再查一张符号表得到 id。
//! 本模块只做这件事，符号表可由 `model.json` 的 `symbols` 覆盖，因此能对接不同导出。

use std::collections::HashMap;
use std::sync::OnceLock;

use crate::pinyin_table::{FINALS, INITIALS, PINYIN_GROUPS};

fn index() -> &'static HashMap<char, &'static str> {
    static IDX: OnceLock<HashMap<char, &'static str>> = OnceLock::new();
    IDX.get_or_init(|| {
        let mut map = HashMap::with_capacity(22_000);
        for (py, chars) in PINYIN_GROUPS {
            for c in chars.chars() {
                map.entry(c).or_insert(*py);
            }
        }
        map
    })
}

/// 内置符号表。顺序固定：补齐符 → 声母 → 韵母 → 声调 → 其他。
pub fn default_symbols() -> Vec<String> {
    let mut out: Vec<String> = Vec::with_capacity(96);
    for s in ["_pad", "_eos", "_sp", "_unk", ",", ".", "?", "!", "-", "'"] {
        out.push(s.to_string());
    }
    for i in INITIALS {
        out.push((*i).to_string());
    }
    for f in FINALS {
        if !f.is_empty() {
            out.push((*f).to_string());
        }
    }
    for t in 1..=5 {
        out.push(t.to_string());
    }
    for c in 'a'..='z' {
        let s = c.to_string();
        if !out.contains(&s) {
            out.push(s);
        }
    }
    for d in '0'..='9' {
        let s = d.to_string();
        if !out.contains(&s) {
            out.push(s);
        }
    }
    out
}

/// 把一个拼音音节拆成音素：`["zh", "ong", "1"]`。
pub fn syllable_phonemes(pinyin: &str) -> Vec<String> {
    let pinyin = pinyin.trim();
    if pinyin.is_empty() {
        return Vec::new();
    }
    let (base, tone) = match pinyin.chars().last() {
        Some(c) if c.is_ascii_digit() => {
            let tone = c.to_digit(10).unwrap_or(5) as u8;
            (&pinyin[..pinyin.len() - 1], tone)
        }
        _ => (pinyin, 5),
    };
    let mut out = Vec::with_capacity(3);
    let mut rest = base;
    for ini in INITIALS {
        if rest.starts_with(ini) {
            out.push((*ini).to_string());
            rest = &rest[ini.len()..];
            break;
        }
    }
    if !rest.is_empty() {
        out.push(rest.to_string());
    }
    out.push(tone.to_string());
    out
}

fn punct_symbol(c: char) -> Option<&'static str> {
    Some(match c {
        '，' | '、' | '；' | '：' | ',' | ';' | ':' => ",",
        '。' | '．' | '.' => ".",
        '？' | '?' => "?",
        '！' | '!' => "!",
        '—' | '–' | '~' | '～' | '-' => "-",
        '“' | '”' | '‘' | '’' | '"' | '\'' | '「' | '」' | '《' | '》' => "'",
        _ => return None,
    })
}

fn lookup_pinyin(c: char, overrides: &HashMap<String, String>) -> Option<String> {
    if let Some(v) = overrides.get(&c.to_string()) {
        let v = v.trim();
        if !v.is_empty() {
            return Some(normalize_pinyin(v));
        }
    }
    index().get(&c).map(|s| (*s).to_string())
}

/// 统一拼音写法：ü/ǖ 等转 v，去掉分隔符。
fn normalize_pinyin(raw: &str) -> String {
    let mut out = String::with_capacity(raw.len());
    for c in raw.chars() {
        match c {
            'ü' | 'ǖ' | 'ǘ' | 'ǚ' | 'ǜ' => out.push('v'),
            ' ' | '\t' | '\'' => {}
            _ => out.push(c),
        }
    }
    out.to_lowercase()
}

/// 文本 → 音素序列。汉字按拼音拆解，其余字符按标点/字母/数字处理。
pub fn phonemize_text(text: &str, overrides: &HashMap<String, String>) -> Vec<String> {
    let mut out = Vec::new();
    for c in text.chars() {
        if c.is_whitespace() {
            if out.last().map(|s: &String| s != "_sp").unwrap_or(true) {
                out.push("_sp".to_string());
            }
            continue;
        }
        if let Some(py) = lookup_pinyin(c, overrides) {
            out.extend(syllable_phonemes(&py));
            continue;
        }
        if let Some(p) = punct_symbol(c) {
            out.push(p.to_string());
            continue;
        }
        if c.is_ascii_alphanumeric() {
            out.push(c.to_ascii_lowercase().to_string());
            continue;
        }
        // 未收录的汉字/符号：用 _unk 占位，避免整句话失效。
        if !out.last().map(|s: &String| s == "_unk").unwrap_or(false) {
            out.push("_unk".to_string());
        }
    }
    out
}

/// 音素序列 + 与之一一对应的声调（0 表示非汉字/无调）。
pub struct Stream {
    pub phonemes: Vec<String>,
    pub tones: Vec<i64>,
}

/// 文本 → 音素流（含声调旁路），用于需要独立 `tone` 输入的模型。
pub fn phonemize_stream(text: &str, overrides: &HashMap<String, String>) -> Stream {
    let mut phonemes = Vec::new();
    let mut tones = Vec::new();
    for c in text.chars() {
        if c.is_whitespace() {
            if phonemes.last().map(|s: &String| s != "_sp").unwrap_or(true) {
                phonemes.push("_sp".to_string());
                tones.push(0);
            }
            continue;
        }
        if let Some(py) = lookup_pinyin(c, overrides) {
            let syl = syllable_phonemes(&py);
            let tone = syl
                .last()
                .and_then(|t| t.parse::<i64>().ok())
                .unwrap_or(0);
            for p in syl {
                phonemes.push(p);
                tones.push(tone);
            }
            continue;
        }
        if let Some(p) = punct_symbol(c) {
            phonemes.push(p.to_string());
            tones.push(0);
            continue;
        }
        if c.is_ascii_alphanumeric() {
            phonemes.push(c.to_ascii_lowercase().to_string());
            tones.push(0);
            continue;
        }
        if !phonemes.last().map(|s: &String| s == "_unk").unwrap_or(false) {
            phonemes.push("_unk".to_string());
            tones.push(0);
        }
    }
    Stream { phonemes, tones }
}

/// 音素 → 符号 id。找不到的记为 `_pad`(0)。
pub fn encode_symbols(phonemes: &[String], symbols: &[String]) -> Vec<i64> {
    let mut map: HashMap<&str, i64> = HashMap::with_capacity(symbols.len());
    for (i, s) in symbols.iter().enumerate() {
        map.entry(s.as_str()).or_insert(i as i64);
    }
    phonemes
        .iter()
        .map(|p| *map.get(p.as_str()).unwrap_or(&0))
        .collect()
}

/// 一个音节的拼音（供调试与自检展示）。
pub fn pinyin_of(c: char) -> Option<&'static str> {
    index().get(&c).copied()
}

// ---------------------------------------------------------------------------
// MeloTTS 前端
// ---------------------------------------------------------------------------
//
// MeloTTS 的中文前端与通用拼音模型有两处差异：
// 1. 声调不进符号表，单独走 `tones` 张量；
// 2. 舌尖元音分成三个音素：普通 `i`、zi/ci/si 后的 `i0`、zhi/chi/shi/ri 后的 `i:`，
//    另有 `ng`、`u:`（乌）、`v`（ü）等变体。
// 符号表由音色包里的 tokens.txt 提供，这里只负责把拼音映射到音素名。

/// 舌尖后音（zhi/chi/shi/ri）与舌尖前音（zi/ci/si）的韵母写法。
///
/// 依据模型自带的 `lexicon.txt`：`知 zh ir`、`字 z i0`、`是 sh ir`、`词 c i0`。
fn apical_final(initial: &str) -> Option<&'static str> {
    match initial {
        "zh" | "ch" | "sh" | "r" => Some("ir"),
        "z" | "c" | "s" => Some("i0"),
        _ => None,
    }
}

/// 零声母音节的占位元音：`啊 AA a`、`哦 OO o`、`诶 EE ei`、`二 EE er`。
fn zero_initial_filler(final_: &str) -> &'static str {
    match final_.chars().next().unwrap_or('a') {
        'a' => "AA",
        'o' => "OO",
        'e' => "EE",
        _ => "AA",
    }
}

/// 把 `ni3` 拆成 MeloTTS 的音素序列与声调。
///
/// 规则来自音色包里的 `lexicon.txt`（该文件是模型作者给出的权威发音表）：
/// - 声母 + 韵母，零声母补 `AA`/`OO`/`EE`；
/// - zhi/chi/shi/ri 的韵母写 `ir`，zi/ci/si 写 `i0`；
/// - j/q/x/y 后的 `u/ue/uan/un` 一律写成 `v/ve/van/vn`。
pub fn melo_tokens(pinyin: &str) -> Option<(Vec<String>, i64)> {
    let pinyin = normalize_pinyin(pinyin);
    if pinyin.is_empty() {
        return None;
    }
    let (base, tone) = match pinyin.chars().last() {
        Some(c) if c.is_ascii_digit() => {
            let tone = c.to_digit(10).unwrap_or(5) as i64;
            (pinyin[..pinyin.len() - 1].to_string(), tone)
        }
        _ => (pinyin.clone(), 5),
    };
    let mut initial = String::new();
    let mut rest = base.as_str();
    for ini in INITIALS {
        if rest.starts_with(ini) {
            initial = (*ini).to_string();
            rest = &rest[ini.len()..];
            break;
        }
    }
    if rest.is_empty() {
        return None;
    }
    let mut fin = rest.to_string();
    if fin == "i" {
        if let Some(v) = apical_final(&initial) {
            fin = v.to_string();
        }
    }
    // j/q/x/y 后是 ü 而不是 u。
    if matches!(initial.as_str(), "j" | "q" | "x" | "y") {
        fin = match fin.as_str() {
            "u" => "v".to_string(),
            "ue" => "ve".to_string(),
            "uan" => "van".to_string(),
            "un" => "vn".to_string(),
            other => other.to_string(),
        };
    }
    fin = match fin.as_str() {
        "iou" => "iu".to_string(),
        "uei" => "ui".to_string(),
        "uen" => "un".to_string(),
        other => other.to_string(),
    };
    let mut tokens = Vec::with_capacity(3);
    if initial.is_empty() {
        tokens.push(zero_initial_filler(&fin).to_string());
    } else {
        tokens.push(initial);
    }
    tokens.push(fin);
    Some((tokens, tone))
}

/// 文本 → MeloTTS 音素流（空白音素用 `SP`，标点用半角符号）。
pub fn melo_stream(text: &str, overrides: &HashMap<String, String>) -> Stream {
    let mut phonemes = Vec::new();
    let mut tones = Vec::new();
    let push = |p: &str, t: i64, list: &mut Vec<String>, tl: &mut Vec<i64>| {
        list.push(p.to_string());
        tl.push(t);
    };
    for c in text.chars() {
        if c.is_whitespace() {
            if phonemes.last().map(|s: &String| s != "SP").unwrap_or(true) {
                push("SP", 0, &mut phonemes, &mut tones);
            }
            continue;
        }
        if let Some(py) = lookup_pinyin(c, overrides) {
            if let Some((tokens, tone)) = melo_tokens(&py) {
                for t in tokens {
                    push(&t, tone, &mut phonemes, &mut tones);
                }
                continue;
            }
        }
        if let Some(p) = punct_symbol(c) {
            push(p, 0, &mut phonemes, &mut tones);
            continue;
        }
        if c.is_ascii_alphanumeric() {
            let s = c.to_ascii_lowercase().to_string();
            push(&s, 0, &mut phonemes, &mut tones);
            continue;
        }
        if !phonemes.last().map(|s: &String| s == "UNK").unwrap_or(false) {
            push("UNK", 0, &mut phonemes, &mut tones);
        }
    }
    Stream { phonemes, tones }
}


#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn splits_initial_final_tone() {
        assert_eq!(syllable_phonemes("zhong1"), vec!["zh", "ong", "1"]);
        assert_eq!(syllable_phonemes("ai4"), vec!["ai", "4"]);
        assert_eq!(syllable_phonemes("lv3"), vec!["l", "v", "3"]);
        assert_eq!(syllable_phonemes("er2"), vec!["er", "2"]);
    }

    #[test]
    fn hanzi_to_phonemes_for_lyric_line() {
        let ov = HashMap::new();
        let p = phonemize_text("你好世界", &ov);
        assert_eq!(p, vec!["n", "i", "3", "h", "ao", "3", "sh", "i", "4", "j", "ie", "4"]);
    }

    #[test]
    fn punctuation_and_space_are_symbolized() {
        let ov = HashMap::new();
        let p = phonemize_text("啊，好", &ov);
        assert!(p.contains(&",".to_string()));
    }

    #[test]
    fn symbols_encode_roundtrip() {
        let symbols = default_symbols();
        let phonemes = vec!["n".to_string(), "i".to_string(), "3".to_string()];
        let ids = encode_symbols(&phonemes, &symbols);
        assert_eq!(ids.len(), 3);
        assert!(ids.iter().all(|i| *i > 0));
        // 未知音素落到 _pad
        let ids2 = encode_symbols(&["zzz".to_string()], &symbols);
        assert_eq!(ids2, vec![0]);
    }

    #[test]
    fn overrides_take_precedence() {
        let mut ov = HashMap::new();
        ov.insert("长".to_string(), "chang2".to_string());
        let p = phonemize_text("长", &ov);
        assert_eq!(p, vec!["ch", "ang", "2"]);
    }

    // --- MeloTTS 前端：期望值与模型自带 lexicon.txt 完全一致 ---

    fn melo_of(ch: &str) -> Vec<String> {
        melo_stream(ch, &HashMap::new()).phonemes
    }

    #[test]
    fn melo_matches_lexicon_initials_and_finals() {
        // 你 n i 3 3 / 好 h ao 3 3
        assert_eq!(melo_of("你好"), vec!["n", "i", "h", "ao"]);
        // 是 sh ir 4 4 / 知 zh ir 1 1
        assert_eq!(melo_of("是"), vec!["sh", "ir"]);
        assert_eq!(melo_of("知"), vec!["zh", "ir"]);
        // 字 z i0 4 4 / 词 c i0 2 2
        assert_eq!(melo_of("字"), vec!["z", "i0"]);
        assert_eq!(melo_of("词"), vec!["c", "i0"]);
    }

    #[test]
    fn melo_handles_umlaut_and_zero_initial() {
        // 女 n v / 绿 l v / 雨 y v
        assert_eq!(melo_of("女"), vec!["n", "v"]);
        assert_eq!(melo_of("雨"), vec!["y", "v"]);
        // 学 x ve / 略 l ve / 云 y vn / 元 y van
        assert_eq!(melo_of("学"), vec!["x", "ve"]);
        assert_eq!(melo_of("云"), vec!["y", "vn"]);
        assert_eq!(melo_of("元"), vec!["y", "van"]);
        // 零声母补占位元音：啊 AA a / 哦 OO o / 二 EE er / 爱 AA ai
        assert_eq!(melo_of("啊"), vec!["AA", "a"]);
        assert_eq!(melo_of("哦"), vec!["OO", "o"]);
        assert_eq!(melo_of("二"), vec!["EE", "er"]);
        assert_eq!(melo_of("爱"), vec!["AA", "ai"]);
        // 声母齐备时不补：乌 w u / 温 w en / 用 y ong
        assert_eq!(melo_of("乌"), vec!["w", "u"]);
        assert_eq!(melo_of("温"), vec!["w", "en"]);
        assert_eq!(melo_of("用"), vec!["y", "ong"]);
    }

    #[test]
    fn melo_tones_follow_syllable() {
        let s = melo_stream("你好", &HashMap::new());
        assert_eq!(s.tones, vec![3, 3, 3, 3]);
        let s2 = melo_stream("是字", &HashMap::new());
        assert_eq!(s2.tones, vec![4, 4, 4, 4]);
    }

    #[test]
    fn melo_symbols_exist_in_melo_token_set() {
        // 与 tts_model/tokens.txt 对照：这些音素必须都在符号表里，否则会被编码成空白。
        let known = [
            "AA", "EE", "OO", "a", "ai", "an", "ang", "ao", "e", "ei", "en", "eng", "er", "i",
            "i0", "ir", "ia", "ian", "iang", "iao", "ie", "in", "ing", "iong", "iu", "o", "ong",
            "ou", "u", "ua", "uai", "uan", "uang", "ui", "un", "uo", "v", "van", "ve", "vn",
            "b", "c", "ch", "d", "f", "g", "h", "j", "k", "l", "m", "n", "p", "q", "r", "s",
            "sh", "t", "w", "x", "y", "z", "zh",
        ];
        for ch in [
            "啊", "哦", "诶", "欧", "安", "昂", "恩", "二", "你", "好", "是", "知", "字", "词",
            "女", "绿", "雨", "学", "略", "云", "元", "乌", "温", "用", "六", "水", "论", "居",
        ] {
            for p in melo_of(ch) {
                assert!(known.contains(&p.as_str()), "{ch} → 未收录音素 {p}");
            }
        }
    }
}
