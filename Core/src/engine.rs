//! Engine and session state: the runtime, HTTP client, config, and per-session
//! translation state with single-in-flight cancellation.

use crate::api;
use crate::config::Config;
use crate::language::{Language, Scene, Source};
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, RwLock};
use std::time::Duration;
use tokio::runtime::{Handle, Runtime};
use tokio::sync::oneshot;

/// Outcome handed back to the FFI layer's callback.
pub struct ConvertOutcome {
    pub request_id: u64,
    pub status: i32,
    pub text: String,
}

/// Build the terminal outcome, honouring supersession: if a newer request has
/// claimed the session (generation moved past `my_gen`), report DS_ERR_CANCELLED
/// regardless of how this request actually finished.
fn finalize(
    active_gen: &AtomicU64,
    my_gen: u64,
    request_id: u64,
    result: Result<String, api::ConvertError>,
) -> ConvertOutcome {
    if active_gen.load(Ordering::SeqCst) != my_gen {
        let e = api::ConvertError::Cancelled;
        return ConvertOutcome {
            request_id,
            status: e.status_code(),
            text: e.message(),
        };
    }
    match result {
        Ok(text) => ConvertOutcome {
            request_id,
            status: 0, // DS_OK
            text,
        },
        Err(e) => ConvertOutcome {
            request_id,
            status: e.status_code(),
            text: e.message(),
        },
    }
}

/// Shared, thread-safe engine state. One per process is typical; cheap to share
/// across sessions via `Arc`.
pub struct Engine {
    /// Handle to the shared Tokio runtime, which is *owned* by [`EngineHandle`].
    /// This is a `Handle`, not the `Runtime`: dropping the last `Arc<Engine>` —
    /// which can happen on a worker thread when an in-flight task finishes after
    /// the frontend freed the engine — must NOT run the runtime's (blocking)
    /// shutdown, because dropping a `Runtime` on one of its own worker threads
    /// panics. Dropping a `Handle` is harmless on any thread.
    rt: Handle,
    client: reqwest::Client,
    config: RwLock<Arc<Config>>,
    config_path: PathBuf,
}

/// Owns the Tokio [`Runtime`] plus a strong reference to the shared [`Engine`].
/// `ds_engine_new` hands a pointer to this across the FFI; `ds_engine_free` drops
/// it on the *caller's* thread, so the runtime is always shut down off its own
/// worker threads (dropping a `Runtime` on a worker thread panics). Sessions and
/// in-flight tasks only ever hold an `Arc<Engine>` — which carries a runtime
/// `Handle`, not the `Runtime` — so whichever task happens to drop the last
/// `Arc<Engine>` can never trigger the runtime's shutdown.
pub struct EngineHandle {
    // Held only to own the runtime and shut it down on drop (never read directly;
    // tasks spawn through the `Handle` in `Engine`). NB: field declaration order is
    // drop order — `_rt` is dropped first, which cancels any in-flight tasks (their
    // futures are dropped, not awaited), then the shared-engine strong ref is freed.
    _rt: Runtime,
    engine: Arc<Engine>,
}

impl EngineHandle {
    pub fn new(config_path: Option<PathBuf>) -> Result<EngineHandle, String> {
        let config_path = config_path.unwrap_or_default();
        let config = Config::load_or_create(&config_path)?;
        let rt = tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .enable_all()
            .build()
            .map_err(|e| format!("failed to start runtime: {e}"))?;

        // One shared, connection-pooled client. We keep idle connections warm so
        // the rapid-fire incremental conversion requests (one per debounce as the
        // user types) reuse the same TCP+TLS connection instead of reconnecting.
        let client = reqwest::Client::builder()
            .redirect(reqwest::redirect::Policy::none())
            .https_only(true)
            .user_agent(concat!("dsime/", env!("CARGO_PKG_VERSION")))
            .tcp_keepalive(Duration::from_secs(60))
            .pool_idle_timeout(Duration::from_secs(90))
            .build()
            .map_err(|_| "无法初始化网络客户端")?;

        let engine = Arc::new(Engine {
            // Tasks spawn onto this handle; the Runtime itself stays in `rt`.
            rt: rt.handle().clone(),
            client,
            config: RwLock::new(Arc::new(config)),
            config_path,
        });
        Ok(EngineHandle { _rt: rt, engine })
    }

    /// Borrow the shared engine — for the read-only `ds_engine_*` FFI accessors.
    pub fn engine(&self) -> &Engine {
        &self.engine
    }

    /// A fresh strong reference to the shared engine — for `ds_session_new`, so a
    /// session keeps the engine state alive independently of this handle.
    pub fn engine_arc(&self) -> Arc<Engine> {
        Arc::clone(&self.engine)
    }
}

impl Engine {
    pub fn config_snapshot(&self) -> Arc<Config> {
        self.config.read().unwrap().clone()
    }

    pub fn config_path(&self) -> &PathBuf {
        &self.config_path
    }

    pub fn debounce_ms(&self) -> u32 {
        self.config_snapshot().debounce_ms
    }

