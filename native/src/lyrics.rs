use std::collections::HashSet;

use crate::model::{LyricRequest, LyricResult, LyricSection};
use crate::rng::Rng;
use crate::text::{clean_topic, now_seed, render_lyrics, truncate_chars};

#[allow(dead_code)]
struct RhymeBank {
    key: &'static str,
    label: &'static str,
    endings: &'static [&'static str],
    hooks: &'static [&'static str],
}

static RHYMES: &[RhymeBank] = &[
    RhymeBank {
        key: "ang",
        label: "ang 韵",
        endings: &[
            "把回忆点亮",
            "等一道微光",
            "随人海流浪",
            "在风里歌唱",
            "让故事生长",
            "去更远的地方",
            "把心事收藏",
            "看城市的光",
            "等一个天亮",
            "把遗憾原谅",
            "还留在心上",
            "写进旧时光",
            "别来无恙",
            "在人海相望",
            "让眼泪滚烫",
        ],
        hooks: &[
            "如果爱有回响，就让我为你歌唱",
            "就算人海茫茫，也不忘你的模样",
            "让风带我去远方，把心事都点亮",
            "等一场天亮，把昨天轻轻原谅",
            "我们唱过的歌，还在风里回荡",
        ],
    },
    RhymeBank {
        key: "an",
        label: "an / ian 韵",
        endings: &[
            "等你说晚安",
            "把眼泪擦干",
            "让心事靠岸",
            "看星光变淡",
            "把从前看完",
            "在梦里转弯",
            "等一个答案",
            "把孤单习惯",
            "让时间变慢",
            "把遗憾说完",
            "还留在我身边",
            "回不到那一年",
            "隔着人海相看",
            "把故事讲完",
            "在回忆里取暖",
            "等一个春天",
            "还相信永远",
            "在终点前走散",
            "让眼泪学会转弯",
        ],
        hooks: &[
            "如果时间能倒转，回到相遇那一年",
            "就算世界再喧闹，也想陪在你身边",
            "让我再看一眼，你微笑的侧脸",
            "等一句晚安，把黑夜都填满",
            "我们走过的路，最后都变成纪念",
        ],
    },
    RhymeBank {
        key: "i",
        label: "i / ü 韵",
        endings: &[
            "还是会想起你",
            "把回忆写成诗",
            "在风里等你",
            "让故事继续",
            "把心事藏进雨",
            "等一个奇迹",
            "把孤单写成曲",
            "让梦留在原地",
            "在夜里练习",
            "把名字念成秘密",
            "还没学会忘记",
            "把从前锁进抽屉",
            "在人群里找你",
            "让沉默替我解释",
            "把温柔留给自己",
            "等风带来消息",
            "把遗憾写成旋律",
            "在雨里练习呼吸",
            "让眼泪退回眼底",
            "把昨天轻轻收起",
        ],
        hooks: &[
            "如果梦有回音，我一定唱给你听",
            "就算雨下不停，也等一个天晴",
            "把心事写成旋律，让风唱给你听",
            "我在人海里找你，像找一颗流星",
            "那些没说完的话，都藏在歌里",
        ],
    },
    RhymeBank {
        key: "ao",
        label: "ao 韵",
        endings: &[
            "想给你一个拥抱",
            "看你在人海微笑",
            "把烦恼都忘掉",
            "让心跳被听到",
            "等一场人潮",
            "把昨天轻轻放掉",
            "在风里奔跑",
            "让眼泪不再打扰",
            "把梦写在嘴角",
            "等一个破晓",
            "还欠我一个拥抱",
            "在回忆里寻找",
            "让思念无处可逃",
            "把心事说给海潮",
            "在雨里慢慢睡着",
            "让故事有个句号",
            "等星光落在眼角",
            "把未来紧紧抓牢",
            "在人群里闪耀",
        ],
        hooks: &[
            "如果爱能重来，我想给你一个拥抱",
            "就算世界再吵，也听见你的心跳",
            "把烦恼都忘掉，陪你看一场破晓",
            "我在人海里奔跑，等一个微笑",
            "让眼泪停在眼角，把昨天轻轻放掉",
        ],
    },
    RhymeBank {
        key: "ou",
        label: "ou 韵",
        endings: &[
            "陪你走到最后",
            "把温柔握在手",
            "等一个回头",
            "让眼泪往心里流",
            "在风里挥手",
            "把从前酿成酒",
            "等一个深秋",
            "让思念慢慢熟透",
            "在雨里等候",
            "把孤单说出口",
            "还没学会放手",
            "在人群里回头",
            "让故事细水长流",
            "把星光装进眼眸",
            "在梦里陪你走",
            "等一个白昼",
            "把遗憾留在身后",
            "让心跳替你开口",
        ],
        hooks: &[
            "如果风会回头，请替我牵你的手",
            "就算走到最后，也不想放开手",
            "把温柔酿成酒，陪你一醉方休",
            "我在回忆里停留，等一个回眸",
            "让故事细水长流，把遗憾留在身后",
        ],
    },
    RhymeBank {
        key: "ai",
        label: "ai 韵",
        endings: &[
            "等一句告白",
            "把心事摊开",
            "等一个人来",
            "让眼泪落进海",
            "在风里等待",
            "把从前轻轻掩埋",
            "让梦醒过来",
            "在人海里徘徊",
            "把孤单写进口袋",
            "还相信爱",
            "等一场花开",
            "让故事从头来",
            "在雨里发呆",
            "把回忆还给大海",
            "让心跳慢下来",
            "在终点等你来",
            "把未来抱个满怀",
            "让星光落进窗台",
            "把遗憾留在门外",
        ],
        hooks: &[
            "如果爱有色彩，一定是你的裙摆",
            "就算人山人海，我也能认出你来",
            "把心事摊开，等一场花开",
            "我在风里等待，等一个未来",
            "让眼泪落进海，把昨天都掩埋",
        ],
    },
    RhymeBank {
        key: "ing",
        label: "ing 韵",
        endings: &[
            "还在等你的回应",
            "把心事说给星星",
            "在夜里慢慢清醒",
            "让风替我倾听",
            "把回忆调成静音",
            "等一个天明",
            "在梦里与你同行",
            "让故事云淡风轻",
            "把孤单写成风景",
            "等一场流星",
            "还留着你的身影",
            "把思念说给风听",
            "在雨里走走停停",
            "让眼泪学会安静",
            "把从前擦得透明",
            "等一个约定",
            "在人群里清醒",
            "把心事唱给你听",
        ],
        hooks: &[
            "如果梦有声音，一定是你的姓名",
            "就算夜再安静，也听见心跳的回音",
            "把回忆调成静音，等一个天明",
            "我在风里等你，像等一颗流星",
            "让故事云淡风轻，把孤单写成风景",
        ],
    },
    RhymeBank {
        key: "eng",
        label: "eng / ong 韵",
        endings: &[
            "让梦有始有终",
            "在风里等一个梦",
            "把心事交给晚风",
            "等一场重逢",
            "让眼泪不再汹涌",
            "在夜里点亮灯",
            "让回忆慢慢冰冻",
            "在雨里等你相逢",
            "把遗憾留在风中",
            "等一个寒冬",
            "让心跳穿过人丛",
            "在终点为你心动",
            "把故事说给夜空",
            "让思念有始有终",
            "在梦里与你相拥",
        ],
        hooks: &[
            "如果风会做梦，一定吹进你的城",
            "就算夜再冷，也有我为你点灯",
            "把心事交给晚风，等一场重逢",
            "让回忆慢慢解冻，把遗憾留在风中",
            "如果爱有回声，就让它穿过人丛",
        ],
    },
    RhymeBank {
        key: "in",
        label: "in / en 韵",
        endings: &[
            "把心事藏得很深",
            "等一个懂我的人",
            "让时间慢慢变温",
            "在雨里关上心门",
            "把从前留给清晨",
            "等一个眼神",
            "让故事落地生根",
            "在梦里与你相认",
            "把孤单写成剧本",
            "等一个转身",
            "还留着一点天真",
            "在风里等你转身",
            "把回忆埋进年轮",
            "让心跳保持认真",
        ],
        hooks: &[
            "如果时间有痕，一定刻着你的名",
            "就算世界再冷，也有人为你点灯",
            "把心事藏得很深，等一个懂我的人",
            "我在雨里转身，等一个眼神",
            "让故事落地生根，把孤单写成剧本",
        ],
    },
    RhymeBank {
        key: "u",
        label: "u 韵",
        endings: &[
            "陪你走一段路",
            "把心事写进书",
            "在雾里找归途",
            "让眼泪停在原处",
            "等一个拥抱的温度",
            "在雨里停住脚步",
            "把从前还给故土",
            "让思念有了去处",
            "在夜里数着孤独",
            "把故事说给湖",
            "等一个日出",
            "让风替你倾诉",
            "在梦里与你同路",
            "把遗憾写成音符",
            "在人群里迷路",
            "让心跳找到归属",
        ],
        hooks: &[
            "如果梦有归途，一定通向你的路",
            "就算风再刺骨，也不怕一个人住",
            "把心事写成书，等一个人来读",
            "我在人海迷路，等一个日出",
            "让眼泪停在原处，把遗憾还给故土",
        ],
    },
    RhymeBank {
        key: "ei",
        label: "ei 韵",
        endings: &[
            "让梦自由地飞",
            "把眼泪藏进天黑",
            "等一个人来陪",
            "让心事慢慢碎",
            "在风里追",
            "把从前烧成灰",
            "等一句安慰",
            "让故事不再疲惫",
            "在雨里沉醉",
            "把孤单写成美",
            "等一个谁",
            "让思念落进咖啡",
            "在夜里独自面对",
            "把遗憾还给眼泪",
            "让心跳不再后退",
        ],
        hooks: &[
            "如果梦会飞，就让它追着风去追",
            "就算夜再黑，也有星光作陪",
            "把心事揉碎，等一句安慰",
            "我在风里追，等一个谁",
            "让眼泪不再下坠，把从前烧成灰",
        ],
    },
    RhymeBank {
        key: "uo",
        label: "uo / e 韵",
        endings: &[
            "陪你看一场烟火",
            "把心事慢慢说",
            "在风里沉默",
            "让故事重新来过",
            "等一个结果",
            "把孤单写成歌",
            "在雨里走过",
            "让眼泪不再掉落",
            "在梦里停泊",
            "把从前轻轻放过",
            "等一场日落",
            "让思念开出花朵",
            "在人群里闪躲",
            "把遗憾唱成歌",
            "让心跳为你火热",
            "在夜里点亮灯火",
        ],
        hooks: &[
            "如果爱是一首歌，我想陪你轻轻和",
            "就算世界再冷漠，也有我为你亮着",
            "把心事慢慢说，等一个结果",
            "我在雨里走过，等一场日落",
            "让故事重新来过，把遗憾轻轻放过",
        ],
    },
    RhymeBank {
        key: "a",
        label: "a / ia 韵",
        endings: &[
            "陪你去看一场花",
            "把心事说给晚霞",
            "在风里安家",
            "让故事开成夏",
            "等一个回答",
            "把孤单写成画",
            "在雨里出发",
            "让眼泪落成沙",
            "在梦里抵达",
            "把从前轻轻放下",
            "等一个拥抱的刹那",
            "让思念绕过天涯",
            "在夜里煮一壶茶",
            "把遗憾交给风沙",
            "让心跳为你停下",
            "在终点等你回家",
        ],
        hooks: &[
            "如果爱会开花，就让它开满天涯",
            "就算世界再大，也想陪你回家",
            "把心事放下，等一个回答",
            "我在雨里出发，等一场晚霞",
            "让眼泪落成沙，把从前写成画",
        ],
    },
    RhymeBank {
        key: "ie",
        label: "ie / üe 韵",
        endings: &[
            "陪你看一场雪",
            "把心事写进夜",
            "在风里告别",
            "让故事翻开新页",
            "等一个月圆夜",
            "把从前轻轻折叠",
            "在雨里停歇",
            "让眼泪不再倾泻",
            "在梦里与你相约",
            "把孤单写成诗页",
            "等一场花开又谢",
            "让思念越过边界",
            "在人群里道别",
            "让心跳为你热烈",
            "在夜里点亮街",
        ],
        hooks: &[
            "如果梦会下雪，就落在你的世界",
            "就算夜再冷冽，也有我陪你穿越",
            "把心事折叠，等一个月圆夜",
            "我在风里告别，等一场花开又谢",
            "让思念越过边界，把遗憾留给昨夜",
        ],
    },
];

