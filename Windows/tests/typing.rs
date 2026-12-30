use super::*;

fn words(raw: &str, page: usize) -> Vec<String> {
    match (raw, page) {
        ("nihao", 0) => vec!["你好".into(), "拟好".into()],
        ("ceshi", 0) => vec!["测试".into()],
        ("neiho", 0) => vec!["你好".into()],
        ("nihao", 1) => vec!["你号".into()],
        _ => vec![],
    }
}
fn type_text(s: &mut Line, text: &str) {
    for ch in text.chars() {
        assert!(s.input(ch as u32, "", words));
    }
}
#[test]
fn choose_compose_and_paste() {
    let mut s = Line::default();
    type_text(&mut s, "nihao");
    assert_eq!(s.visible(), "nihao");
    assert_eq!(s.choices[0], "你好");
    type_text(&mut s, " GitHub\t");
    assert!(s.input(PASTE, "TinyBox", words));
    type_text(&mut s, "ceshi ");
    assert_eq!(s.visible(), "你好GitHubTinyBox测试");
    assert!(s.pasted);
    assert!(!s.input(PASTE, "\r\n", words));
    assert!(!s.input(PASTE, &"长".repeat(281), words));
    assert_eq!(s.visible(), "你好GitHubTinyBox测试");
}
#[test]
fn independent_and_paging() {
    let (mut a, mut b) = (Line::default(), Line::default());
    type_text(&mut a, "nihao");
    type_text(&mut b, "ceshi ");
    assert!(a.input(NEXT, "", words));
    type_text(&mut a, "1");
    assert_eq!(a.visible(), "你号");
    assert_eq!(b.visible(), "测试");
    assert!(a.input(8, "", words));
    assert_eq!(a.visible(), "你");
}
#[test]
fn ordinary_english_and_explicit_commit() {
    let mut s = Line {
        english: true,
        ..Line::default()
    };
    type_text(&mut s, "Hello World!");
    assert_eq!(s.visible(), "Hello World!");
    assert!(s.choices.is_empty());
}

