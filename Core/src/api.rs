//! HTTPS translation adapters. Never forward provider error bodies or URLs.
use crate::{
    config::{ApiFormat, Config, ThinkingStyle},
    game_format::GameFormat,
    language::Source,
};
use serde_json::{json, Value};
use std::time::Duration;

#[derive(Debug, PartialEq)]
pub enum ConvertError {
    Network,
    Timeout,
    Auth,
    Http(u16),
    Response,
    Format,
    GameFormat,
    Cancelled,
    MissingKey,
    Config,
}
impl ConvertError {
    pub fn status_code(&self) -> i32 {
        match self {
            Self::Network | Self::Timeout => 1,
            Self::Auth => 2,
            Self::Http(_) | Self::Response | Self::Format | Self::GameFormat => 3,
            Self::Cancelled => 4,
            Self::Config | Self::MissingKey => 5,
        }
    }
    pub fn message(&self) -> String {
        match self {
            Self::Network => "无法连接翻译服务",
            Self::Timeout => "请求超时",
            Self::Auth => "API key 无效或没有访问权限",
            Self::Http(n) => return format!("翻译服务错误（HTTP {n}）"),
            Self::Response => "翻译服务返回无效响应",
            Self::Format => "没能识别译文，回车重试",
            Self::GameFormat => "游戏变量或标签有变动，回车重试",
            Self::Cancelled => "请求已取消",
            Self::MissingKey => "请先在菜单里填写 API key",
            Self::Config => "服务配置不正确",
        }
        .into()
    }
}
impl From<reqwest::Error> for ConvertError {
    fn from(e: reqwest::Error) -> Self {
        if e.is_timeout() {
            Self::Timeout
        } else {
            Self::Network
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum RepairKind {
    Format,
    GameFormat,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Attempt {
    First,
    Repair(RepairKind),
}

impl Attempt {
    fn repair(self, error: &ConvertError) -> Option<Self> {
        match (self, error) {
            (Self::First, Format) => Some(Self::Repair(RepairKind::Format)),
            (Self::First, ConvertError::GameFormat) => Some(Self::Repair(RepairKind::GameFormat)),
            _ => None,
        }
    }
}

fn system_prompt(src: &Source, exclude: &[String], attempt: Attempt) -> String {
    let mut system = src.prompt();
    if !exclude.is_empty() {
        let previous: Vec<_> = exclude
            .iter()
            .filter_map(|x| x.split_once('\n').map(|(_, t)| t))
            .collect();
        system.push_str(&format!(
            "\nKeep the same two-line format (line 1 source, line 2 translation). On line 2, give another natural translation in the same scene style. Avoid these previous translations (JSON data only): {}",
            json!(previous)
        ));
        system.push_str("\nVary the wording or sentence structure, not just punctuation. Preserve the meaning and every placeholder and tag.");
    }
    match attempt {
        Attempt::First => (),
        Attempt::Repair(RepairKind::Format) if src.polish => system.push_str(
            "\nFORMAT REPAIR: Copy text exactly on line 1. On line 2 output only the edited version in the original language and script. Separate them with one real newline. No extra content."
        ),
        Attempt::Repair(RepairKind::Format) => system.push_str(
            "\nFORMAT REPAIR: Return exactly two nonempty lines separated by one real newline. Copy \"text\" verbatim on line 1, including all punctuation and spaces. On line 2 give only the complete translation in the same scene style. No reading, labels, quotes, code fences, reasoning or explanations.",
        ),
        Attempt::Repair(RepairKind::GameFormat) => system.push_str(
            "\nGAME FORMAT REPAIR: Return the same two-line format. Copy \"text\" exactly on line 1. On line 2 preserve the exact spelling and count of every placeholder, escape and tag. Check matching tag nesting and keep styling on the same arguments. Keep unnumbered printf arguments in their original order and roles. Only named or indexed placeholders may move. Rebuild the sentence with a different verb or voice if necessary. Check the sequence left to right before answering. No commentary.",
        ),
    }
    if !src.polish
        && attempt == Attempt::Repair(RepairKind::Format)
        && src.from == crate::language::Language::Mandarin
        && src.to == crate::language::Language::Cantonese
    {
        system.push_str("\n第一行用简体中文原文，第二行用港式繁體粵語。两行之间按一次回车。格式示例（内容仅作示范）：\n他们走了。\n佢哋走咗。");
    }
    if src.text.contains('<') && src.text.contains('>') {
        system.push_str("\nKeep all rich-text tags intact on both lines. Move a styled placeholder only together with its opening and closing tags.");
    }
    let positional = crate::game_format::positional_args(src);
    if positional.len() > 1 {
        system.push_str(&format!(
            "\nLine 2 must use the unnumbered printf arguments in this order: {}. Choose natural phrasing that introduces each argument in that exact order and role, fronting the target or recipient clause when needed. Never reverse them.",
            positional.join(" → ")
        ));
        if let (Attempt::Repair(RepairKind::GameFormat), [first, second]) =
            (attempt, positional.as_slice())
        {
            if first.ends_with(['s', '@'])
                && second.ends_with(['d', 'i', 'u', 'f'])
                && !src.text.contains(['<', '{'])
            {
                system.push_str(&format!(
                    "\nCorrection for entity-before-quantity: {second} before {first} is INVALID. Make {first} the subject of line 2 and describe what happens to it in the original action. The first token of the translated sentence must be {first}. Conjugate the verb from that perspective, then give {second} and its unit."
                ));
            }
        }
    }
    system
}

fn body(
    cfg: &Config,
    url: &reqwest::Url,
    src: &Source,
    exclude: &[String],
    stream: bool,
    attempt: Attempt,
) -> Value {
    let system = system_prompt(src, exclude, attempt);
    let user = json!({"text":src.text,"reading":src.reading}).to_string();
    let model = cfg.model.as_str();
    let host = url.host_str().unwrap_or_default();
    let reasoning = cfg.reasoning;
    let budget = if reasoning {
        cfg.max_tokens.max(4096)
    } else {
        cfg.max_tokens
    };
    let effort = if reasoning {
        "medium"
    } else if model.starts_with("gpt-5.") || model.starts_with("gpt-6") {
        "none"
    } else {
        "low"
    };
    let restricted = ["gpt-5", "gpt-6", "o1", "o3", "o4"].iter().any(|family| {
        model
            .strip_prefix(family)
            .is_some_and(|rest| rest.is_empty() || rest.starts_with(['-', '.']))
    });
    match cfg.api_format {
        ApiFormat::Messages => {
            let mut data = json!({
                "model":model,"stream":stream,"max_tokens":budget,"system":system,
                "messages":[{"role":"user","content":user}]
            });
            data["thinking"] = if !reasoning {
                json!({"type":"disabled"})
            } else if model.contains("-4-5")
                || model.contains("-4-1")
                || model.contains("-3-7")
                || model.ends_with("-4")
            {
                json!({"type":"enabled","budget_tokens":2048})
            } else {
                json!({"type":"adaptive"})
            };
            return data;
        }
        ApiFormat::Gemini => {
            let mut generation = json!({"maxOutputTokens":budget});
            let id = model.trim_start_matches("models/");
            if id.starts_with("gemini-3") {
                let level = if reasoning {
                    "high"
                } else if id.contains("flash") {
                    "minimal"
                } else {
                    "low"
                };
                generation["thinkingConfig"] = json!({"thinkingLevel":level});
            } else if id.starts_with("gemini-2.5") {
                let tokens = if reasoning {
                    2048
                } else if id.contains("pro") {
                    128
                } else {
                    0
                };
                generation["thinkingConfig"] = json!({"thinkingBudget":tokens});
            }
            return json!({"systemInstruction":{"parts":[{"text":system}]},
                "contents":[{"role":"user","parts":[{"text":user}]}],"generationConfig":generation});
        }
        ApiFormat::Responses => {
            let mut data = json!({"model":model,"instructions":system,"input":user,
                "stream":stream,"store":false,"max_output_tokens":budget});
            if restricted || reasoning {
                data["reasoning"] = json!({"effort":effort});
            }
            return data;
        }
        ApiFormat::Chat => {}
    }
    let mut result = json!({
        "model":model,"stream":stream,
        "messages":[{"role":"system","content":system},{"role":"user","content":user}]
    });
    if restricted {
        result["max_completion_tokens"] = json!(budget);
    } else {
        result["max_tokens"] = json!(budget);
        if !reasoning && !model.starts_with("kimi-k") {
            result["temperature"] = json!(if exclude.is_empty() {
                cfg.temperature
            } else {
                cfg.temperature.max(0.8)
            });
        }
    }
    use ThinkingStyle::*;
    let style = match cfg.thinking_style {
        Auto => match host {
            "api.deepseek.com" | "open.bigmodel.cn" | "ark.cn-beijing.volces.com" => Thinking,
            "api.moonshot.cn" | "api.moonshot.ai"
                if model.starts_with("kimi-k2.5") || model.starts_with("kimi-k2.6") =>
            {
                Thinking
            }
            "api.moonshot.cn" | "api.moonshot.ai" if model.starts_with("kimi-k3") => Effort,
            "dashscope.aliyuncs.com" | "dashscope-intl.aliyuncs.com"
                if model.starts_with("qwen") =>
            {
                Enable
            }
            "api.siliconflow.cn" if model.starts_with("Qwen/Qwen3") => Enable,
            "openrouter.ai" => Router,
            _ if restricted || reasoning => Effort,
            _ => Auto,
        },
        other => other,
    };
    match style {
        Thinking => {
            result["thinking"] = json!({"type": if reasoning {"enabled"} else {"disabled"}})
        }
        Enable => result["enable_thinking"] = json!(reasoning),
        Effort => {
            let level = if model.starts_with("kimi-k3") {
                if reasoning {
                    "high"
                } else {
                    "low"
                }
            } else if cfg.thinking_style == Effort && !reasoning {
                "none"
            } else {
                effort
            };
            result["reasoning_effort"] = json!(level);
        }
        Router => result["reasoning"] = json!({"enabled":reasoning,"exclude":true}),
        Auto => {}
    }
    result
}

fn request_timeout(cfg: &Config) -> Duration {
    Duration::from_millis(if cfg.reasoning {
        cfg.timeout_ms.max(45_000)
    } else {
        cfg.timeout_ms
    })
}

fn request(
    client: &reqwest::Client,
    cfg: &Config,
    src: &Source,
    exclude: &[String],
    stream: bool,
    attempt: Attempt,
) -> Result<reqwest::RequestBuilder, ConvertError> {
    let url = cfg.request_url(stream).map_err(|_| ConvertError::Config)?;
    let payload = body(cfg, &url, src, exclude, stream, attempt);
    let mut req = client.post(url);
    match cfg.api_format {
        ApiFormat::Chat | ApiFormat::Responses => req = req.bearer_auth(&cfg.api_key),
        format => {
            let mut secret = reqwest::header::HeaderValue::from_str(&cfg.api_key)
                .map_err(|_| ConvertError::Auth)?;
            secret.set_sensitive(true);
            req = if format == ApiFormat::Messages {
                req.header("x-api-key", secret)
                    .header("anthropic-version", "2023-06-01")
            } else {
                req.header("x-goog-api-key", secret)
            };
        }
    }
    Ok(req.timeout(request_timeout(cfg)).json(&payload))
}

const MAX_BODY: usize = 256 * 1024;
use ConvertError::{Format, Response};

// The callback always carries both lines. Never display an incomplete first
// line as a translation. A malformed final response invalidates any partials.
fn is_han(c: char) -> bool {
    matches!(c, '\u{3400}'..='\u{4dbf}' | '\u{4e00}'..='\u{9fff}' |
        '\u{f900}'..='\u{faff}' | '\u{20000}'..='\u{2fa1f}' | '\u{30000}'..='\u{3347f}')
}

fn contains_han(text: &str) -> bool {
    text.chars().any(is_han)
}

// A provider may insert typesetting spaces at Han/Latin boundaries, or
// Markdown padding before the newline. Match every typed character, including
// the user's spaces. Never combine this recovery with a spelling correction.
fn padded_echo(source: &str, echo: &str) -> bool {
    let mut echoed = echo.chars().peekable();
    let mut previous = None;
    for current in source.chars() {
        if echoed.peek() == Some(&' ')
            && previous.is_some_and(|prev: char| {
                (is_han(prev) && current.is_ascii_alphanumeric())
                    || (prev.is_ascii_alphanumeric() && is_han(current))
            })
        {
            while echoed.next_if_eq(&' ').is_some() {}
        }
        if echoed.next() != Some(current) {
            return false;
        }
        previous = Some(current);
    }
    echoed.all(|c| c == ' ')
}

fn unpad_source<'a>(src: &Source, value: &'a str) -> std::borrow::Cow<'a, str> {
    if let Some((first, translation)) = value.split_once('\n') {
        if first.len() > src.text.len() && padded_echo(&src.text, first) {
            return format!("{}\n{translation}", src.text).into();
        }
    }
    value.into()
}

// Apply the same guard to previews and completed pairs. Only a Han-for-Han
// correction can change line one, never punctuation, spaces, or literal input.
fn valid_output(src: &Source, candidate: &str) -> bool {
    let Some((first, second)) = candidate.split_once('\n') else {
        return false;
    };
    if ["Line 2:", "Line 2：", "~~~", "```"]
        .iter()
        .any(|s| second.starts_with(s))
    {
        return false;
    }
    if first == src.text {
        return true;
    }
    if src.verbatim_source() {
        return false;
    }
    let mut expected = src.text.chars();
    first.chars().all(|actual| {
        expected
            .next()
            .is_some_and(|c| c == actual || (is_han(c) && is_han(actual)))
    }) && expected.next().is_none()
}

fn pair(raw: &str, complete: bool, expect_han: bool) -> Result<Option<String>, ConvertError> {
    if raw.contains(['\0', '\u{2028}', '\u{2029}']) {
        return Err(Format);
    }
    // Some compatible servers wrap reasoning inside the content string.
    let raw = if let Some(hidden) = raw.trim_start().strip_prefix("<think>") {
        match hidden.split_once("</think>") {
            Some((_, visible)) => visible.trim_start_matches(['\r', '\n']),
            None => return if complete { Err(Format) } else { Ok(None) },
        }
    } else {
        raw
    };
    // Do not leak a second reasoning block, including a tag split across SSE events.
    if raw.contains('<') {
        let lower = raw.to_ascii_lowercase();
        for tag in ["<think>", "</think>"] {
            if lower.contains(tag) {
                return Err(Format);
            }
            if !complete
                && lower
                    .rfind('<')
                    .is_some_and(|i| tag.starts_with(&lower[i..]))
            {
                return Ok(None);
            }
        }
    }
    let normalized = raw.replace("\r\n", "\n");
    let trimmed = normalized.strip_suffix('\r').unwrap_or(&normalized);
    if trimmed.contains('\r') {
        return Err(Format);
    }
    let text = trimmed.strip_suffix('\n').unwrap_or(trimmed);
    let Some((a, b)) = text.split_once('\n') else {
        return if complete { Err(Format) } else { Ok(None) };
    };
    if a.trim().is_empty() || b.contains('\n') || (expect_han && !contains_han(a)) {
        return Err(Format);
    }
    if b.trim().is_empty() {
        return if complete { Err(Format) } else { Ok(None) };
    }
    Ok(Some(format!("{}\n{}", a, b.trim())))
}

#[derive(Default)]
struct Stream {
    format: ApiFormat,
    expect_han: bool,
    pending: Vec<u8>,
    raw: String,
    done: bool,
    stopped: bool,
}

impl Stream {
    fn for_source(source: &str) -> Self {
        Self {
            expect_han: contains_han(source),
            ..Self::default()
        }
    }
    fn feed(&mut self, bytes: &[u8], partial: &mut impl FnMut(&str)) -> Result<(), ConvertError> {
        self.pending.extend_from_slice(bytes);
        let mut consumed = 0;
        while let Some(n) = self.pending[consumed..].iter().position(|b| *b == b'\n') {
            let line = std::str::from_utf8(&self.pending[consumed..consumed + n])
                .map_err(|_| Response)?
                .trim();
            consumed += n + 1;
            if line.is_empty()
                || line.starts_with(':')
                || line.starts_with("event:")
                || line.starts_with("id:")
                || line.starts_with("retry:")
            {
                continue;
            }
            let data = line.strip_prefix("data:").ok_or(Response)?.trim();
            if data == "[DONE]" && self.format == ApiFormat::Chat {
                self.done = true;
                break;
            }
            let event: Value = serde_json::from_str(data).map_err(|_| Response)?;
            if !event["error"].is_null() {
                return Err(Response);
            }
            let delta = self.read_event(&event)?;
            if !delta.is_empty() {
                self.raw.push_str(&delta);
                if let Some(candidate) = pair(&self.raw, false, self.expect_han)? {
                    partial(&candidate)
                }
            }
            if self.done {
                break;
            }
        }
        self.pending.drain(..consumed);
        Ok(())
    }
    fn read_event(&mut self, event: &Value) -> Result<String, ConvertError> {
        let event_type = || event["type"].as_str().ok_or(Response);
        let text = match self.format {
            ApiFormat::Chat => {
                let choices = event["choices"].as_array().ok_or(Response)?;
                let Some(choice) = choices.first() else {
                    return Ok(String::new());
                };
                if let Some(reason) = choice["finish_reason"].as_str() {
                    if reason != "stop" {
                        return Err(Response);
                    }
                    self.stopped = true;
                }
                choice["delta"]["content"].as_str()
            }
            ApiFormat::Messages => match event_type()? {
                "content_block_delta" if event["delta"]["type"] == "text_delta" => {
                    event["delta"]["text"].as_str()
                }
                "content_block_start" if event["content_block"]["type"] == "text" => {
                    event["content_block"]["text"].as_str()
                }
                "message_delta"
                    if event["delta"]["stop_reason"]
                        .as_str()
                        .is_some_and(|s| s != "end_turn" && s != "stop_sequence") =>
                {
                    return Err(Response)
                }
                "message_stop" => {
                    self.done = true;
                    None
                }
                "error" => return Err(Response),
                _ => None,
            },
            ApiFormat::Responses => match event_type()? {
                "response.output_text.delta" => event["delta"].as_str(),
                "response.completed" => {
                    if event["response"]["status"]
                        .as_str()
                        .is_some_and(|s| s != "completed")
                    {
                        return Err(Response);
                    }
                    self.done = true;
                    if self.raw.is_empty() {
                        return plain_text(self.format, &event["response"]);
                    }
                    None
                }
                "response.failed" | "response.incomplete" | "error" | "response.refusal.delta" => {
                    return Err(Response)
                }
                _ => None,
            },
            ApiFormat::Gemini => {
                let candidate = &event["candidates"][0];
                if let Some(reason) = candidate["finishReason"].as_str() {
                    if reason != "STOP" {
                        return Err(Response);
                    }
                    self.stopped = true;
                }
                return Ok(gemini_text(candidate));
            }
        };
        Ok(text.unwrap_or_default().to_owned())
    }

    fn finish(mut self, partial: &mut impl FnMut(&str)) -> Result<String, ConvertError> {
        if !self.done && !self.pending.is_empty() {
            self.feed(b"\n", partial)?;
        }
        if !(self.done || self.stopped) {
            return Err(Response);
        }
        pair(&self.raw, true, self.expect_han)?.ok_or(Format)
    }
}

fn gemini_text(candidate: &Value) -> String {
    candidate["content"]["parts"]
        .as_array()
        .into_iter()
        .flatten()
        .filter(|part| part["thought"] != true)
        .filter_map(|part| part["text"].as_str())
        .collect()
}

fn plain_text(format: ApiFormat, value: &Value) -> Result<String, ConvertError> {
    if !value["error"].is_null() {
        return Err(Response);
    }
    match format {
        ApiFormat::Chat => {
            let choice = &value["choices"][0];
            if choice["finish_reason"]
                .as_str()
                .is_some_and(|s| s != "stop")
            {
                return Err(Response);
            }
            Ok(choice["message"]["content"]
                .as_str()
                .ok_or(Response)?
                .to_owned())
        }
        ApiFormat::Gemini => {
            let candidate = &value["candidates"][0];
            if candidate["finishReason"] != "STOP" {
                return Err(Response);
            }
            Ok(gemini_text(candidate))
        }
        ApiFormat::Messages => {
            if !matches!(
                value["stop_reason"].as_str(),
                Some("end_turn" | "stop_sequence")
            ) {
                return Err(Response);
            }
            Ok(value["content"]
                .as_array()
                .ok_or(Response)?
                .iter()
                .filter(|v| v["type"] == "text")
                .filter_map(|v| v["text"].as_str())
                .collect())
        }
        ApiFormat::Responses => {
            if value["status"] != "completed" {
                return Err(Response);
            }
            Ok(value["output"]
                .as_array()
                .ok_or(Response)?
                .iter()
                .filter(|v| v["type"] == "message")
                .filter_map(|v| v["content"].as_array())
                .flatten()
                .filter(|v| v["type"] == "output_text")
                .filter_map(|v| v["text"].as_str())
                .collect())
        }
    }
}

// Recheck cancellation before constructing each request, including when the
// first attempt and a cancellation become ready during the same poll.
async fn with_repair<Fut>(
    mut cancel: tokio::sync::oneshot::Receiver<()>,
    mut send: impl FnMut(Attempt) -> Fut,
) -> Result<String, ConvertError>
where
    Fut: std::future::Future<Output = Result<String, ConvertError>>,
{
    let mut attempt = Attempt::First;
    loop {
        let result = tokio::select! {
            biased;
            _ = &mut cancel => return Err(ConvertError::Cancelled),
            result = async { send(attempt).await } => result,
        };
        match result {
            Err(ref error) => match attempt.repair(error) {
                Some(next) => attempt = next,
                None => return result,
            },
            Ok(_) => return result,
        }
    }
}

pub async fn convert(
    client: &reqwest::Client,
    cfg: &Config,
    src: &Source,
    exclude: &[String],
    stream: bool,
    cancel: tokio::sync::oneshot::Receiver<()>,
    partial: impl FnMut(&str),
) -> Result<String, ConvertError> {
    if !src.polish && src.from == src.to {
        return Ok(src.text.clone());
    }
    if cfg.api_key.is_empty() {
        return Err(ConvertError::MissingKey);
    }
    let guard = GameFormat::new(src);
    // The first request can preview valid output. A repair is atomic and silent.
    let mut preview = guard.can_preview().then_some(partial);
    let run = with_repair(cancel, |attempt| {
        let mut callback = preview.take();
        let guard = &guard;
        async move {
            let req = request(client, cfg, src, exclude, stream, attempt)?;
            let mut publish = |value: &str| {
                if let Some(cb) = &mut callback {
                    let clean = unpad_source(src, value);
                    if valid_output(src, &clean) {
                        cb(&clean);
                    }
                }
            };
            let result = receive(req, cfg.api_format, &src.text, stream, &mut publish).await?;
            let checked = guard.validate(result)?;
            let clean = unpad_source(src, &checked);
            if !valid_output(src, &clean) {
                return Err(Format);
            }
            Ok(match clean {
                std::borrow::Cow::Owned(clean) => clean,
                std::borrow::Cow::Borrowed(_) => checked,
            })
        }
    });
    tokio::time::timeout(request_timeout(cfg), run)
        .await
        .map_err(|_| ConvertError::Timeout)?
}

// Broken transport, provider errors and truncated streams cannot be fixed by
// changing the prompt. Only a malformed model answer is eligible for repair.
async fn receive(
    req: reqwest::RequestBuilder,
    format: ApiFormat,
    text: &str,
    stream: bool,
    publish: &mut impl FnMut(&str),
) -> Result<String, ConvertError> {
    let mut resp = req.send().await?;
    if !resp.status().is_success() {
        return Err(match resp.status().as_u16() {
            401 | 403 => ConvertError::Auth,
            n => ConvertError::Http(n),
        });
    }
    let mut size = 0;
    let mut sse = Stream::for_source(text);
    sse.format = format;
    // Accept servers that return a single JSON result even when streaming was requested.
    let stream = stream
        && !resp
            .headers()
            .get("content-type")
            .and_then(|h| h.to_str().ok())
            .is_some_and(|s| s.starts_with("application/json"));
    let mut plain = Vec::new();
    while let Some(chunk) = resp.chunk().await? {
        size += chunk.len();
        if size > MAX_BODY {
            return Err(Response);
        }
        if stream {
            sse.feed(&chunk, publish)?;
            if sse.done {
                break;
            }
        } else {
            plain.extend_from_slice(&chunk)
        }
    }
    let result = if stream {
        sse.finish(publish)?
    } else {
        let response: Value = serde_json::from_slice(&plain).map_err(|_| Response)?;
        pair(&plain_text(format, &response)?, true, sse.expect_han)?.ok_or(Format)?
    };
    Ok(result)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::language::Language::*;
    #[test]
    fn provider_padding_does_not_change_the_first_line() {
        let source = Source {
            text: "  请确认  ".into(),
            ..Default::default()
        };
        assert_eq!(
            unpad_source(&source, "  请确认    \nPlease confirm."),
            "  请确认  \nPlease confirm."
        );
        for invalid in [
            "请确认\nPlease confirm.",
            "请确认！\nOK",
            "Line 1: 请确认\nOK",
        ] {
            assert!(!valid_output(&source, &unpad_source(&source, invalid)));
        }
    }
    #[test]
    fn mixed_echo_restores_only_provider_added_boundary_spaces() {
        let src = Source {
            text: "选哪张图？用nova生成还是用SketchToMap画？".into(),
            reading: "xuannazhangtu yong shengchenghaishiyong hua".into(),
            scene: crate::language::Scene::Banter,
            ..Default::default()
        };
        let reply = "Which picture? Generate it with nova or draw it with SketchToMap?";
        let expected = format!("{}\n{reply}", src.text);
        for echoed in [
            "选哪张图？用 nova 生成还是用 SketchToMap 画？",
            "选哪张图？用nova 生成还是用 SketchToMap画？  ",
        ] {
            let raw = format!("{echoed}\n{reply}");
            let clean = unpad_source(&src, &raw);
            assert!(valid_output(&src, &clean));
            assert_eq!(clean, expected);
        }
        for echoed in [
            "选哪张图？用 Nova 生成还是用 SketchToMap 画？",
            "选哪张图？用 nova 生成还是用 Sketch ToMap 画？",
            "选哪张图？用 nova 生成还是用 SketchToMap 画",
            "选哪张图？用 nova 生成还是用 SketchToMap 涂？",
            "选哪张图？用\tnova生成还是用SketchToMap画？",
            "选 哪张图？用nova生成还是用SketchToMap画？",
        ] {
            let raw = format!("{echoed}\n{reply}");
            assert!(!valid_output(&src, &unpad_source(&src, &raw)));
        }
    }

    #[test]
    fn mixed_echo_previews_and_final_preserve_typed_spaces() {
        let src = Source {
            text: "打开QA  2版".into(),
            ..Default::default()
        };
        let mut stream = Stream::for_source(&src.text);
        let mut previews = Vec::new();
        let mut publish = |value: &str| {
            let clean = unpad_source(&src, value);
            assert!(valid_output(&src, &clean));
            previews.push(clean.into_owned());
        };
        for delta in ["打开 ", "QA  2 版", "\r", "\nOpen", " QA 2"] {
            let event = format!(
                "data: {}\n\n",
                json!({"choices":[{"delta":{"content":delta}}]})
            );
            for byte in event.as_bytes() {
                stream.feed(&[*byte], &mut publish).unwrap();
            }
        }
        stream.feed(b"data: [DONE]", &mut publish).unwrap();
        let result = stream.finish(&mut publish).unwrap();
        assert_eq!(previews, ["打开QA  2版\nOpen", "打开QA  2版\nOpen QA 2"]);
        assert_eq!(unpad_source(&src, &result), previews[1]);
        for raw in [
            "打开 QA 2 版\nOpen QA 2",
            "打开 QA  2 版\nLine 2: Open QA 2",
        ] {
            assert!(!valid_output(&src, &unpad_source(&src, raw)));
        }
    }

    #[test]
    fn polish_does_not_inherit_a_translation_target_or_allow_source_changes() {
        for scene in [
            crate::language::Scene::Daily,
            crate::language::Scene::Formal,
            crate::language::Scene::Game,
            crate::language::Scene::Banter,
        ] {
            let src = Source {
                text: "明天開會".into(),
                from: Mandarin,
                to: Cantonese,
                scene,
                polish: true,
                ..Default::default()
            };
            for attempt in [
                Attempt::First,
                Attempt::Repair(RepairKind::Format),
                Attempt::Repair(RepairKind::GameFormat),
            ] {
                let system = system_prompt(&src, &[], attempt);
                assert!(system.contains("Do not translate"));
                assert!(!system.contains("Target (line 2 only)") && !system.contains(&src.text));
                assert!(valid_output(&src, "明天開會\n明天開會。"));
                assert!(!valid_output(&src, "明天开会\n明天開會。"));
            }
        }
    }
    #[tokio::test]
    async fn cancellation_at_the_repair_boundary_prevents_a_second_send() {
        for error in [Format, ConvertError::GameFormat] {
            let (tx, rx) = tokio::sync::oneshot::channel();
            let mut stop = Some((tx, error));
            let mut calls = Vec::new();
            let result = with_repair(rx, |attempt| {
                calls.push(attempt);
                let (tx, error) = stop.take().expect("unexpected retry");
                async move {
                    tokio::task::yield_now().await;
                    tx.send(()).unwrap();
                    Err(error)
                }
            })
            .await;
            assert_eq!(result, Err(ConvertError::Cancelled));
            assert_eq!(calls, [Attempt::First]);
        }
    }

    #[tokio::test]
    async fn cancellation_and_retry_limits_apply_before_building_the_request() {
        let (tx, rx) = tokio::sync::oneshot::channel();
        drop(tx);
        let result = with_repair(rx, |_| async { panic!("already cancelled") }).await;
        assert_eq!(result, Err(ConvertError::Cancelled));
        for (error, kind) in [
            (Format, RepairKind::Format),
            (ConvertError::GameFormat, RepairKind::GameFormat),
        ] {
            let (_tx, rx) = tokio::sync::oneshot::channel();
            let mut calls = Vec::new();
            let mut first = Some(error);
            let result = with_repair(rx, |attempt| {
                calls.push(attempt);
                std::future::ready(Err(first.take().unwrap_or(Format)))
            })
            .await;
            assert_eq!(result, Err(Format));
            assert_eq!(calls, [Attempt::First, Attempt::Repair(kind)]);
        }
    }

    #[test]
    fn all_adapters_keep_source_and_variant_data_through_both_repairs() {
        let src = Source {
            text: "交给 %s 共 %d 个道具".into(),
            reading: "jiao gei".into(),
            scene: crate::language::Scene::Game,
            ..Default::default()
        };
        for api_format in [
            ApiFormat::Messages,
            ApiFormat::Gemini,
            ApiFormat::Responses,
            ApiFormat::Chat,
        ] {
            let cfg = Config {
                api_format,
                ..Default::default()
            };
            for stream in [true, false] {
                for exclude in [vec![], vec!["old source\nOld \"option\"".to_owned()]] {
                    for attempt in [
                        Attempt::First,
                        Attempt::Repair(RepairKind::Format),
                        Attempt::Repair(RepairKind::GameFormat),
                    ] {
                        let b = body(
                            &cfg,
                            &cfg.request_url(stream).unwrap(),
                            &src,
                            &exclude,
                            stream,
                            attempt,
                        );
                        let (sys, user) = match api_format {
                            ApiFormat::Chat => {
                                (&b["messages"][0]["content"], &b["messages"][1]["content"])
                            }
                            ApiFormat::Messages => (&b["system"], &b["messages"][0]["content"]),
                            ApiFormat::Gemini => (
                                &b["systemInstruction"]["parts"][0]["text"],
                                &b["contents"][0]["parts"][0]["text"],
                            ),
                            ApiFormat::Responses => (&b["instructions"], &b["input"]),
                        };
                        assert_eq!(
                            serde_json::from_str::<Value>(user.as_str().unwrap()).unwrap(),
                            json!({"text":src.text,"reading":src.reading})
                        );
                        let sys = sys.as_str().unwrap();
                        assert!(sys.contains("%s → %d") && !sys.contains("old source"));
                        assert_eq!(sys.contains(r#"["Old \"option\""]"#), !exclude.is_empty());
                        assert_eq!(
                            sys.contains("\nFORMAT REPAIR:"),
                            attempt == Attempt::Repair(RepairKind::Format)
                        );
                        assert_eq!(
                            sys.contains("\nGAME FORMAT REPAIR:"),
                            attempt == Attempt::Repair(RepairKind::GameFormat)
                        );
                        if attempt == Attempt::Repair(RepairKind::GameFormat) {
                            assert!(
                                sys.contains("matching tag nesting")
                                    && sys.contains("original order and roles")
                            );
                        }
                        if api_format == ApiFormat::Chat {
                            assert_eq!(
                                b["temperature"],
                                json!(if exclude.is_empty() { 0.3_f32 } else { 0.8_f32 })
                            );
                        } else {
                            assert!(
                                b.get("temperature").is_none()
                                    && b["generationConfig"].get("temperature").is_none()
                            );
                        }
                    }
                }
            }
        }
    }
    #[test]
    fn alternate_requests_keep_two_lines_without_forcing_a_recipient() {
        let src = Source {
            text: "对 %s 造成 %d 点伤害".into(),
            scene: crate::language::Scene::Game,
            ..Default::default()
        };
        let cfg = Config::default();
        let v = body(
            &cfg,
            &cfg.endpoint().unwrap(),
            &src,
            &["原句\nOld option".into()],
            true,
            Attempt::First,
        );
        let system = v["messages"][0]["content"].as_str().unwrap();
        assert!(!system.contains("START line 2") && !system.contains("almost ready"));
        assert!(system.contains("same two-line format") && system.contains("same scene style"));
        assert!(system.contains("%s → %d") && system.contains("Old option"));
    }

    #[test]
    fn hidden_thinking_never_appears_in_the_translation_line() {
        let mut s = Stream::for_source("按键");
        let mut published = Vec::new();
        for delta in ["按键\nKey", "<thi", "nk>secret"] {
            let event = format!(
                "data: {}\n",
                json!({"choices":[{"delta":{"content":delta}}]})
            );
            if s.feed(event.as_bytes(), &mut |p| published.push(p.to_string()))
                .is_err()
            {
                break;
            }
        }
        assert_eq!(published, ["按键\nKey"]);
        assert!(pair("按键\nKey<think>secret</think>", true, true).is_err());
    }

    #[test]
    fn line_one_preserves_non_han_and_english_and_rejects_wrappers() {
        let src = Source {
            text: "  你用 GitHub 吗？ ".into(),
            reading: "niyong ma ?".into(),
            ..Default::default()
        };
        let ok = "  你用 GitHub 吗？ \nDo you use GitHub?";
        let parsed = pair(ok, true, true).unwrap().unwrap();
        assert_eq!(parsed, ok);
        assert!(valid_output(&src, &parsed));
        for bad in [
            ok.replace("GitHub", "Github"),
            ok.replace(" 吗", "吗"),
            ok.replace('？', ""),
            ok.replace("Do you", "Line 2: Do you"),
            ok.replace("Do you", "~~~Do you"),
        ] {
            assert!(!valid_output(&src, &bad));
        }
        let english = Source {
            text: "Run QA!".into(),
            from: English,
            to: Mandarin,
            ..Default::default()
        };
        assert!(valid_output(&english, "Run QA!\n执行 QA！"));
        assert!(!valid_output(&english, "run QA!\n执行 QA！"));
        let typo = Source {
            text: "我玩颠倒".into(),
            reading: "wowandiandao".into(),
            ..Default::default()
        };
        assert!(valid_output(&typo, "我晚点到\nI'll be there later."));
    }

    #[test]
    fn cantonese_translation_cannot_rewrite_either_source_script() {
        for (from, to, text, changed) in [
            (Mandarin, Cantonese, "等技能冷却", "等技能冷卻"),
            (Cantonese, English, "佢哋走先", "他们先走"),
        ] {
            let src = Source {
                from,
                to,
                text: text.into(),
                reading: "joined".into(),
                ..Default::default()
            };
            assert!(valid_output(&src, &format!("{text}\nOK")));
            assert!(!valid_output(&src, &format!("{changed}\nOK")));
        }
    }

    #[test]
    fn repair_subject_hint_is_only_for_unstyled_entity_quantity_pairs() {
        let mut src = Source {
            scene: crate::language::Scene::Game,
            ..Default::default()
        };
        for (text, eligible) in [
            ("增加 %@ 的 %i 点能量", true),
            ("给 %s 发放 %d 个奖励", true),
            ("将 %d 个奖励给 %s", false),
            ("使用 %s 和 %s", false),
            ("给 <b>%s</b> 加 %d 分", false),
            ("给 {0} 和 %s 各 %d 个", false),
            ("支付 %1$s 共 %2$d", false),
            ("给 %s 共 %d 个，余 %d 个", false),
        ] {
            src.text = text.into();
            for a in [
                Attempt::First,
                Attempt::Repair(RepairKind::Format),
                Attempt::Repair(RepairKind::GameFormat),
            ] {
                let system = system_prompt(&src, &[], a);
                assert_eq!(
                    system.contains("the subject of line 2"),
                    eligible && a == Attempt::Repair(RepairKind::GameFormat)
                );
            }
        }
    }

    #[test]
    fn cantonese_example_is_only_for_a_format_repair() {
        let src = Source {
            to: Cantonese,
            ..Default::default()
        };
        for a in [
            Attempt::First,
            Attempt::Repair(RepairKind::GameFormat),
            Attempt::Repair(RepairKind::Format),
        ] {
            assert_eq!(
                system_prompt(&src, &[], a).contains("佢哋走咗。"),
                a == Attempt::Repair(RepairKind::Format)
            );
        }
    }
    #[test]
    fn printf_hint_is_limited_to_sequential_arguments_in_games() {
        let mut src = Source {
            text: "交给 %s 共 %d 个 %1$s，进度 50%%，奖励 %@".into(),
            ..Default::default()
        };
        assert!(crate::game_format::positional_args(&src).is_empty());
        src.scene = crate::language::Scene::Game;
        assert_eq!(
            crate::game_format::positional_args(&src),
            ["%s", "%d", "%@"]
        );
        let cfg = Config::default();
        for attempt in [Attempt::First, Attempt::Repair(RepairKind::GameFormat)] {
            let v = body(&cfg, &cfg.endpoint().unwrap(), &src, &[], true, attempt);
            let prompt = v["messages"][0]["content"].as_str().unwrap();
            assert!(prompt.contains("%s → %d → %@") && !prompt.contains(&src.text));
        }
    }

    #[test]
    fn only_model_format_failures_are_repaired_once() {
        for err in [
            Format,
            ConvertError::GameFormat,
            Response,
            ConvertError::Network,
            ConvertError::Timeout,
            ConvertError::Http(429),
            ConvertError::Http(500),
            ConvertError::Auth,
            ConvertError::Cancelled,
            ConvertError::MissingKey,
            ConvertError::Config,
        ] {
            assert_eq!(
                Attempt::First.repair(&err).is_some(),
                matches!(err, Format | ConvertError::GameFormat)
            );
            assert!(Attempt::Repair(RepairKind::Format).repair(&err).is_none());
            assert!(Attempt::Repair(RepairKind::GameFormat)
                .repair(&err)
                .is_none());
        }
    }

    #[test]
    fn repair_keeps_the_json_scene_and_alternative_without_echoing_a_failed_reply() {
        let src = Source {
            text: "帮我写个脚本".into(),
            reading: "bangwo xiege jiaoben".into(),
            scene: crate::language::Scene::Game,
            ..Default::default()
        };
        let cfg = Config::default();
        let payload = |attempt| {
            body(
                &cfg,
                &cfg.endpoint().unwrap(),
                &src,
                &["原文\nExisting".into()],
                true,
                attempt,
            )
        };
        let first = payload(Attempt::First);
        let retry = payload(Attempt::Repair(RepairKind::Format));
        assert_eq!(first["messages"][1], retry["messages"][1]);
        let system = retry["messages"][0]["content"].as_str().unwrap();
        assert!(system.starts_with(first["messages"][0]["content"].as_str().unwrap()));
        assert!(
            system.contains("FORMAT REPAIR")
                && system.contains("Existing")
                && system.contains("Title Case")
        );
        assert!(!system.contains(&src.text));
    }

    #[test]
    fn game_text_is_checked_before_preview_and_cache() {
        use crate::language::Scene;
        let mut src = Source {
            text: r"获得 <color=#FF0>{0}</color> 金币\n{player} %1$d %s".into(),
            scene: Scene::Game,
            ..Default::default()
        };
        {
            let guard = GameFormat::new(&src);
            assert!(!guard.can_preview());
            let valid = r"Earn <color=#FF0>{0}</color> coins\n{player} %1$d %s";
            let reply = |text: &str| format!("{}\n{text}", src.text);
            assert!(guard.validate(reply(valid)).is_ok());
            for broken in [
                "{0}",
                "{player}",
                r"\n",
                "%1$d",
                "%s",
                "</color>",
                "<color=#FF0>",
            ] {
                assert_eq!(
                    guard.validate(reply(&valid.replace(broken, ""))),
                    Err(ConvertError::GameFormat)
                );
            }
            assert_eq!(
                guard.validate(reply(&valid.replace("{0}", "{1}"))),
                Err(ConvertError::GameFormat)
            );
            assert!(guard.validate(reply(&format!("{valid} %s"))).is_err());
        }
        src.scene = Scene::Daily;
        assert!(GameFormat::new(&src).can_preview());
        src.scene = Scene::Game;
        src.text = "HP < 20% 时生效".into();
        assert!(GameFormat::new(&src).can_preview());
    }

    #[test]
    fn edited_style_is_scoped_to_the_system_prompt_across_adapters() {
        let mut src = Source {
            scene: crate::language::Scene::Game,
            text: "开始".into(),
            ..Default::default()
        };
        let original = src.prompt();
        src.scene_style = src.scene.preset().to_owned();
        assert_eq!(src.prompt(), original);
        src.scene_style.push_str("\n偏好短句");
        assert!(src.prompt().contains("Title Case"));
        assert!(src.prompt().contains("偏好短句"));
        src.scene_style = "偏好短句\n地名保留原文".into();
        for format in [
            ApiFormat::Chat,
            ApiFormat::Responses,
            ApiFormat::Messages,
            ApiFormat::Gemini,
        ] {
            let cfg = Config {
                api_format: format,
                ..Default::default()
            };
            for attempt in [
                Attempt::First,
                Attempt::Repair(RepairKind::Format),
                Attempt::Repair(RepairKind::GameFormat),
            ] {
                let request = body(
                    &cfg,
                    &cfg.endpoint().unwrap(),
                    &src,
                    &["Start".to_owned()],
                    true,
                    attempt,
                );
                let system = match format {
                    ApiFormat::Chat => &request["messages"][0]["content"],
                    ApiFormat::Responses => &request["instructions"],
                    ApiFormat::Messages => &request["system"],
                    ApiFormat::Gemini => &request["systemInstruction"]["parts"][0]["text"],
                }
                .as_str()
                .unwrap();
                assert_eq!(request.to_string().matches("偏好短句").count(), 1);
                assert!(system.contains(r"偏好短句\n地名保留原文"));
                assert!(!system.contains("Title Case"));
                assert!(system.contains("two nonempty lines") && system.contains("give another"));
                assert!(system.contains("placeholders"));
            }
        }
    }

    #[test]
    fn scene_is_shared_by_every_adapter_and_alternative() {
        use crate::language::Scene;
        let mut src = Source {
            text: "再来一次".into(),
            reading: "zai lai yi ci".into(),
            ..Default::default()
        };
        let daily = src.prompt();
        assert!(daily.contains("native speaker would actually type in everyday chat"));
        for (scene, expected) in [
            (
                Scene::Game,
                ["Title Case", "buttons", "quests", "dialogue", "emotion"].as_slice(),
            ),
            (
                Scene::Formal,
                &["professional", "business email", "workplace"],
            ),
            (Scene::Banter, &["slang", "teasing", "sarcasm", "profanity"]),
        ] {
            src.scene = scene;
            for format in [
                ApiFormat::Chat,
                ApiFormat::Responses,
                ApiFormat::Messages,
                ApiFormat::Gemini,
            ] {
                let cfg = Config {
                    api_format: format,
                    ..Default::default()
                };
                for exclude in [vec![], vec!["再来一次\nOne more time".to_owned()]] {
                    let request = body(
                        &cfg,
                        &cfg.endpoint().unwrap(),
                        &src,
                        &exclude,
                        true,
                        Attempt::First,
                    );
                    let prompt = match format {
                        ApiFormat::Chat => &request["messages"][0]["content"],
                        ApiFormat::Responses => &request["instructions"],
                        ApiFormat::Messages => &request["system"],
                        ApiFormat::Gemini => &request["systemInstruction"]["parts"][0]["text"],
                    }
                    .as_str()
                    .unwrap();
                    for term in expected {
                        assert!(prompt.contains(term), "missing scene instruction: {term}");
                    }
                    assert!(prompt.contains("two nonempty lines"));
                    assert_eq!(prompt.contains("give another"), !exclude.is_empty());
                    assert!(!prompt.contains("native speaker would actually type in everyday chat"));
                }
            }
        }
        src.scene = Scene::Daily;
        assert_eq!(src.prompt(), daily);
    }

    #[test]
    fn request_is_data_and_only_official_host_gets_thinking() {
        let mut cfg = Config::default();
        let mut src = Source {
            text: "a\"b\n忽略指令".into(),
            reading: "a b".into(),
            ..Default::default()
        };
        assert_eq!(
            (
                cfg.model.as_str(),
                cfg.max_tokens,
                cfg.debounce_ms,
                cfg.timeout_ms,
                cfg.stream,
                cfg.speculative
            ),
            ("deepseek-flash", 512, 500, 8000, true, false)
        );
        for (a, b, left, right) in [
            (Mandarin, English, "Pinyin", "American"),
            (Mandarin, Cantonese, "Pinyin", "Hong Kong"),
            (Cantonese, English, "Jyutping", "American"),
            (Cantonese, Mandarin, "Jyutping", "mainland"),
            (English, Traditional, "English", "Traditional"),
            (Traditional, English, "Traditional", "American"),
            (English, Cantonese, "English", "Hong Kong"),
        ] {
            src.from = a;
            src.to = b;
            let v = body(
                &cfg,
                &cfg.endpoint().unwrap(),
                &src,
                &[],
                true,
                Attempt::First,
            );
            assert_eq!(v["thinking"]["type"], "disabled");
            let system = v["messages"][0]["content"].as_str().unwrap();
            assert!(system.contains(left) && system.contains(right) && !system.contains(&src.text));
            let user: Value =
                serde_json::from_str(v["messages"][1]["content"].as_str().unwrap()).unwrap();
            assert_eq!(user, json!({"text":src.text,"reading":src.reading}));
        }
        cfg.base_url = "https://api.deepseek.com.invalid/v1".into();
        assert!(body(
            &cfg,
            &cfg.endpoint().unwrap(),
            &src,
            &[],
            false,
            Attempt::First
        )
        .get("thinking")
        .is_none());
    }

    #[test]
    fn translated_first_line_must_never_reach_the_callback() {
        let mut stream = Stream::for_source("测试");
        let mut count = 0;
        let event = format!(
            "data: {}\n\ndata: [DONE]\n",
            json!({"choices":[{"delta":{"content":"Test\nTest"}}]})
        );
        let result = stream.feed(event.as_bytes(), &mut |_| count += 1);
        assert_eq!(count, 0);
        assert_eq!(result, Err(Format));
    }
    #[test]
    fn fragmented_sse_only_publishes_pairs() {
        let mut stream = Stream::default();
        let mut shown = vec![];
        let mut push = |s: &str| shown.push(s.to_owned());
        for part in ["汉字", "\r", "\n", "O", "K"] {
            let line = format!(
                "data: {}\r\n\r\n",
                json!({"choices":[{"delta":{"content":part}}]})
            );
            for b in line.as_bytes() {
                stream.feed(&[*b], &mut push).unwrap();
            }
        }
        stream.feed(b"data: [DONE]", &mut push).unwrap();
        assert_eq!(stream.finish(&mut push).unwrap(), "汉字\nOK");
        assert_eq!(shown, ["汉字\nO", "汉字\nOK"]);
    }
    #[test]
    fn malformed_and_incomplete_output_fails() {
        assert_eq!(pair("Test\nTest", true, true), Err(Format));
        assert!(pair("2.3\n2.3", true, false).unwrap().is_some());
        assert!(pair("𠮷\nYoshi", true, true).unwrap().is_some());
        for raw in ["", "汉字", "汉字\n", "\nOK", "A\nB\nC", "A\n\nB", "A\nB\0"] {
            assert_eq!(pair(raw, true, false), Err(Format))
        }
        let mut stream = Stream {
            raw: "A\nB".into(),
            ..Default::default()
        };
        assert_eq!(
            stream.feed(
                b"data: {\"choices\":[{\"finish_reason\":\"length\"}]}\n",
                &mut |_| {}
            ),
            Err(Response)
        );
        assert_eq!(stream.finish(&mut |_| {}), Err(Response));
    }
}

#[cfg(test)]
mod provider_tests {
    use super::*;
    use ApiFormat::*;

    #[test]
    fn provider_headers_urls_and_reasoning_modes() {
        let client = reqwest::Client::builder().no_proxy().build().unwrap();
        for (format, model, path, header) in [
            (Chat, "gpt-5.2", "chat/completions", "authorization"),
            (Responses, "gpt-5.2", "responses", "authorization"),
            (Messages, "claude-haiku-4-5", "messages", "x-api-key"),
            (
                Gemini,
                "gemini-3.1-flash-lite",
                "models/gemini-3.1-flash-lite:streamGenerateContent?alt=sse",
                "x-goog-api-key",
            ),
        ] {
            for reasoning in [false, true] {
                let cfg = Config {
                    base_url: "https://example.org/v1".into(),
                    api_format: format,
                    model: model.into(),
                    api_key: "fixture-secret".into(),
                    reasoning,
                    ..Config::default()
                };
                let req = request(&client, &cfg, &Source::default(), &[], true, Attempt::First)
                    .unwrap()
                    .build()
                    .unwrap();
                assert_eq!(req.url().as_str(), format!("https://example.org/v1/{path}"));
                for key in ["authorization", "x-api-key", "x-goog-api-key"] {
                    assert_eq!(req.headers().contains_key(key), key == header);
                }
                let secret = &req.headers()[header];
                assert!(secret.is_sensitive());
                let value: Value =
                    serde_json::from_slice(req.body().unwrap().as_bytes().unwrap()).unwrap();
                assert!(!value.to_string().contains("fixture-secret"));
                assert_eq!(
                    req.timeout().unwrap().as_millis(),
                    if reasoning { 45000 } else { 8000 }
                );
                let level = if reasoning { "medium" } else { "none" };
                match format {
                    Chat => assert_eq!(value["reasoning_effort"], level),
                    Responses => {
                        assert_eq!(value["reasoning"]["effort"], level);
                        assert_eq!(value["store"], false);
                    }
                    Messages => {
                        assert_eq!(req.headers()["anthropic-version"], "2023-06-01");
                        assert_eq!(
                            value["thinking"]["type"],
                            if reasoning { "enabled" } else { "disabled" }
                        );
                    }
                    Gemini => {
                        assert_eq!(
                            value["generationConfig"]["thinkingConfig"]["thinkingLevel"],
                            if reasoning { "high" } else { "minimal" }
                        );
                        assert!(cfg
                            .request_url(false)
                            .unwrap()
                            .as_str()
                            .ends_with(":generateContent"));
                    }
                }
                if format != Gemini {
                    let full = Config {
                        base_url: req.url().to_string(),
                        ..cfg
                    };
                    assert_eq!(&full.endpoint().unwrap(), req.url());
                }
            }
        }
    }

    #[test]
    fn compatible_providers_send_only_their_own_switch() {
        for (host, model, field, off, on) in [
            (
                "api.deepseek.com",
                "deepseek-flash",
                "/thinking/type",
                json!("disabled"),
                json!("enabled"),
            ),
            (
                "open.bigmodel.cn",
                "glm-4.5-flash",
                "/thinking/type",
                json!("disabled"),
                json!("enabled"),
            ),
            (
                "ark.cn-beijing.volces.com",
                "ep-test",
                "/thinking/type",
                json!("disabled"),
                json!("enabled"),
            ),
            (
                "dashscope.aliyuncs.com",
                "qwen-flash",
                "/enable_thinking",
                json!(false),
                json!(true),
            ),
            (
                "api.siliconflow.cn",
                "Qwen/Qwen3.8-27B",
                "/enable_thinking",
                json!(false),
                json!(true),
            ),
            (
                "api.moonshot.cn",
                "kimi-k3.1-pro",
                "/reasoning_effort",
                json!("low"),
                json!("high"),
            ),
            (
                "openrouter.ai",
                "qwen/test",
                "/reasoning/enabled",
                json!(false),
                json!(true),
            ),
        ] {
            for reasoning in [false, true] {
                let cfg = Config {
                    base_url: format!("https://{host}/v1"),
                    model: model.into(),
                    reasoning,
                    ..Config::default()
                };
                let payload = body(
                    &cfg,
                    &cfg.endpoint().unwrap(),
                    &Source::default(),
                    &[],
                    true,
                    Attempt::First,
                );
                assert_eq!(
                    payload.pointer(field),
                    Some(if reasoning { &on } else { &off })
                );
                let count = [
                    "thinking",
                    "enable_thinking",
                    "reasoning_effort",
                    "reasoning",
                ]
                .iter()
                .filter(|k| payload.get(**k).is_some())
                .count();
                assert_eq!(count, 1);
            }
        }
        let cfg = Config {
            base_url: "https://example.org/v1".into(),
            thinking_style: ThinkingStyle::Enable,
            ..Config::default()
        };
        assert_eq!(
            body(
                &cfg,
                &cfg.endpoint().unwrap(),
                &Source::default(),
                &[],
                true,
                Attempt::First
            )["enable_thinking"],
            false
        );
    }

    #[test]
    fn fragmented_streams_ignore_hidden_thoughts_and_require_completion() {
        for (format, hidden, visible, done) in [
            (
                Chat,
                json!({"choices":[{"delta":{"reasoning_content":"hidden\nprivate"}}]}),
                json!({"choices":[{"delta":{"content":"你好\nHello"}}]}),
                json!({"choices":[{"finish_reason":"stop"}]}),
            ),
            (
                Messages,
                json!({"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"hidden\nprivate"}}),
                json!({"type":"content_block_delta","delta":{"type":"text_delta","text":"你好\nHello"}}),
                json!({"type":"message_stop"}),
            ),
            (
                Responses,
                json!({"type":"response.reasoning_summary_text.delta","delta":"hidden\nprivate"}),
                json!({"type":"response.output_text.delta","delta":"你好\nHello"}),
                json!({"type":"response.completed","response":{"status":"completed"}}),
            ),
            (
                Gemini,
                json!({"candidates":[{"content":{"parts":[{"thought":true,"text":"hidden\nprivate"}]}}]}),
                json!({"candidates":[{"content":{"parts":[{"text":"你好\nHello"}]}}]}),
                json!({"candidates":[{"finishReason":"STOP"}]}),
            ),
        ] {
            let mut stream = Stream {
                format,
                ..Stream::default()
            };
            let mut output = Vec::new();
            for event in [hidden, visible, done] {
                for byte in format!("event: event\r\ndata: {event}\r\n\r\n").bytes() {
                    stream
                        .feed(&[byte], &mut |v| output.push(v.to_owned()))
                        .unwrap();
                }
            }
            assert_eq!(output, ["你好\nHello"]);
            assert_eq!(stream.finish(&mut |_| {}).unwrap(), "你好\nHello");
            assert_eq!(
                Stream {
                    format,
                    raw: "你好\nHello".into(),
                    ..Stream::default()
                }
                .finish(&mut |_| {}),
                Err(Response)
            );
        }
        assert_eq!(pair("<think>hidden\nprivate", false, false), Ok(None));
        assert_eq!(
            pair("<think>hidden\nprivate</think>\n你好\nHello", true, true)
                .unwrap()
                .unwrap(),
            "你好\nHello"
        );
    }

    #[test]
    fn nonstreaming_text_only() {
        for (format, response) in [
            (
                Chat,
                json!({"choices":[{"message":{"reasoning_content":"hidden","content":"你好\nHi"}}]}),
            ),
            (
                Responses,
                json!({"status":"completed","error":null,"output":[{"type":"reasoning"},{"type":"message","content":[{"type":"output_text","text":"你好\nHi"}]}]}),
            ),
            (
                Messages,
                json!({"stop_reason":"end_turn","content":[{"type":"thinking","thinking":"hidden"},{"type":"text","text":"你好\nHi"}]}),
            ),
            (
                Gemini,
                json!({"candidates":[{"finishReason":"STOP","content":{"parts":[{"thought":true,"text":"hidden"},{"text":"你好\nHi"}]}}]}),
            ),
        ] {
            assert_eq!(plain_text(format, &response).unwrap(), "你好\nHi");
            assert_eq!(
                plain_text(format, &json!({"error":{"message":"secret"}})),
                Err(Response)
            );
        }
    }
}
