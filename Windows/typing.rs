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
const LIMIT: usize = 280;

#[derive(Default)]
struct Line {
    english: bool,
    source: String,
    raw: String,
    readings: Vec<String>,
    choices: Vec<String>,
    page: usize,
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
        self.source.push_str(chosen.unwrap_or(&self.raw));
        self.raw.clear();
        self.page = 0;
        self.choices.clear();
    }
    fn input(
        &mut self,
        key: u32,
        payload: &str,
        mut query: impl FnMut(&str, usize) -> Vec<String>,
    ) -> bool {
        match key {
            PASTE | TRANSLATE | POLISH => {
                if !single(payload)
                    || self.visible().chars().count() + payload.chars().count() > LIMIT
                {
                    return false;
                }
                self.choose(Some(0));
                self.source.push_str(payload);
                self.pasted = true;
            }
            8 => {
                if self.raw.pop().is_none() {
                    self.source.pop();
                    self.readings.clear();
                }
                self.page = 0;
                self.choices = if self.raw.is_empty() {
                    vec![]
                } else {
                    query(&self.raw, 0)
                };
            }
            NEXT | PREV => {
                let page = if key == NEXT {
                    self.page + 1
                } else {
                    self.page.saturating_sub(1)
                };
                if !self.raw.is_empty() && page <= 99 {
                    let choices = query(&self.raw, page);
                    if !choices.is_empty() {
                        self.page = page;
                        self.choices = choices;
                    }
                }
            }
            9 | 13 | ORIGINAL => self.choose(None),
            32 if !self.raw.is_empty() => self.choose(Some(0)),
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
                    self.page = 0;
                    self.choices = if self.raw.len() <= 64 {
                        query(&self.raw.to_ascii_lowercase(), 0)
                    } else {
                        vec![]
                    };
                } else {
                    self.choose(Some(0));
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
