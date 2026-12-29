mod mixed;
#[cfg(test)]
#[path = "tests/typing.rs"]
mod tests;

// Portable editing rules. Only the dictionary callback belongs to the platform.
const PASTE: u32 = 0x100;
const NEXT: u32 = 0x101;
const PREV: u32 = 0x102;
const ORIGINAL: u32 = 0x103;
const POLL: u32 = 0x104;
const TRANSLATE: u32 = 0x105;
const POLISH: u32 = 0x106;
const DOWN: u32 = 263;
const UP: u32 = 264;
const LIMIT: usize = 280;

#[derive(Default)]
struct Line {
    english: bool,
    cantonese: bool,
    source: String,
    raw: String,
    readings: Vec<String>,
    choices: Vec<String>,
    page: usize,
    highlight: usize,
    pasted: bool,
}
fn single(text: &str) -> bool {
    !text.is_empty()
        && text.chars().count() <= LIMIT
        && !text
            .chars()
            .any(|c| c.is_control() || matches!(c, '\u{2028}' | '\u{2029}'))
}
impl Line {
    fn visible(&self) -> String {
        format!("{}{}", self.source, self.raw)
    }
    fn choose(&mut self, index: Option<usize>) {
        let chosen = index.and_then(|n| self.choices.get(n));
        if chosen.is_some() {
            self.readings.push(self.raw.clone());
        }
        if chosen.is_none() && !self.raw.is_empty() {
            if self.source.ends_with(|c: char| c.is_ascii_alphabetic()) {
                self.source.push(' ');
            }
            self.pasted = true;
        }
        self.source.push_str(chosen.unwrap_or(&self.raw));
        self.raw.clear();
        self.highlight = 0;
        self.page = 0;
        self.choices.clear();
    }
    fn input(
        &mut self,
        key: u32,
        payload: &str,
        mut query: impl FnMut(&str, usize) -> Vec<String>,
    ) -> bool {
        // Long runs of initials expand combinatorially. Retain the entire
        // spelling but do not let lookups stall the application's TSF thread.
        let mut lookup = |raw: &str, page| {
            if raw.len() > 64
                || raw
                    .split(|ch: char| "aeiouvAEIOUV'".contains(ch))
                    .any(|part| part.len() > 8)
            {
                return Vec::new();
            }
            query(&raw.to_ascii_lowercase(), page)
        };
        match key {
            PASTE | TRANSLATE | POLISH => {
                if !single(payload)
                    || self.visible().chars().count() + payload.chars().count() > LIMIT
                {
                    return false;
                }
                self.choose(Some(self.highlight));
                self.source.push_str(payload);
                self.pasted = true;
            }
            8 => {
                if self.raw.pop().is_none() {
                    self.source.pop();
                    self.readings.clear();
                }
                self.highlight = 0;
                self.page = 0;
                self.choices = if self.raw.is_empty() {
                    vec![]
                } else {
                    lookup(&self.raw, 0)
                };
            }
            UP | DOWN => {
                let count = self.choices.len() + 1;
                if count > 0 {
                    self.highlight =
                        (self.highlight + if key == DOWN { 1 } else { count - 1 }) % count;
                }
            }
            NEXT | PREV => {
                let page = if key == NEXT {
                    self.page + 1
                } else {
                    self.page.saturating_sub(1)
                };
                if !self.raw.is_empty() && page <= 99 {
                    let choices = lookup(&self.raw, page);
                    if !choices.is_empty() {
                        self.highlight = 0;
                        self.page = page;
                        self.choices = choices;
                    }
                }
            }
            48 if !self.raw.is_empty() && self.highlight < self.choices.len() => self.choose(None),
            9 | 13 | ORIGINAL => self.choose(None),
            32 if !self.raw.is_empty() => self.choose(Some(self.highlight)),
            49..=53 if !self.raw.is_empty() => {
                let n = (key - 49) as usize;
                if n < self.choices.len() {
                    self.choose(Some(n));
                } else {
                    self.choose(None);
                    self.source.push(char::from_u32(key).unwrap());
                }
            }
            32..=126 => {
                let ch = char::from_u32(key).unwrap();
                if self.visible().encode_utf16().count() >= 1024 {
                    return false;
                }
                if !self.english
                    && (ch.is_ascii_alphabetic() || (ch == '\'' && !self.raw.is_empty()))
                {
                    self.raw.push(ch);
                    if !self.cantonese {
                        if let Some((i, start)) = mixed::split(&self.raw) {
                            let next = self.raw.split_off(i);
                            if start {
                                self.choices = lookup(&self.raw, 0);
                                if self.choices.is_empty() {
                                    self.raw.push_str(&next);
                                } else {
                                    self.choose(Some(0));
                                    self.raw = next;
                                }
                            } else {
                                self.choose(None);
                                self.raw = next;
                            }
                        }
                    }
                    self.highlight = 0;
                    self.page = 0;
                    self.choices = if self.raw.len() <= 64 {
                        lookup(&self.raw, 0)
                    } else {
                        vec![]
                    };
                    if mixed::known(&self.raw) {
                        self.highlight = self.choices.len();
                    }
                } else {
                    self.choose(Some(self.highlight));
                    self.source.push(if self.english {
                        ch
                    } else {
                        match ch {
                            ',' => '，',
                            '.' => '。',
                            '?' => '？',
                            '!' => '！',
                            ':' => '：',
                            ';' => '；',
                            _ => ch,
                        }
                    });
                }
            }
            _ => return false,
        }
        true
    }
}

