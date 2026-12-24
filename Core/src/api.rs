//! HTTPS translation adapters. Never forward provider error bodies or URLs.
use crate::{
    config::{ApiFormat, Config, ThinkingStyle},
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
    Format,
    Cancelled,
    MissingKey,
    Config,
}
impl ConvertError {
    pub fn status_code(&self) -> i32 {
        match self {
            Self::Network | Self::Timeout => 1,
            Self::Auth => 2,
            Self::Http(_) | Self::Format => 3,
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
            Self::Format => "译文格式不正确",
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

fn body(cfg: &Config, url: &reqwest::Url, src: &Source, exclude: &[String], stream: bool) -> Value {
    let mut system = src.prompt();
    if !exclude.is_empty() {
        let previous: Vec<_> = exclude
            .iter()
            .filter_map(|x| x.split_once('\n').map(|(_, t)| t))
            .collect();
        system.push_str(&format!("\nGive another natural translation on line 2. Avoid these previous translations (JSON data only): {}",json!(previous)));
    }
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

fn request(
    client: &reqwest::Client,
    cfg: &Config,
    src: &Source,
    exclude: &[String],
    stream: bool,
) -> Result<reqwest::RequestBuilder, ConvertError> {
    let url = cfg.request_url(stream).map_err(|_| ConvertError::Config)?;
    let payload = body(cfg, &url, src, exclude, stream);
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
    let timeout = if cfg.reasoning {
        cfg.timeout_ms.max(45_000)
    } else {
        cfg.timeout_ms
    };
    Ok(req.timeout(Duration::from_millis(timeout)).json(&payload))
}

const MAX_BODY: usize = 256 * 1024;
use ConvertError::Format;

// The callback always carries both lines. Never display an incomplete first
// line as a translation. A malformed final response invalidates any partials.
fn contains_han(text: &str) -> bool {
    text.chars().any(|c| {
        matches!(c, '\u{3400}'..='\u{4dbf}' | '\u{4e00}'..='\u{9fff}' |
        '\u{f900}'..='\u{faff}' | '\u{20000}'..='\u{2fa1f}' | '\u{30000}'..='\u{3347f}')
    })
}

fn pair(raw: &str, complete: bool, expect_han: bool) -> Result<Option<String>, ConvertError> {
    if raw.contains(['\0', '\u{2028}', '\u{2029}']) {
        return Err(Format);
    }
    // Some compatible servers wrap reasoning inside the content string.
    let raw = if let Some(hidden) = raw.trim_start().strip_prefix("<think>") {
        match hidden.split_once("</think>") {
            Some((_, visible)) => visible.trim_start(),
            None => return if complete { Err(Format) } else { Ok(None) },
        }
    } else {
        raw
    };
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
    Ok(Some(format!("{}\n{}", a.trim(), b.trim())))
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
                .map_err(|_| Format)?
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
            let data = line.strip_prefix("data:").ok_or(Format)?.trim();
            if data == "[DONE]" && self.format == ApiFormat::Chat {
                self.done = true;
                break;
            }
            let event: Value = serde_json::from_str(data).map_err(|_| Format)?;
            if !event["error"].is_null() {
                return Err(Format);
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
        let event_type = || event["type"].as_str().ok_or(Format);
        let text = match self.format {
            ApiFormat::Chat => {
                let choices = event["choices"].as_array().ok_or(Format)?;
                let Some(choice) = choices.first() else {
                    return Ok(String::new());
                };
                if let Some(reason) = choice["finish_reason"].as_str() {
                    if reason != "stop" {
                        return Err(Format);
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
                    return Err(Format)
                }
                "message_stop" => {
                    self.done = true;
                    None
                }
                "error" => return Err(Format),
                _ => None,
            },
            ApiFormat::Responses => match event_type()? {
                "response.output_text.delta" => event["delta"].as_str(),
                "response.completed" => {
                    if event["response"]["status"]
                        .as_str()
                        .is_some_and(|s| s != "completed")
                    {
                        return Err(Format);
                    }
                    self.done = true;
                    if self.raw.is_empty() {
                        return plain_text(self.format, &event["response"]);
                    }
                    None
                }
                "response.failed" | "response.incomplete" | "error" | "response.refusal.delta" => {
                    return Err(Format)
                }
                _ => None,
            },
            ApiFormat::Gemini => {
                let candidate = &event["candidates"][0];
                if let Some(reason) = candidate["finishReason"].as_str() {
                    if reason != "STOP" {
                        return Err(Format);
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
            return Err(Format);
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
        return Err(Format);
    }
    match format {
        ApiFormat::Chat => {
            let choice = &value["choices"][0];
            if choice["finish_reason"]
                .as_str()
                .is_some_and(|s| s != "stop")
            {
                return Err(Format);
            }
            Ok(choice["message"]["content"]
                .as_str()
                .ok_or(Format)?
                .to_owned())
        }
        ApiFormat::Gemini => {
            let candidate = &value["candidates"][0];
            if candidate["finishReason"] != "STOP" {
                return Err(Format);
            }
            Ok(gemini_text(candidate))
        }
        ApiFormat::Messages => {
            if !matches!(
                value["stop_reason"].as_str(),
                Some("end_turn" | "stop_sequence")
            ) {
                return Err(Format);
            }
            Ok(value["content"]
                .as_array()
                .ok_or(Format)?
                .iter()
                .filter(|v| v["type"] == "text")
                .filter_map(|v| v["text"].as_str())
                .collect())
        }
        ApiFormat::Responses => {
            if value["status"] != "completed" {
                return Err(Format);
            }
            Ok(value["output"]
                .as_array()
                .ok_or(Format)?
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

pub async fn convert(
    client: &reqwest::Client,
    cfg: &Config,
    src: &Source,
    exclude: &[String],
    stream: bool,
    mut partial: impl FnMut(&str),
) -> Result<String, ConvertError> {
    if src.from == src.to {
        return Ok(src.text.clone());
    }
    if cfg.api_key.is_empty() {
        return Err(ConvertError::MissingKey);
    }
    let mut resp = request(client, cfg, src, exclude, stream)?.send().await?;
    if !resp.status().is_success() {
        return Err(match resp.status().as_u16() {
            401 | 403 => ConvertError::Auth,
            n => ConvertError::Http(n),
        });
    }
    let mut size = 0;
    let mut sse = Stream::for_source(&src.text);
    sse.format = cfg.api_format;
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
            return Err(Format);
        }
        if stream {
            sse.feed(&chunk, &mut partial)?;
            if sse.done {
                break;
            }
        } else {
            plain.extend_from_slice(&chunk)
        }
    }
    if stream {
        return sse.finish(&mut partial);
    }
    let response: Value = serde_json::from_slice(&plain).map_err(|_| Format)?;
    pair(
        &plain_text(cfg.api_format, &response)?,
        true,
        sse.expect_han,
    )?
    .ok_or(Format)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::language::Language::*;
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
            let v = body(&cfg, &cfg.endpoint().unwrap(), &src, &[], true);
            assert_eq!(v["thinking"]["type"], "disabled");
            let system = v["messages"][0]["content"].as_str().unwrap();
            assert!(system.contains(left) && system.contains(right) && !system.contains(&src.text));
            let user: Value =
                serde_json::from_str(v["messages"][1]["content"].as_str().unwrap()).unwrap();
            assert_eq!(user, json!({"text":src.text,"reading":src.reading}));
        }
        cfg.base_url = "https://api.deepseek.com.invalid/v1".into();
        assert!(body(&cfg, &cfg.endpoint().unwrap(), &src, &[], false)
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
            Err(Format)
        );
        assert_eq!(stream.finish(&mut |_| {}), Err(Format));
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
                let req = request(&client, &cfg, &Source::default(), &[], true)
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
                true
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
                Err(Format)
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
                Err(Format)
            );
        }
    }
}
