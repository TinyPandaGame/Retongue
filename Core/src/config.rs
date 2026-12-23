//! The shell owns the config location and credentials. A null path is memory only.
use reqwest::Url;
use serde::{Deserialize, Serialize};
use std::path::Path;

#[derive(Clone, Serialize, Deserialize)]
#[serde(default)]
pub struct Config {
    pub base_url: String,
    pub model: String,
    #[serde(skip)]
    pub api_key: String,
    pub temperature: f32,
    pub max_tokens: u32,
    pub timeout_ms: u64,
    pub debounce_ms: u32,
    pub stream: bool,
    #[serde(skip_deserializing)]
    pub speculative: bool,
}

impl Default for Config {
    fn default() -> Self {
        Self {
            base_url: "https://api.deepseek.com/v1".into(),
            model: "deepseek-flash".into(),
            api_key: String::new(),
            temperature: 0.3,
            max_tokens: 512,
            timeout_ms: 8000,
            debounce_ms: 500,
            stream: true,
            speculative: false,
        }
    }
}
impl Config {
    pub fn endpoint(&self) -> Result<Url, String> {
        let err = "请填写有效的 HTTPS 服务地址";
        let mut url = Url::parse(&self.base_url).map_err(|_| err)?;
        if url.scheme() != "https"
            || url.host().is_none()
            || url.password().is_some()
            || !url.username().is_empty()
            || url.query().is_some()
            || url.fragment().is_some()
        {
            return Err(err.into());
        }
        if !url
            .path()
            .trim_end_matches('/')
            .ends_with("/chat/completions")
        {
            url.path_segments_mut()
                .map_err(|_| err)?
                .pop_if_empty()
                .extend(["chat", "completions"]);
        }
        Ok(url)
    }
    pub fn parse(json: &str) -> Result<Self, String> {
        let mut cfg: Config = serde_json::from_str(json).map_err(|_| "配置格式不正确")?;
        cfg.base_url = cfg.base_url.trim().trim_end_matches('/').into();
        cfg.endpoint()?;
        if cfg.model.trim().is_empty()
            || cfg.max_tokens == 0
            || !(1..=120_000).contains(&cfg.timeout_ms)
            || !(0.0..=2.0).contains(&cfg.temperature)
        {
            return Err("模型或请求参数无效".into());
        }
        Ok(cfg)
    }
    pub fn load_or_create(path: &Path) -> Result<Self, String> {
        if path.as_os_str().is_empty() {
            return Ok(Self::default());
        }
        match std::fs::read_to_string(path) {
            Ok(text) => {
                let cfg = Self::parse(&text)?;
                // Scrub obsolete fields, especially keys left by an older build.
                let value: serde_json::Value =
                    serde_json::from_str(&text).map_err(|_| "配置格式不正确")?;
                if value.get("api_key").is_some() || value.get("system_prompt").is_some() {
                    cfg.save(path)?
                }
                Ok(cfg)
            }
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => {
                let cfg = Self::default();
                cfg.save(path)?;
                Ok(cfg)
            }
            Err(_) => Err("无法读取配置".into()),
        }
    }
    pub fn save(&self, path: &Path) -> Result<(), String> {
        if path.as_os_str().is_empty() {
            return Ok(());
        }
        if let Some(dir) = path.parent() {
            std::fs::create_dir_all(dir).map_err(|_| "无法创建配置目录")?;
        }
        let data = serde_json::to_vec_pretty(self).map_err(|_| "配置无效")?;
        std::fs::write(path, data).map_err(|_| "无法写入配置".into())
    }
}