#[derive(Debug, Clone, Copy)]
enum Theme {
    General,
    Night,
    Rain,
    Sea,
    City,
    Summer,
    Love,
    Dream,
    Hometown,
    Travel,
}

const GENERAL_IMAGES: &[&str] = &[
    "风从耳边经过",
    "云把天空压低",
    "时间在墙上慢慢走",
    "旧唱片转了一圈",
    "窗外的灯一盏盏亮",
    "影子被拉得很长",
    "空气里有一点甜",
    "谁把门轻轻带上",
    "树叶在风里翻页",
    "远处的钟敲了三下",
    "阳光落在旧书页",
    "桌上的咖啡凉了",
    "风把窗帘吹成海",
    "脚步声停在门口",
    "天色一点点变蓝",
    "我们都没再说话",
];

const NIGHT_IMAGES: &[&str] = &[
    "凌晨的街没有尽头",
    "月光落进窗台",
    "城市的灯还亮着",
    "霓虹把影子拉长",
    "夜深得像一片海",
    "星星藏进云层",
    "末班车载走人潮",
    "房间安静得发慌",
    "路灯把雨照成金色",
    "钟表走到凌晨三点",
    "天台上的风很凉",
    "月亮停在屋檐",
];

const RAIN_IMAGES: &[&str] = &[
    "车窗外的雨下个不停",
    "雨点敲着旧屋檐",
    "伞下的人走得很慢",
    "潮湿的风穿过巷口",
    "水洼里倒映着灯",
    "雨把城市洗得很轻",
    "雨声盖住了心跳",
    "玻璃上写满你的名字",
    "屋檐下等一场停雨",
    "雨后的天有一点蓝",
];