    pub fn get_config_json(&self) -> Result<String, String> {
        serde_json::to_string_pretty(&*self.config_snapshot()).map_err(|e| e.to_string())
    }

    pub fn set_api_key(&self, key: &str) {
        let mut cfg = self.config.write().unwrap();
        Arc::make_mut(&mut cfg).api_key = key.trim().into();
    }

    fn replace_config(&self, mut cfg: Config) {
        let mut old = self.config.write().unwrap();
        if cfg.base_url == old.base_url && cfg.api_format == old.api_format {
            cfg.api_key = old.api_key.clone();
        }
        *old = Arc::new(cfg);
    }
    pub fn set_config_json(&self, json: &str) -> Result<(), String> {
        let cfg = Config::parse(json)?;
        cfg.save(&self.config_path)?;
        self.replace_config(cfg);
        Ok(())
    }
    pub fn reload_config(&self) -> Result<(), String> {
        if !self.config_path.as_os_str().is_empty() {
            self.replace_config(Config::load_or_create(&self.config_path)?);
        }
        Ok(())
    }
}

// Only hold this lock for local state changes, never while awaiting the service
// or running a foreign callback. A dropped sender also cancels an unpolled job.
#[derive(Default)]
struct State {
    source: Source,
    cancel: Option<oneshot::Sender<()>>,
    list: Vec<String>,
    cursor: usize,
}
pub struct Session {
    engine: Arc<Engine>,
    active_gen: Arc<AtomicU64>,
    state: Arc<Mutex<State>>,
}

// Tokio can discard a future before its first poll during runtime teardown.
// Return the callback context to the caller even in that case.
struct Terminal<F: FnOnce(ConvertOutcome)> {
    id: u64,
    deliver: Option<F>,
}
impl<F: FnOnce(ConvertOutcome)> Drop for Terminal<F> {
    fn drop(&mut self) {
        if let Some(f) = self.deliver.take() {
            f(ConvertOutcome {
                request_id: self.id,
                status: 4,
                text: api::ConvertError::Cancelled.message(),
            })
        }
    }
}