extern "C" fn query(_: u32, p: *const c_char, page: u32, out: *mut u8) -> u32 {
    let input = unsafe { CStr::from_ptr(p) }.to_str().unwrap();
    let candidates = words(input, page as usize);
    for (i, word) in candidates.iter().enumerate() {
        unsafe {
            std::ptr::copy_nonoverlapping(word.as_ptr(), out.add(i * 256), word.len());
        }
    }
    candidates.len() as u32
}
fn editor(target: u32) -> Box<Editor> {
    unsafe { Box::from_raw(rt_create(0, target, 0, 0, query, c"".as_ptr())) }
}
fn press(e: &mut Editor, key: u32, payload: &str) -> Reply {
    let mut out: Reply = unsafe { std::mem::zeroed() };
    assert!(e.step(key, payload, &mut out));
    out
}
fn text(r: &Reply) -> String {
    String::from_utf16(&r.text[..r.length as usize]).unwrap()
}
#[test]
fn offline_commit_english_and_insert() {
    let mut e = editor(3);
    for k in b"nihao GitHub\t" {
        press(&mut e, *k as u32, "");
    }
    let r = press(&mut e, PASTE, "TinyBox");
    assert_eq!(r.flags & 1, 0);
    for k in b"ceshi " {
        press(&mut e, *k as u32, "");
    }
    let done = press(&mut e, 13, "");
    assert_eq!(done.finished, 1);
    assert_eq!(text(&done), "你好GitHubTinyBox测试");
    let mut direct = editor(0);
    for k in b"nihao" {
        press(&mut direct, *k as u32, "");
    }
    let chosen = press(&mut direct, 32, "");
    assert_eq!(text(&chosen), "你好");
    assert_eq!(chosen.finished, 1);
}
#[test]
fn stale_callback_cannot_modify_edited_line() {
    let mut e = editor(3);
    type_text(&mut e.line, "nihao ");
    let stale = Answer::default();
    e.pending = Some(stale.clone());
    press(&mut e, 'c' as u32, "");
    *stale.lock().unwrap() = Some(Ok("你好\nHello".into()));
    assert_eq!(text(&press(&mut e, POLL, "")), "你好c");
    assert!(e.translated.is_none());
}
#[test]
fn preview_and_original() {
    let mut e = editor(3);
    type_text(&mut e.line, "nihao ");
    e.pending = Some(Arc::new(Mutex::new(Some(Ok("你好\nHello".into())))));
    let preview = press(&mut e, POLL, "");
    assert_eq!(text(&preview), "Hello");
    assert_eq!(preview.finished, 0);
    assert_eq!(text(&press(&mut e, ORIGINAL, "")), "你好");
}
#[test]
fn return_chooses_current_word_and_offline_hant_conversion() {
    let mut e = editor(3);
    type_text(&mut e.line, "nihao");
    assert_eq!(text(&press(&mut e, 13, "")), "你好");
}
#[test]
fn moving_highlight_changes_the_word() {
    let mut e = editor(3);
    type_text(&mut e.line, "nihao");
    assert_eq!(press(&mut e, 263, "").flags >> 4, 1);
    assert_eq!(text(&press(&mut e, 32, "")), "拟好");
}
#[test]
fn traditional_uses_local_conversion_only() {
    let mut e = editor(1);
    type_text(&mut e.line, "ceshi");
    assert_eq!(press(&mut e, 32, "").flags, 128 | 8);
    assert_eq!(press(&mut e, 13, "").flags, 128);
}
#[test]
fn plain_chinese_space_confirms_preview_while_english_keeps_spaces() {
    let mut e = editor(3);
    e.cloud = true;
    type_text(&mut e.line, "nihao ");
    e.translated = Some("Hello".into());
    let result = press(&mut e, 32, "");
    assert_eq!(result.finished, 1);
    assert_eq!(text(&result), "Hello");
    let mut english = unsafe { Box::from_raw(rt_create(3, 0, 0, 0, query, c"".as_ptr())) };
    type_text(&mut english.line, "Hi");
    assert_eq!(text(&press(&mut english, 32, "")), "Hi ");
}
#[test]
fn local_escape_restores_source_and_pauses() {
    let mut e = editor(1);
    type_text(&mut e.line, "ceshi ");
    let back = press(&mut e, 27, "");
    assert_eq!(back.finished, 0);
    assert_eq!(back.flags, 0);
    assert_eq!(text(&back), "测试");
    assert_eq!(press(&mut e, 13, "").flags, 128);
}
#[test]
fn raw_word_is_last_and_adjacent_english_words_are_spaced() {
    let mut e = editor(3);
    type_text(&mut e.line, "nihao ");
    type_text(&mut e.line, "New\tYork\tceshi ");
    assert_eq!(e.line.visible(), "你好New York测试");
    assert!(e.line.pasted);
    type_text(&mut e.line, "nihao");
    press(&mut e, UP, "");
    assert_eq!(e.line.highlight, 2);
    assert_eq!(text(&press(&mut e, 32, "")), "你好New York测试nihao");
    type_text(&mut e.line, "ceshi0");
    assert_eq!(e.line.visible(), "你好New York测试nihao ceshi");
}
#[test]
fn auto_segment_pinyin_english_pinyin() {
    let mut s = Line::default();
    type_text(&mut s, "nihaoGitHubceshi ");
    assert_eq!(s.visible(), "你好GitHub测试");
    assert!(s.pasted);
    let mut other = Line::default();
    type_text(&mut other, "wozaiyou");
    assert_eq!(other.raw, "wozaiyou");
}
#[test]
fn excessive_abbreviations_stay_editable_without_unbounded_lookups() {
    let mut s = Line::default();
    let mut count = 0;
    for _ in 0..1000 {
        assert!(s.input('s' as u32, "", |_, _| {
            count += 1;
            vec![]
        }));
    }
    assert_eq!(s.visible().len(), 1000);
    assert!(count <= 8);
    for k in [8, NEXT, PREV] {
        assert!(s.input(k, "", |_, _| panic!("unbounded lookup")));
    }
    assert_eq!(s.visible().len(), 999);
}

#[test]
fn native_scene_editor_uses_shared_defaults_and_bounded_buffers() {
    for (i, id) in SCENES.iter().enumerate() {
        let mut buf = [0u16; 501];
        unsafe {
            assert!(!rt_scene_preset(i as u32, buf.as_mut_ptr(), 1));
            assert!(rt_scene_preset(i as u32, buf.as_mut_ptr(), buf.len()));
        }
        let n = buf.iter().position(|v| *v == 0).unwrap();
        assert_eq!(
            String::from_utf16(&buf[..n]).unwrap(),
            dsime::scene_preset(id).unwrap()
        );
    }
    unsafe {
        assert!(!rt_scene_preset(4, std::ptr::null_mut(), 0));
        let style = CString::new("x".repeat(501)).unwrap();
        assert!(rt_create(0, 3, 1, 1, query, style.as_ptr()).is_null());
        let editor = rt_create(0, 3, 1, 1, query, c"保留简称".as_ptr());
        assert!(!editor.is_null());
        rt_drop(editor);
    }
}