const SEA_IMAGES: &[&str] = &[
    "海风绕过旧站台",
    "浪花把脚印抹平",
    "潮水退了又回来",
    "远处的灯塔亮着",
    "海面像一块蓝玻璃",
    "风从海那边吹来",
    "贝壳里藏着夏天",
    "渔船慢慢驶向天边",
    "沙滩上的字被浪带走",
    "海鸥掠过白色浪尖",
];

const CITY_IMAGES: &[&str] = &[
    "地铁穿过整座城市",
    "人群散去的站台",
    "写字楼的灯还亮着",
    "街角的咖啡凉了",
    "车流像一条发光的河",
    "天桥上的风很大",
    "便利店亮着暖黄的灯",
    "公交车晃过旧街区",
    "电梯停在无人楼层",
    "城市的雨下得很急",
];

const SUMMER_IMAGES: &[&str] = &[
    "蝉鸣把夏天拉长",
    "操场边的风很轻",
    "毕业照里的我们",
    "汽水冒着透明的泡",
    "白衬衫被风吹起",
    "单车穿过梧桐树影",
    "午后的阳光很晃眼",
    "教室后排的座位空了",
    "冰镇西瓜甜得发亮",
    "晚风吹过旧球场",
];

const LOVE_IMAGES: &[&str] = &[
    "你留下的那件外套",
    "聊天记录停在昨天",
    "我们走过的路口",
    "合照背后的日期",
    "你爱听的那首歌",
    "没有你的房间很安静",
    "你笑起来的侧脸",
    "我们一起看过的海",
    "你写在纸上的名字",
    "最后一次说晚安",
];

