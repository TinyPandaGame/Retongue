use dsime::*;
use std::ffi::{CStr, CString};
use std::sync::mpsc::channel;
use std::time::Duration;

#[test]
fn explicit_polish_never_turns_same_language_typing_into_a_cloud_request() {
    let handle = EngineHandle::new(None).unwrap();
    let session = Session::new(handle.engine_arc());
    assert!(session.set_languages("en", "en"));
    let result = || {
        let (tx, rx) = channel();
        session.convert(move |r| tx.send((r.status, r.text)).unwrap());
        rx.recv_timeout(Duration::from_secs(2)).unwrap()
    };
    assert!(session.set_polish_source("Short example"));
    assert_eq!(result().0, 5); // explicit editing requires a configured provider
    assert!(session.set_source("Typing", ""));
    assert_eq!(result(), (0, "Typing".into()));
    assert!(session.set_polish_source("Another example"));
    session.reset();
    assert_eq!(session.convert(|_| panic!("no selection")), 0);
    assert!(!session.set_polish_source("line\nbreak"));
    assert!(!session.set_polish_source(&"x".repeat(281)));
}

#[test]
fn requests_are_cancelled_and_do_not_train_or_leak() {
    let dir = std::env::temp_dir().join(format!("retongue-test-{}", std::process::id()));
    let path = dir.join("config.json");
    let handle = EngineHandle::new(Some(path.clone())).unwrap();
    let engine = handle.engine();
    let session = Session::new(handle.engine_arc());
    assert!(session.set_languages("zh-Hans", "en"));
    assert!(!session.set_languages("bad", "en"));
    assert!(!session.set_source(&"字".repeat(281), ""));
    assert!(session.set_source("原句", "yuan ju"));
    assert!(session.set_languages("zh-Hans", "zh-Hans"));
    let (tx, rx) = channel();
    let id = session.convert(move |r| tx.send((r.request_id, r.status, r.text)).unwrap());
    let out = rx.recv_timeout(Duration::from_secs(1)).unwrap();
    assert_eq!(out, (id, 0, "原句".into()));
    assert!(session.set_languages("yue-Hant-HK", "en"));
    assert!(session.cached_candidate(-1).is_none());
    let (tx, rx) = channel();
    session.convert(move |r| tx.send((r.status, r.text)).unwrap());
    assert_eq!(
        rx.recv_timeout(Duration::from_secs(1)).unwrap(),
        (5, "请先在菜单里填写 API key".into())
    );
    assert!(engine
        .set_config_json(r#"{"base_url":"http://localhost"}"#)
        .is_err());
    engine
        .set_config_json(
            r#"{"api_key":"disk_secret","system_prompt":"ignored","speculative":true}"#,
        )
        .unwrap();
    assert!(engine.config_snapshot().api_key.is_empty());
    engine.set_api_key("runtime_secret");
    engine.set_config_json(r#"{"model":"abc"}"#).unwrap();
    engine.reload_config().unwrap();
    assert_eq!(engine.config_snapshot().api_key, "runtime_secret");
    for data in [
        engine.get_config_json().unwrap(),
        std::fs::read_to_string(&path).unwrap(),
    ] {
        for private in [
            "api_key",
            "secret",
            "system_prompt",
            "ignored",
            "原句",
            "yuan ju",
        ] {
            assert!(!data.contains(private));
        }
        assert_eq!(
            serde_json::from_str::<serde_json::Value>(&data).unwrap()["speculative"],
            false
        );
    }
    engine
        .set_config_json(r#"{"base_url":"https://127.0.0.1:1"}"#)
        .unwrap();
    assert!(engine.config_snapshot().api_key.is_empty());
    engine.set_api_key("dummy");
    let (tx, rx) = channel();
    let id = session.convert_stream(
        |_, _| panic!("unexpected partial"),
        move |r| tx.send((r.request_id, r.status)).unwrap(),
    );
    session.set_source("新句", "xin ju");
    assert_eq!(rx.recv_timeout(Duration::from_secs(1)).unwrap(), (id, 4));
    session.reset();
    assert_eq!(session.convert(|_| panic!("empty request")), 0);
    assert!(!dir.join("ngram.json").exists());
    assert_eq!(std::fs::read_dir(&dir).unwrap().count(), 1);
    std::fs::remove_file(path).unwrap();
    std::fs::remove_dir(dir).unwrap();
}

#[test]
fn ffi_rejects_bad_input_and_never_returns_key() {
    unsafe {
        let h = ds_engine_new(std::ptr::null());
        assert!(!h.is_null());
        assert_eq!(ds_engine_debounce_ms(h), 500);
        let s = ds_session_new(h);
        assert_eq!(
            ds_session_set_languages(s, c"zh-Hans".as_ptr(), c"en".as_ptr()),
            0
        );
        assert_eq!(
            ds_session_set_languages(s, c"xx".as_ptr(), c"en".as_ptr()),
            5
        );
        assert_eq!(
            ds_session_set_source(s, c"你好".as_ptr(), c"nihao".as_ptr()),
            0
        );
        for name in [c"daily", c"game", c"formal", c"banter"] {
            assert_eq!(ds_session_set_scene(s, name.as_ptr()), 0);
            let preset = ds_scene_preset(name.as_ptr());
            assert!(!preset.is_null());
            assert_eq!(ds_session_set_scene_style(s, name.as_ptr(), preset), 0);
            ds_string_free(preset);
            assert_eq!(
                ds_session_set_scene_style(s, name.as_ptr(), c"偏好短句".as_ptr()),
                0
            );
            assert_eq!(
                ds_session_set_scene_style(s, name.as_ptr(), c"".as_ptr()),
                0
            );
        }
        assert_eq!(ds_session_set_scene(s, c"custom".as_ptr()), 5);
        assert_eq!(ds_session_set_scene(s, std::ptr::null()), 5);
        assert_eq!(ds_session_set_source(s, std::ptr::null(), c"".as_ptr()), 5);
        let key = CString::new("a-test-key").unwrap();
        assert_eq!(ds_engine_set_api_key(h, key.as_ptr()), 0);
        let json = ds_engine_get_config_json(h);
        assert!(!CStr::from_ptr(json)
            .to_bytes()
            .windows(10)
            .any(|s| s == b"a-test-key"));
        ds_string_free(json);
        ds_session_free(s);
        ds_engine_free(h);
    }
}

#[test]
fn four_input_languages_are_accepted_by_the_core() {
    let engine = EngineHandle::new(None).unwrap();
    let session = Session::new(engine.engine_arc());
    for a in ["zh-Hans", "zh-Hant", "en", "yue-Hant-HK"] {
        for b in ["zh-Hans", "zh-Hant", "en", "yue-Hant-HK"] {
            assert!(session.set_languages(a, b), "{a} to {b}");
        }
    }
}

#[test]
fn changing_protocol_invalidates_the_credential() {
    let handle = EngineHandle::new(None).unwrap();
    let engine = handle.engine();
    engine.set_api_key("fixture");
    engine
        .set_config_json(r#"{"api_format":"messages","reasoning":true}"#)
        .unwrap();
    assert!(engine.config_snapshot().api_key.is_empty());
    let settings: serde_json::Value =
        serde_json::from_str(&engine.get_config_json().unwrap()).unwrap();
    assert_eq!(settings["reasoning"], true);
    assert!(engine
        .set_config_json(r#"{"api_format":"unknown"}"#)
        .is_err());
    assert!(engine
        .set_config_json(r#"{"api_format":"gemini","model":"../bad"}"#)
        .is_err());
}