use dsime::{EngineHandle, Session};
use std::{
    ffi::{c_char, CStr, CString},
    panic::{catch_unwind, AssertUnwindSafe},
    sync::{Arc, Mutex, OnceLock},
    time::Instant,
};
const LANG: [&str; 4] = ["zh-Hans", "zh-Hant", "yue-Hant-HK", "en"];
const SCENES: [&str; 4] = ["daily", "game", "formal", "banter"];
static ENGINE: OnceLock<Option<EngineHandle>> = OnceLock::new();
fn engine() -> Option<&'static EngineHandle> {
    ENGINE.get_or_init(|| EngineHandle::new(None).ok()).as_ref()
}
type Query = extern "C" fn(u32, *const c_char, u32, *mut u8) -> u32;

#[repr(C)]
struct Reply {
    length: u32,
    finished: u32,
    flags: u32,
    text: [u16; 1024],
    panel: [u16; 384],
}
fn put(out: &mut [u16], value: &str) -> usize {
    let mut n = 0;
    for c in value.chars() {
        if n + c.len_utf16() > out.len() {
            break;
        }
        n += c.encode_utf16(&mut out[n..]).len();
    }
    n
}
#[no_mangle]
unsafe extern "C" fn rt_config(
    url: *const c_char,
    model: *const c_char,
    format: *const c_char,
    think: u32,
    key: *const c_char,
) -> bool {
    catch_unwind(|| {
        if [url,model,format,key].iter().any(|p|p.is_null()){return false}
        let get=|p| CStr::from_ptr(p).to_str().unwrap_or_default();
        let Some(handle)=engine() else {return false};
        let cfg=serde_json::json!({"base_url":get(url),"model":get(model),"api_format":get(format),"reasoning":think!=0,"timeout_ms":if think!=0 {60000}else{15000}});
        if handle.engine().set_config_json(&cfg.to_string()).is_err(){return false}
        handle.engine().set_api_key(get(key));
        true
    }).unwrap_or(false)
}
type Answer = Arc<Mutex<Option<Result<String, i32>>>>;
struct Editor {
    line: Line,
    from: usize,
    to: usize,
    scene: usize,
    cloud: bool,
    polish: bool,
    local_paused: bool,
    session: Option<Session>,
    pending: Option<Answer>,
    translated: Option<String>,
    error: Option<i32>,
    selected: Instant,
    query: Query,
}
impl Editor {
    fn reset_request(&mut self) {
        self.pending = None;
        self.translated = None;
        self.error = None;
        if let Some(s) = &self.session {
            s.reset()
        }
    }
    fn accept(&mut self, result: Result<String, i32>) {
        match result {
            Ok(pair) => match pair.split_once('\n') {
                Some((_, t))
                    if !t.trim().is_empty()
                        && !t.contains(['\n', '\r'])
                        && t.encode_utf16().count() <= 1024 =>
                {
                    self.translated = Some(t.to_owned());
                    self.error = None;
                }
                _ => self.error = Some(3),
            },
            Err(e) => self.error = Some(e),
        }
    }
    fn start(&mut self, again: bool) {
        if self.pending.is_some() {
            return;
        }
        let Some(s) = &self.session else {
            self.error = Some(5);
            return;
        };
        if !again {
            let ok = if self.polish {
                s.set_polish_source(&self.line.source)
            } else {
                s.set_source(&self.line.source, &self.line.readings.join(" "))
            };
            if !ok {
                self.error = Some(5);
                return;
            }
        }
        self.error = None;
        let answer = Answer::default();
        let worker = answer.clone();
        let done = move |status: i32, text: String| {
            if let Ok(mut slot) = worker.lock() {
                *slot = Some(if status == 0 { Ok(text) } else { Err(status) })
            }
        };
        let id = if again {
            s.regenerate(|_, _| {}, move |r| done(r.status, r.text))
        } else {
            s.convert(move |r| done(r.status, r.text))
        };
        if id != 0 {
            self.pending = Some(answer);
        } else {
            self.error = Some(5);
        }
    }
    fn step(&mut self, key: u32, extra: &str, r: &mut Reply) -> bool {
        let mut finish = false;
        let mut unchanged = false;
        let mut message = String::new();
        let direct = self.from == self.to && !self.polish;
        let local = self.from < 2 && self.to < 2 && !direct && !self.polish && key != POLISH;
        let mut ready = self.cloud && !direct && !local;
        let chinese_space = key == 32
            && !self.line.english
            && self.line.raw.is_empty()
            && !self.line.pasted
            && !self.line.source.chars().any(|c| c.is_ascii_alphanumeric())
            && (local || ready);
        let key = if chinese_space { 13 } else { key };
        let restore_local =
            local && !self.local_paused && self.line.raw.is_empty() && matches!(key, 27 | 8);
        if key != POLL {
            self.local_paused = restore_local;
        }
        if restore_local {
            self.line.pasted = true;
        } else if key == POLL {
            unchanged = true;
            if let Some(slot) = self.pending.clone() {
                let answer = slot.lock().ok().and_then(|mut v| v.take());
                if let Some(a) = answer {
                    self.pending = None;
                    self.accept(a);
                    unchanged = false;
                }
            } else if ready
                && self.line.raw.is_empty()
                && self.translated.is_none()
                && !self.line.pasted
                && self.error.is_none()
                && self.selected.elapsed().as_millis() >= 500
            {
                self.start(false);
            }
        } else if key == ORIGINAL || key == 27 || (key == 8 && self.translated.is_some()) {
            if matches!(key, 27 | 8)
                && (self.pending.is_some() || self.translated.is_some() || self.error.is_some())
            {
                self.reset_request();
                self.line.pasted = true;
            } else {
                self.reset_request();
                if key == 27 {
                    self.line.raw.clear();
                    self.line.choices.clear();
                    if self.line.source.is_empty() {
                        finish = true;
                    } else {
                        self.line.pasted = true;
                        finish = true;
                    }
                } else {
                    self.line.choose(None);
                    finish = true;
                }
            }
        } else if key == 13 {
            if self.pending.is_some() {
                unchanged = true;
            } else if self.translated.is_some() {
                finish = true;
            } else {
                self.line.choose(Some(self.line.highlight));
                if ready {
                    self.start(false)
                } else {
                    finish = true;
                }
            }
        } else if matches!(key, NEXT | PREV) && self.translated.is_some() {
            if self.pending.is_none() {
                if let Some(cached) = self
                    .session
                    .as_ref()
                    .and_then(|s| s.cached_candidate(if key == NEXT { 1 } else { -1 }))
                {
                    self.accept(Ok(cached));
                } else if key == NEXT {
                    self.start(true);
                }
            }
        } else {
            let query = self.query;
            let from = self.from as u32;
            if matches!(key, TRANSLATE | POLISH)
                && ((!self.cloud && !local) || (key == TRANSLATE && direct))
            {
                return false;
            }
            if !self.line.input(key, extra, |letters, page| {
                let Ok(raw) = CString::new(letters) else {
                    return vec![];
                };
                let mut choices = [[0u8; 256]; 5];
                let n = query(from, raw.as_ptr(), page as u32, choices[0].as_mut_ptr());
                choices
                    .iter()
                    .take(n.min(5) as usize)
                    .map(|row| {
                        String::from_utf8_lossy(
                            &row[..row.iter().position(|v| *v == 0).unwrap_or(row.len())],
                        )
                        .into_owned()
                    })
                    .collect()
            }) {
                return false;
            }
            self.reset_request();
            self.selected = Instant::now();
            if matches!(key, TRANSLATE | POLISH) {
                self.polish = key == POLISH;
                if !local {
                    ready = true;
                    self.start(false);
                }
            } else if self.line.raw.is_empty() && (direct || self.line.source.is_empty()) {
                finish = true;
            }
        }
        let text = self
            .translated
            .clone()
            .unwrap_or_else(|| self.line.visible());
        if text.encode_utf16().count() > 1024 {
            return false;
        }
        r.length = put(&mut r.text, &text) as u32;
        r.finished = finish as u32;
        if local
            && !self.local_paused
            && self.line.raw.is_empty()
            && r.length > 0
            && !matches!(key, ORIGINAL | 27)
        {
            r.flags |= 128;
        }
        if finish {
            return true;
        }
        if unchanged {
            r.flags |= 2
        }
        if !self.line.raw.is_empty() {
            r.flags |= 4 | ((self.line.highlight as u32) << 4);
            for (i, c) in self.line.choices.iter().enumerate() {
                message.push_str(&format!("{} {}    ", i + 1, c));
            }
            message.push_str(&format!("Tab  {}", self.line.raw));
        } else if self.pending.is_some() {
            r.flags |= 1;
            message = "正在翻译…    Shift+Enter 上屏原文".into();
        } else if let Some(e) = self.error {
            let reason = match e {
                1 => "网络异常",
                2 => "请检查 API key",
                3 => "服务未返回有效结果",
                _ => "请检查设置或句长",
            };
            message = format!("{}    回车重试    Shift+Enter 原文", reason);
        } else if self.translated.is_some() {
            r.flags |= 8;
            message = format!("{}    回车确认    ↑↓ 换译    Esc 原文", self.line.source);
        } else if self.local_paused {
            message = "回车转换    Shift+Enter 原文".into();
        } else if local {
            r.flags |= 8;
            message = format!("{}    回车确认    Shift+Enter 原文", self.line.source);
        } else if ready {
            if !self.line.pasted {
                r.flags |= 1;
            }
            message = format!(
                "{}    回车{}    Shift+Enter 原文",
                ["日常沟通", "游戏用语", "正式场合", "轻松调侃"][self.scene],
                if self.polish { "润色" } else { "翻译" }
            );
        } else {
            message = "回车上屏    翻译请到开始菜单 → Retongue 设置".into();
        }
        if self.line.raw.is_empty() && !direct {
            let labels = ["简", "繁", "粤", "英"];
            let to = if self.polish { self.from } else { self.to };
            message = format!("{} → {}    {}", labels[self.from], labels[to], message);
        }
        put(&mut r.panel[..383], &message);
        true
    }
}
#[no_mangle]
unsafe extern "C" fn rt_scene_preset(scene: u32, out: *mut u16, capacity: usize) -> bool {
    let Some(text) = SCENES
        .get(scene as usize)
        .and_then(|id| dsime::scene_preset(id))
    else {
        return false;
    };
    let len = text.encode_utf16().count();
    if out.is_null() || capacity <= len {
        return false;
    }
    let buf = std::slice::from_raw_parts_mut(out, len + 1);
    put(buf, text);
    buf[len] = 0;
    true
}