const DREAM_IMAGES: &[&str] = &[
    "银河落在屋顶",
    "梦把夜染成蓝色",
    "月亮停在窗边",
    "云朵像柔软的岛",
    "星星在耳边说话",
    "风把故事吹得很远",
    "梦境开出一片花",
    "时间在梦里变慢",
    "我们飞过整座城市",
    "晨光把梦轻轻叫醒",
];

const HOMETOWN_IMAGES: &[&str] = &[
    "火车开过金色的田",
    "故乡的云很低",
    "站台上的风很凉",
    "远方的灯一盏盏亮",
    "行李箱装满了夏天",
    "回家的路很长",
    "老屋门口的槐树",
    "母亲在灯下等我",
];

const TRAVEL_IMAGES: &[&str] = &[
    "列车穿过长长隧道",
    "公路伸向没有尽头的远方",
    "背包里装着旧地图",
    "陌生城市的清晨",
    "风从山谷里吹来",
    "沿途的灯一盏盏亮",
    "我们在路上唱歌",
    "日落把天空烧成橘色",
];

fn detect_theme(text: &str) -> Theme {
    let has = |words: &[&str]| words.iter().any(|w| text.contains(w));
    if has(&["雨", "伞", "潮湿", "屋檐"]) {
        Theme::Rain
    } else if has(&["海", "浪", "潮", "岛", "沙滩"]) {
        Theme::Sea
    } else if has(&["城市", "街", "地铁", "霓虹", "写字楼", "站台"]) {
        Theme::City
    } else if has(&["夏", "蝉", "毕业", "青春", "校园", "操场"]) {
        Theme::Summer
    } else if has(&["故乡", "家乡", "车站", "回家", "老屋"]) {
        Theme::Hometown
    } else if has(&["旅行", "列车", "公路", "远方", "背包"]) {
        Theme::Travel
    } else if has(&["爱", "恋", "分手", "拥抱", "你", "她", "他", "心动"]) {
        Theme::Love
    } else if has(&["梦", "星", "月", "银河", "云"]) {
        Theme::Dream
    } else if has(&["夜", "晚", "凌晨", "灯"]) {
        Theme::Night
    } else {
        Theme::General
    }
}

