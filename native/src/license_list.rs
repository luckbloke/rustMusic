//! 可更新的权重授权清单。
//!
//! 授权白名单以前是 `voice.rs` 里的硬编码数组，版本一升级就得重新发版。
//! 现在改成一份清单文件：内置一份默认值，用户/发行方可以把
//! `<voice_models>/license_list.json` 换成更新的版本（应用里可从远端拉取），
//! 引擎优先用文件里的规则，文件不存在或解析失败时退回内置表。
//!
//! 匹配规则：把授权字符串小写化后，先精确匹配别名；否则取「被包含的最长
//! 别名」——这样 `lgpl-3.0` 不会被 `gpl-3.0` 抢先匹配。

use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};

/// 清单文件名（放在 `voice_models/` 根目录）。
pub const FILE_NAME: &str = "license_list.json";

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct LicenseEntry {
    /// 规范化 id，如 `mit`、`cc-by-nc-4.0`。
    pub id: String,
    /// 展示名。
    #[serde(default)]
    pub label: String,
    /// 是否允许商业使用。
    #[serde(default)]
    pub allows_commercial: bool,
    #[serde(default)]
    pub url: String,
    /// 匹配用别名（小写）。为空时用 `id`。
    #[serde(default)]
    pub aliases: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct LicenseList {
    pub version: u32,
    #[serde(default)]
    pub updated: String,
    #[serde(default)]
    pub source: String,
    pub entries: Vec<LicenseEntry>,
    /// 是否来自外部文件（只读，序列化给前端用）。
    #[serde(default)]
    pub from_file: bool,
    #[serde(default)]
    pub path: String,
}

impl Default for LicenseList {
    fn default() -> Self {
        Self::builtin()
    }
}

impl LicenseList {
    /// 内置默认清单（等价于旧版硬编码白名单，多了几个常见写法）。
    pub fn builtin() -> Self {
        let e = |id: &str, label: &str, commercial: bool, url: &str, aliases: &[&str]| LicenseEntry {
            id: id.to_string(),
            label: label.to_string(),
            allows_commercial: commercial,
            url: url.to_string(),
            aliases: aliases.iter().map(|s| s.to_string()).collect(),
        };
        Self {
            version: 1,
            updated: "2026-12-01".to_string(),
            source: "builtin".to_string(),
            from_file: false,
            path: String::new(),
            entries: vec![
                e("mit", "MIT", true, "https://spdx.org/licenses/MIT.html", &["mit", "mit license", "expat"]),
                e(
                    "apache-2.0",
                    "Apache-2.0",
                    true,
                    "https://spdx.org/licenses/Apache-2.0.html",
                    &["apache-2.0", "apache 2.0", "apache2", "apache license 2.0"],
                ),
                e("bsd-3-clause", "BSD-3-Clause", true, "https://spdx.org/licenses/BSD-3-Clause.html", &["bsd-3-clause", "bsd 3-clause", "bsd"]),
                e("bsd-2-clause", "BSD-2-Clause", true, "https://spdx.org/licenses/BSD-2-Clause.html", &["bsd-2-clause"]),
                e("cc0-1.0", "CC0-1.0", true, "https://creativecommons.org/publicdomain/zero/1.0/", &["cc0-1.0", "cc0"]),
                e("unlicense", "Unlicense", true, "https://unlicense.org/", &["unlicense", "the unlicense"]),
                e("mpl-2.0", "MPL-2.0", true, "https://spdx.org/licenses/MPL-2.0.html", &["mpl-2.0"]),
                e("lgpl-3.0", "LGPL-3.0", true, "https://spdx.org/licenses/LGPL-3.0.html", &["lgpl-3.0", "lgpl 3.0"]),
                e("gpl-3.0", "GPL-3.0", true, "https://spdx.org/licenses/GPL-3.0.html", &["gpl-3.0", "gpl 3.0"]),
                e("cc-by-4.0", "CC-BY-4.0", true, "https://creativecommons.org/licenses/by/4.0/", &["cc-by-4.0", "cc by 4.0"]),
                e(
                    "cc-by-sa-4.0",
                    "CC-BY-SA-4.0",
                    true,
                    "https://creativecommons.org/licenses/by-sa/4.0/",
                    &["cc-by-sa-4.0", "cc by-sa 4.0"],
                ),
                e(
                    "cc-by-nc-4.0",
                    "CC-BY-NC-4.0（禁止商用）",
                    false,
                    "https://creativecommons.org/licenses/by-nc/4.0/",
                    &["cc-by-nc-4.0", "cc by-nc 4.0"],
                ),
                e(
                    "cc-by-nc-sa-4.0",
                    "CC-BY-NC-SA-4.0（禁止商用）",
                    false,
                    "https://creativecommons.org/licenses/by-nc-sa/4.0/",
                    &["cc-by-nc-sa-4.0", "cc by-nc-sa 4.0"],
                ),
            ],
        }
    }

    /// 读取 `dir/license_list.json`；不存在或损坏时返回内置清单。
    pub fn load(dir: &Path) -> Self {
        let path = if dir.file_name().map(|n| n == FILE_NAME).unwrap_or(false) {
            dir.to_path_buf()
        } else {
            dir.join(FILE_NAME)
        };
        Self::load_path(&path)
    }

    /// 音色包目录 → 先看包内，再看上级 `voice_models/`。
    pub fn for_pack(pack_dir: &Path) -> Self {
        let in_pack = pack_dir.join(FILE_NAME);
        if in_pack.is_file() {
            return Self::load_path(&in_pack);
        }
        if let Some(parent) = pack_dir.parent() {
            let in_root = parent.join(FILE_NAME);
            if in_root.is_file() {
                return Self::load_path(&in_root);
            }
        }
        Self::builtin()
    }

    fn load_path(path: &PathBuf) -> Self {
        let Ok(raw) = std::fs::read_to_string(path) else {
            return Self::builtin();
        };
        match serde_json::from_str::<LicenseList>(&raw) {
            Ok(mut list) => {
                if list.entries.is_empty() {
                    return Self::builtin();
                }
                list.from_file = true;
                list.path = path.to_string_lossy().to_string();
                if list.source.is_empty() {
                    list.source = "file".to_string();
                }
                list
            }
            Err(_) => Self::builtin(),
        }
    }

    /// 授权字符串 → 是否允许商用（`None` 表示不在清单里，视为未知授权）。
    pub fn allows(&self, license: &str) -> Option<bool> {
        let key = normalize(license);
        if key.is_empty() {
            return None;
        }
        // 1) 精确匹配优先。
        for entry in &self.entries {
            if entry.id == key || aliases_of(entry).any(|a| a == key) {
                return Some(entry.allows_commercial);
            }
        }
        // 2) 包含匹配取最长别名（避免 gpl-3.0 抢走 lgpl-3.0）。
        let mut best: Option<(usize, bool)> = None;
        for entry in &self.entries {
            for alias in aliases_of(entry) {
                if alias.is_empty() || !key.contains(alias) {
                    continue;
                }
                if best.map(|(len, _)| alias.len() > len).unwrap_or(true) {
                    best = Some((alias.len(), entry.allows_commercial));
                }
            }
        }
        best.map(|(_, commercial)| commercial)
    }

    /// 匹配到的条目（用于前端展示 label/url）。
    pub fn find(&self, license: &str) -> Option<&LicenseEntry> {
        let key = normalize(license);
        if key.is_empty() {
            return None;
        }
        self.entries
            .iter()
            .find(|e| e.id == key || aliases_of(e).any(|a| a == key))
            .or_else(|| {
                self.entries.iter().find(|e| {
                    aliases_of(e).any(|alias| !alias.is_empty() && key.contains(alias))
                })
            })
    }
}

fn normalize(license: &str) -> String {
    license.trim().to_lowercase()
}

fn aliases_of(entry: &LicenseEntry) -> impl Iterator<Item = &str> {
    entry.aliases.iter().map(|s| s.as_str()).chain(std::iter::once(entry.id.as_str()))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn builtin_matches_common_licenses() {
        let list = LicenseList::builtin();
        assert_eq!(list.allows("MIT"), Some(true));
        assert_eq!(list.allows("MIT license"), Some(true));
        assert_eq!(list.allows("Apache-2.0"), Some(true));
        assert_eq!(list.allows("CC-BY-NC-4.0"), Some(false));
        assert_eq!(list.allows("WTFPL"), None);
        assert_eq!(list.allows("  "), None);
    }

    #[test]
    fn longest_alias_wins_for_lgpl() {
        let list = LicenseList::builtin();
        // lgpl-3.0 包含 gpl-3.0 子串，必须按更长的 lgpl 命中。
        assert_eq!(list.allows("LGPL-3.0"), Some(true));
        assert!(list.find("LGPL-3.0").map(|e| e.id == "lgpl-3.0").unwrap_or(false));
    }

    #[test]
    fn file_overrides_builtin_and_falls_back() {
        let dir = std::env::temp_dir().join(format!("shenglan-license-{}", std::process::id()));
        let _ = std::fs::create_dir_all(&dir);
        let path = dir.join(FILE_NAME);

        // 自定义清单：把 mit 标成禁止商用。
        let custom = serde_json::json!({
            "version": 7,
            "source": "test",
            "entries": [
                {"id": "mit", "label": "MIT", "allows_commercial": false, "aliases": ["mit"]}
            ]
        });
        std::fs::write(&path, custom.to_string()).unwrap();
        let loaded = LicenseList::load(&dir);
        assert!(loaded.from_file);
        assert_eq!(loaded.version, 7);
        assert_eq!(loaded.allows("MIT"), Some(false));

        // 损坏的清单回退到内置表。
        std::fs::write(&path, "{ not json").unwrap();
        let broken = LicenseList::load(&dir);
        assert!(!broken.from_file);
        assert_eq!(broken.allows("MIT"), Some(true));

        let _ = std::fs::remove_dir_all(&dir);
    }
}