#[no_mangle]
unsafe extern "C" fn rt_create(
    from: u32,
    to: u32,
    scene: u32,
    cloud: u32,
    query: Query,
    style: *const c_char,
) -> *mut Editor {
    catch_unwind(|| {
        if from >= 4 || to >= 4 || scene >= 4 || style.is_null() {
            return std::ptr::null_mut();
        }
        let session = if cloud != 0 {
            engine().map(|e| Session::new(e.engine_arc()))
        } else {
            None
        };
        if let Some(s) = &session {
            s.set_languages(LANG[from as usize], LANG[to as usize]);
            let Ok(style) = CStr::from_ptr(style).to_str() else {
                return std::ptr::null_mut();
            };
            if !s.set_scene_style(SCENES[scene as usize], style) {
                return std::ptr::null_mut();
            }
        }
        Box::into_raw(Box::new(Editor {
            line: Line {
                english: from == 3,
                cantonese: from == 2,
                ..Line::default()
            },
            from: from as usize,
            to: to as usize,
            scene: scene as usize,
            cloud: session.is_some(),
            polish: false,
            local_paused: false,
            session,
            pending: None,
            translated: None,
            error: None,
            selected: Instant::now(),
            query,
        }))
    })
    .unwrap_or(std::ptr::null_mut())
}
#[no_mangle]
unsafe extern "C" fn rt_drop(p: *mut Editor) {
    if !p.is_null() {
        drop(Box::from_raw(p));
    }
}
#[no_mangle]
unsafe extern "C" fn rt_step(
    p: *mut Editor,
    key: u32,
    data: *const u16,
    n: u32,
    out: *mut Reply,
) -> bool {
    catch_unwind(AssertUnwindSafe(|| {
        if p.is_null() || out.is_null() || n > 560 || data.is_null() {
            return false;
        }
        let Ok(text) = String::from_utf16(std::slice::from_raw_parts(data, n as usize)) else {
            return false;
        };
        (*p).step(key, &text, &mut *out)
    }))
    .unwrap_or(false)
}