fn images_for(theme: Theme) -> Vec<&'static str> {
    let extra: &[&str] = match theme {
        Theme::General => &[],
        Theme::Night => NIGHT_IMAGES,
        Theme::Rain => RAIN_IMAGES,
        Theme::Sea => SEA_IMAGES,
        Theme::City => CITY_IMAGES,
        Theme::Summer => SUMMER_IMAGES,
        Theme::Love => LOVE_IMAGES,
        Theme::Dream => DREAM_IMAGES,
        Theme::Hometown => HOMETOWN_IMAGES,
        Theme::Travel => TRAVEL_IMAGES,
    };
    let mut out: Vec<&'static str> = GENERAL_IMAGES.to_vec();
    for img in extra {
        if !out.contains(img) {
            out.push(img);
        }
    }
    out
}

fn make_title(rng: &mut Rng, topic: &str, mood: &str, provided: &str) -> String {
    let p = provided.trim();
    if !p.is_empty() {
        return truncate_chars(p, 20);
    }
    let templates: &[&str] = if mood.contains("伤") || mood.contains("孤独") {
        &[
            "把{t}留在昨天",
            "{t}没有回音",
            "再见，{t}",
            "{t}里的旧时光",
            "写给{t}的最后一封信",
            "风经过{t}",
        ]
    } else if mood.contains("梦") || mood.contains("温柔") {
        &[
            "{t}入梦",
            "月光落在{t}",
            "风经过{t}",
            "{t}与晚风",
            "{t}里的光",
            "在{t}等你",
        ]
    } else if mood.contains("热烈") || mood.contains("治愈") {
        &[
            "{t}晴",
            "把{t}唱给你",
            "{t}的夏天",
            "向{t}奔跑",
            "{t}会开花",
            "关于{t}的歌",
        ]
    } else {
        &[
            "{t}未央",
            "风经过{t}",
            "把{t}唱给你",
            "{t}里的光",
            "关于{t}的梦",
            "{t}与晚风",
            "在{t}等你",
            "{t}的夏天",
            "写给{t}的歌",
            "月光落在{t}",
        ]
    };
    let t = templates[rng.range(templates.len())].replace("{t}", topic);
    truncate_chars(&t, 20)
}

fn custom_image(rng: &mut Rng, topic: &str, keywords: &[String]) -> Option<String> {
    let mut pool: Vec<String> = Vec::new();
    for kw in keywords.iter().take(6) {
        let kw = truncate_chars(kw.trim(), 6);
        if kw.is_empty() {
            continue;
        }
        pool.push(format!("{}落在窗台", kw));
        pool.push(format!("关于{}的从前", kw));
        pool.push(format!("{}吹过耳边", kw));
        pool.push(format!("我把{}写进歌里", kw));
        pool.push(format!("那些{}的夜晚", kw));
    }
    pool.push(format!("关于{}的从前", topic));
    pool.push(format!("{}的夜", topic));
    pool.push(format!("那些{}的日子", topic));
    pool.push(format!("风吹过{}", topic));
    pool.push(format!("我把{}写进歌里", topic));
    if pool.is_empty() {
        None
    } else {
        Some(pool[rng.range(pool.len())].clone())
    }
}