impl Session {
    pub fn new(engine: Arc<Engine>) -> Self {
        Self {
            engine,
            active_gen: Arc::new(AtomicU64::new(0)),
            state: Arc::default(),
        }
    }
    fn cancel(&self, state: &mut State) -> u64 {
        let id = self.active_gen.fetch_add(1, Ordering::SeqCst) + 1;
        state.cancel.take();
        id
    }
    fn change(&self, edit: impl FnOnce(&mut Source)) {
        let mut state = self.state.lock().unwrap();
        self.cancel(&mut state);
        edit(&mut state.source);
        state.list.clear();
        state.cursor = 0;
    }
    pub fn set_languages(&self, from: &str, to: &str) -> bool {
        let (Some(from), Some(to)) = (Language::parse(from), Language::parse(to)) else {
            return false;
        };
        self.change(|s| {
            s.from = from;
            s.to = to;
        });
        true
    }
    pub fn set_scene(&self, scene: &str) -> bool {
        self.set_scene_style(scene, "")
    }
    pub fn set_scene_style(&self, scene: &str, style: &str) -> bool {
        let Some(scene) = Scene::parse(scene) else {
            return false;
        };
        if style.contains('\0') || style.encode_utf16().count() > 500 {
            return false;
        }
        self.change(|s| {
            s.scene = scene;
            s.scene_style = style.trim().to_owned();
        });
        true
    }
    pub fn set_source(&self, text: &str, reading: &str) -> bool {
        self.set_segment(text, reading, false)
    }
    pub fn set_polish_source(&self, text: &str) -> bool {
        if text.trim().is_empty() || text.contains(['\n', '\r', '\u{2028}', '\u{2029}']) {
            return false;
        }
        self.set_segment(text, "", true)
    }
    fn set_segment(&self, text: &str, reading: &str, polish: bool) -> bool {
        if text.chars().count() > 280 || text.contains('\0') || reading.contains('\0') {
            return false;
        }
        self.change(|s| {
            s.text = text.into();
            s.reading = reading.into();
            s.polish = polish;
        });
        true
    }
    pub fn set_input(&self, text: &str) {
        self.set_source(text, "");
    }
    pub fn get_input(&self) -> String {
        self.state.lock().unwrap().source.text.clone()
    }
    pub fn context_full(&self) -> bool {
        self.get_input().chars().count() >= 280
    }
    pub fn reset(&self) {
        self.change(|s| {
            s.text.clear();
            s.reading.clear();
            s.polish = false;
        });
    }
    pub fn cancel_inflight(&self) {
        self.cancel(&mut self.state.lock().unwrap());
    }
    pub fn cached_candidate(&self, direction: i32) -> Option<String> {
        let mut state = self.state.lock().unwrap();
        let next = if direction < 0 {
            state.cursor.checked_sub(1)?
        } else {
            state.cursor + 1
        };
        let candidate = state.list.get(next)?.clone();
        state.cursor = next;
        Some(candidate)
    }
    pub fn convert(&self, deliver: impl FnOnce(ConvertOutcome) + Send + 'static) -> u64 {
        self.start(false, false, |_, _| {}, deliver)
    }
    pub fn convert_stream(
        &self,
        partial: impl Fn(u64, &str) + Send + 'static,
        deliver: impl FnOnce(ConvertOutcome) + Send + 'static,
    ) -> u64 {
        self.start(true, false, partial, deliver)
    }
    pub fn regenerate(
        &self,
        partial: impl Fn(u64, &str) + Send + 'static,
        deliver: impl FnOnce(ConvertOutcome) + Send + 'static,
    ) -> u64 {
        self.start(true, true, partial, deliver)
    }
    fn start(
        &self,
        stream: bool,
        regen: bool,
        partial: impl Fn(u64, &str) + Send + 'static,
        deliver: impl FnOnce(ConvertOutcome) + Send + 'static,
    ) -> u64 {
        let (tx, rx) = oneshot::channel();
        let (id, src, exclude) = {
            let mut state = self.state.lock().unwrap();
            if state.source.text.trim().is_empty() {
                return 0;
            }
            let id = self.cancel(&mut state);
            state.cancel = Some(tx);
            (
                id,
                state.source.clone(),
                if regen {
                    state.list.clone()
                } else {
                    Vec::new()
                },
            )
        };
        let active = self.active_gen.clone();
        let shared = self.state.clone();
        let cfg = self.engine.config_snapshot();
        let client = self.engine.client.clone();
        let mut terminal = Terminal {
            id,
            deliver: Some(deliver),
        };
        self.engine.rt.spawn(async move {
            let current = active.clone();
            let publish = move |pair: &str| {
                if current.load(Ordering::SeqCst) == id {
                    partial(id, pair)
                }
            };
            let result = api::convert(
                &client,
                &cfg,
                &src,
                &exclude,
                stream && cfg.stream,
                rx,
                publish,
            )
            .await;
            if let Ok(text) = &result {
                let mut state = shared.lock().unwrap();
                if active.load(Ordering::SeqCst) == id {
                    if !regen {
                        state.list.clear();
                    }
                    if !state.list.contains(text) {
                        state.list.push(text.clone())
                    }
                    state.cursor = state.list.len() - 1;
                }
            }
            let outcome = finalize(&active, id, id, result);
            terminal.deliver.take().unwrap()(outcome);
        });
        id
    }
}
impl Drop for Session {
    fn drop(&mut self) {
        self.cancel_inflight();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn custom_scene_is_scoped_and_reset_restores_original_prompt() {
        let engine = EngineHandle::new(None).unwrap();
        let session = Session::new(engine.engine_arc());
        let prompt = || session.state.lock().unwrap().source.prompt();
        session.set_scene("game");
        session.set_source("开始", "kai shi");
        let original = prompt();
        session.state.lock().unwrap().list = vec!["a".into(), "b".into()];
        assert!(session.set_scene_style("game", "用航海术语"));
        assert!(prompt().contains("用航海术语"));
        assert!(prompt().contains("placeholders"));
        assert!(session.cached_candidate(1).is_none());
        assert!(!session.set_scene_style("game", &"x".repeat(501)));
        assert!(!session.set_scene_style("other", "bad"));
        assert!(prompt().contains("用航海术语"));
        session.set_polish_source("开始");
        assert!(prompt().contains("用航海术语"));
        session.reset();
        session.set_source("开始", "kai shi");
        assert!(prompt().contains("用航海术语"));
        session.set_scene("formal");
        assert!(!prompt().contains("用航海术语"));
        assert!(session.set_scene_style("game", ""));
        assert_eq!(prompt(), original);
    }

    #[test]
    fn scene_change_drops_previous_suggestions_and_rejects_unknown_ids() {
        let engine = EngineHandle::new(None).unwrap();
        let session = Session::new(engine.engine_arc());
        session.set_source("再来一次", "zai lai yi ci");
        session.state.lock().unwrap().list = vec!["a".into(), "b".into()];
        assert!(!session.set_scene("unknown"));
        assert_eq!(session.cached_candidate(1).as_deref(), Some("b"));
        let old = session.active_gen.load(Ordering::SeqCst);
        assert!(session.set_scene("game"));
        assert!(session.active_gen.load(Ordering::SeqCst) > old);
        assert!(session.cached_candidate(-1).is_none());
        assert_eq!(session.get_input(), "再来一次");
        let other = Session::new(engine.engine_arc());
        assert_eq!(
            other.state.lock().unwrap().source.scene,
            crate::language::Scene::Daily
        );
    }

    #[test]
    fn cache_is_scoped_to_direction_and_reading() {
        let h = EngineHandle::new(None).unwrap();
        let s = Session::new(h.engine_arc());
        s.set_source("字", "zi");
        for change_language in [true, false] {
            s.state.lock().unwrap().list = vec!["a".into(), "b".into()];
            assert_eq!(s.cached_candidate(1).as_deref(), Some("b"));
            if change_language {
                s.set_languages("yue-Hant-HK", "en");
            } else {
                s.set_source("字", "zi6");
            }
            assert!(s.cached_candidate(-1).is_none());
        }
    }
}
