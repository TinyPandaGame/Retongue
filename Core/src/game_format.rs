//! Check inline game formatting before any candidate can be cached or committed.
use crate::{
    api::ConvertError,
    language::{Scene, Source},
};

pub(crate) struct GameFormat<'a>(Option<Vec<&'a str>>);

impl<'a> GameFormat<'a> {
    pub fn new(src: &'a Source) -> Self {
        Self((src.scene == Scene::Game).then(|| tokens(&src.text)))
    }

    pub fn can_preview(&self) -> bool {
        self.0.as_ref().is_none_or(Vec::is_empty)
    }

    pub fn validate(&self, pair: String) -> Result<String, ConvertError> {
        if let Some(expected) = &self.0 {
            let (original, translation) = pair.split_once('\n').ok_or(ConvertError::Format)?;
            if tokens(original) != *expected || !compatible(expected, &tokens(translation)) {
                return Err(ConvertError::GameFormat);
            }
        }
        Ok(pair)
    }
}

// Only expose recognized printf specifiers, never free-form source text.
pub(crate) fn positional_args(src: &Source) -> Vec<&str> {
    if src.scene != Scene::Game || !src.text.contains('%') {
        return Vec::new();
    }
    tokens(&src.text)
        .into_iter()
        .filter(|token| token.starts_with('%') && *token != "%%" && !token.contains('$'))
        .collect()
}

// A translation can move a reference together with its rich-text styling.
// Repeated arguments and their exact format strings are significant.
fn compatible(source: &[&str], target: &[&str]) -> bool {
    if source.len() != target.len() {
        return false;
    }
    let fixed =
        |token: &&str| token.starts_with('\\') || (token.starts_with('%') && !token.contains('$'));
    if !source
        .iter()
        .copied()
        .filter(fixed)
        .eq(target.iter().copied().filter(fixed))
    {
        return false;
    }
    match (styled_tokens(source), styled_tokens(target)) {
        (Some(a), Some(b)) => a == b,
        _ => false,
    }
}

fn styled_tokens<'a>(tokens: &[&'a str]) -> Option<Vec<(&'a str, Vec<&'a str>)>> {
    let mut stack: Vec<&str> = Vec::new();
    let mut styled = Vec::with_capacity(tokens.len());
    for &token in tokens {
        if let Some(close) = token.strip_prefix("</") {
            let open = stack.pop()?;
            let name = if open.starts_with("<#") {
                "color"
            } else {
                tag_name(open)
            };
            if !name.eq_ignore_ascii_case(close.strip_suffix('>')?.trim()) {
                return None;
            }
        }
        styled.push((token, stack.clone()));
        if token.starts_with('<') && !token.starts_with("</") && !token.ends_with("/>") {
            // Standalone TextMeshPro directives have no matching end tag.
            match tag_name(token).to_ascii_lowercase().as_str() {
                "br" | "sprite" | "quad" | "space" | "page" | "img" | "pos" | "alpha" => (),
                _ => stack.push(token),
            }
        }
    }
    if !stack.is_empty() {
        return None;
    }
    styled.sort_unstable();
    Some(styled)
}

fn tag_name(tag: &str) -> &str {
    tag[1..]
        .split(['=', ' ', '\t', '>'])
        .next()
        .unwrap_or_default()
}

// Ordinary percentages and comparisons such as "HP < 20%" are not formats.
fn tokens(text: &str) -> Vec<&str> {
    let mut result = Vec::new();
    let mut end = 0;
    for (i, ch) in text.match_indices(['{', '<', '%', '\\']) {
        if i < end {
            continue;
        }
        let rest = &text[i + 1..];
        let len = match ch {
            "{" => rest
                .find(['{', '}'])
                .filter(|&n| n > 0 && rest.as_bytes()[n] == b'}'),
            "<" if rest
                .starts_with(|c: char| c.is_ascii_alphabetic() || matches!(c, '/' | '#')) =>
            {
                rest.find(['<', '>'])
                    .filter(|&n| rest.as_bytes()[n] == b'>')
            }
            "\\" if rest.starts_with(['n', 't', 'r', '\\']) => Some(0),
            "%" if rest.starts_with('%') => Some(0),
            "%" => {
                let n = rest
                    .bytes()
                    .take_while(|b| b.is_ascii_digit() || b"$+#-.*hlzjtL".contains(b))
                    .count();
                rest.as_bytes()
                    .get(n)
                    .filter(|b| b"@diuoxXfFeEgGaAcsp".contains(b))
                    .map(|_| n)
            }
            _ => None,
        };
        if let Some(n) = len {
            end = i + n + 2;
            result.push(&text[i..end]);
        }
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn translation_may_reorder_references_but_not_arguments_or_corrupt_tags() {
        let text = r"在 {0} 秒内击败 <color=#FFD700><b>{1}</b></color> 个敌人。\n{count} %1$s %d %s %@ {count}";
        let src = Source {
            text: text.into(),
            scene: Scene::Game,
            ..Default::default()
        };
        let game = GameFormat::new(&src);
        let en = r"Defeat <color=#FFD700><b>{1}</b></color> enemies in {0}s.\n%1$s {count} %d %s %@ {count}";
        let pair = |t: &str| format!("{text}\n{t}");
        assert!(game.validate(pair(en)).is_ok());
        for damaged in [
            en.replace("%d %s %@", "%s %d %@"),
            en.replace("%1$s", "%2$s"),
            en.replacen("{count}", "{0}", 1),
            en.replacen("{count}", "", 1),
            en.replace("#FFD700", "#fff"),
            en.replace("</b></color>", "</color></b>"),
            en.replace(r"\n", ""),
            en.replace("{1}", "{2}"),
            en.replace("<b>{1}</b>", "<b></b>{1}"),
            en.replace("{1}", "{0}").replace("in {0}s", "in {1}s"),
        ] {
            assert_eq!(game.validate(pair(&damaged)), Err(ConvertError::GameFormat));
        }
        assert!(game.validate(format!("{en}\n{en}")).is_err());
    }

    #[test]
    fn indexed_printf_may_move_and_sprite_is_standalone() {
        let src = Source {
            text: r"<sprite=1> %2$02d 和 %1$s，{count} {count} %%\t".into(),
            scene: Scene::Game,
            ..Default::default()
        };
        let ok = r"<sprite=1> %1$s and %2$02d, {count} {count} %%\t";
        let guard = GameFormat::new(&src);
        assert!(guard.validate(format!("{}\n{ok}", src.text)).is_ok());
        for bad in [
            ok.replace("%2$02d", "%2$d"),
            ok.replace("%%", "%"),
            ok.replace("<sprite=1>", "<sprite=2>"),
        ] {
            assert!(guard.validate(format!("{}\n{bad}", src.text)).is_err());
        }
    }

    #[test]
    fn distinguishes_formats_from_plain_text() {
        assert_eq!(
            tokens(r"剩余 {count}：{0:N2} <sprite=1>%@ %02d %.1f %1$s %%\n<b>OK</b>"),
            [
                "{count}",
                "{0:N2}",
                "<sprite=1>",
                "%@",
                "%02d",
                "%.1f",
                "%1$s",
                "%%",
                r"\n",
                "<b>",
                "</b>"
            ]
        );
        assert!(tokens("HP < 20% 或 50% off，奖励+5%").is_empty());
    }
}