fn pick_unused<'a>(
    rng: &mut Rng,
    values: &'a [&'a str],
    used: &HashSet<String>,
) -> Option<&'a str> {
    if values.is_empty() {
        return None;
    }
    let start = rng.range(values.len());
    for offset in 0..values.len() {
        let v = values[(start + offset) % values.len()];
        if !used.contains(v) {
            return Some(v);
        }
    }
    Some(values[start])
}

fn make_line(
    rng: &mut Rng,
    bank: &RhymeBank,
    images: &[&'static str],
    topic: &str,
    keywords: &[String],
    used_lines: &mut HashSet<String>,
    used_images: &mut HashSet<String>,
    used_endings: &mut HashSet<String>,
    chorus: bool,
) -> String {
    if chorus && rng.chance(0.55) {
        if let Some(hook) = pick_unused(rng, bank.hooks, used_lines) {
            let hook = hook.to_string();
            if hook.chars().count() <= 36 && used_lines.insert(hook.clone()) {
                return hook;
            }
        }
    }

    for _ in 0..90 {
        let image = if rng.chance(0.32) {
            custom_image(rng, topic, keywords).unwrap_or_else(|| {
                (*rng.pick(images)).to_string()
            })
        } else {
            pick_unused(rng, images, used_images)
                .unwrap_or_else(|| rng.pick(images))
                .to_string()
        };
        let ending = pick_unused(rng, bank.endings, used_endings)
            .unwrap_or_else(|| rng.pick(bank.endings))
            .to_string();

        let line = match rng.range(8) {
            0 => format!("{}，{}", image, ending),
            1 => format!("当{}，{}", image, ending),
            2 => format!("在{}，{}", image, ending),
            3 => format!("让{}，{}", image, ending),
            4 => format!("如果{}，{}", image, ending),
            5 => format!("{}的时候，{}", image, ending),
            6 => format!("{}，{}", image, ending),
            _ => format!("等{}，{}", image, ending),
        };
        let line = line.replace("，，", "，").replace("  ", " ");
        let n = line.chars().count();
        if n >= 8 && n <= 34 && used_lines.insert(line.clone()) {
            used_images.insert(image);
            used_endings.insert(ending);
            return line;
        }
    }

    // Deterministic fallback that is still a complete, singable line.
    let image = images[rng.range(images.len())];
    let ending = bank.endings[rng.range(bank.endings.len())];
    let line = format!("{}，{}", image, ending);
    used_lines.insert(line.clone());
    line
}

#[allow(clippy::too_many_arguments)]
fn build_section(
    rng: &mut Rng,
    banks: [&RhymeBank; 2],
    images: &[&'static str],
    topic: &str,
    keywords: &[String],
    count: usize,
    scheme: &[usize],
    chorus: bool,
    used_lines: &mut HashSet<String>,
    used_images: &mut HashSet<String>,
    used_endings: &mut HashSet<String>,
) -> Vec<String> {
    let mut lines = Vec::with_capacity(count);
    for i in 0..count {
        let bank = banks[scheme[i % scheme.len()] % 2];
        let line = make_line(
            rng,
            bank,
            images,
            topic,
            keywords,
            used_lines,
            used_images,
            used_endings,
            chorus,
        );
        lines.push(line);
    }
    lines
}

pub fn generate(req: &LyricRequest) -> Result<LyricResult, String> {
    let seed = if req.seed == 0 { now_seed() } else { req.seed };
    let mut rng = Rng::new(seed ^ 0x5DEE_CE66_D1CE_4E5B);

    let topic = clean_topic(&req.topic);
    let mood = if req.mood.trim().is_empty() {
        "温柔".to_string()
    } else {
        req.mood.trim().to_string()
    };
    let style = if req.style.trim().is_empty() {
        "流行".to_string()
    } else {
        req.style.trim().to_string()
    };
    let mut keywords: Vec<String> = Vec::new();
    for kw in req.keywords.iter() {
        let k = truncate_chars(kw.trim(), 8);
        if !k.is_empty() && !keywords.contains(&k) {
            keywords.push(k);
        }
    }
    let title = make_title(&mut rng, &topic, &mood, &req.title);

    let blob = format!("{} {} {} {}", topic, mood, style, keywords.join(" "));
    let theme = detect_theme(&blob);
    let images = images_for(theme);

    let idx = rng.range(RHYMES.len());
    let mut idx2 = (idx + 3 + rng.range(RHYMES.len() - 1)) % RHYMES.len();
    if idx2 == idx {
        idx2 = (idx2 + 1) % RHYMES.len();
    }
    let primary = &RHYMES[idx];
    let secondary = &RHYMES[idx2];
    let banks = [primary, secondary];

    let mut used_lines: HashSet<String> = HashSet::new();
    let mut used_images: HashSet<String> = HashSet::new();
    let mut used_endings: HashSet<String> = HashSet::new();

    let verse_scheme: &[usize] = if rng.chance(0.5) {
        &[0, 0, 1, 1]
    } else {
        &[0, 1, 0, 1]
    };
    let verse1 = build_section(
        &mut rng,
        banks,
        &images,
        &topic,
        &keywords,
        4,
        verse_scheme,
        false,
        &mut used_lines,
        &mut used_images,
        &mut used_endings,
    );
    let pre = build_section(
        &mut rng,
        banks,
        &images,
        &topic,
        &keywords,
        2,
        &[1, 1],
        false,
        &mut used_lines,
        &mut used_images,
        &mut used_endings,
    );
    let mut chorus = build_section(
        &mut rng,
        banks,
        &images,
        &topic,
        &keywords,
        4,
        &[0, 0, 1, 1],
        true,
        &mut used_lines,
        &mut used_images,
        &mut used_endings,
    );

    // Make sure the hook names the subject of the song at least once.
    if !chorus.iter().any(|l| l.contains(&topic)) {
        let ending = pick_unused(&mut rng, primary.endings, &used_endings)
            .unwrap_or_else(|| rng.pick(primary.endings));
        let title_line = format!("这首写给{}的歌，{}", topic, ending);
        if title_line.chars().count() <= 34 {
            if let Some(last) = chorus.last_mut() {
                used_lines.remove(last);
                *last = title_line.clone();
                used_lines.insert(title_line);
            }
        }
    }

    let verse2 = build_section(
        &mut rng,
        banks,
        &images,
        &topic,
        &keywords,
        4,
        &[1, 1, 0, 0],
        false,
        &mut used_lines,
        &mut used_images,
        &mut used_endings,
    );
    let bridge = build_section(
        &mut rng,
        banks,
        &images,
        &topic,
        &keywords,
        2,
        &[0, 0],
        false,
        &mut used_lines,
        &mut used_images,
        &mut used_endings,
    );
    let outro = build_section(
        &mut rng,
        banks,
        &images,
        &topic,
        &keywords,
        2,
        &[1, 1],
        false,
        &mut used_lines,
        &mut used_images,
        &mut used_endings,
    );

    let mut sections: Vec<(String, Vec<String>)> = Vec::new();
    sections.push(("主歌".to_string(), verse1));
    sections.push(("预副歌".to_string(), pre));
    sections.push(("副歌".to_string(), chorus.clone()));
    sections.push(("主歌".to_string(), verse2));
    sections.push(("副歌".to_string(), chorus));
    sections.push(("桥段".to_string(), bridge));
    sections.push(("尾声".to_string(), outro));

    let full_text = render_lyrics(&sections);
    let result_sections = sections
        .into_iter()
        .map(|(name, lines)| {
            let kind = crate::text::classify_section(&name).key().to_string();
            LyricSection { name, kind, lines }
        })
        .collect();

    Ok(LyricResult {
        title,
        sections: result_sections,
        full_text,
        rhyme: format!("{} + {}", primary.label, secondary.label),
        seed,
        engine: "shenglan-local-lyric-v1".to_string(),
    })
}
