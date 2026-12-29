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
