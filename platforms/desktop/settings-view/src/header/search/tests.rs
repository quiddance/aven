use super::*;
use eidos::{eidos_ui_event, Bytes};
use std::cell::RefCell;
use WindowsSuggestionEvent::{Chosen, OpenChanged, Submitted};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000003";
const DATA: &str = include_str!("../../../tests/fixtures/search-v1.jsonl");
type Log = Rc<RefCell<Vec<String>>>;

fn mount() -> (Ui, WindowsHeader, Log) {
    let mut ui = Ui::new("Settings", "space.aven.component", 600., 48.);
    let log = Log::default();
    let actions = log.clone();
    let edits = log.clone();
    let header = WindowsHeader::mount_with_search(
        &mut ui,
        WINDOW,
        SESSION,
        |_| true,
        move |event| {
            actions
                .borrow_mut()
                .push(String::from_utf8(event.to_vec()).unwrap())
        },
        move |_| edits.borrow_mut().push("edit".into()),
        |_, _| {},
    )
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, header, log)
}
fn apply(header: &mut WindowsHeader, revision: u64) {
    assert!(header.apply(
        revision,
        Some(DATA.lines().nth(revision as usize - 1).unwrap().as_bytes())
    ));
}
fn field(ui: &Ui) -> u32 {
    ui.inspect()
        .iter()
        .find(|n| n.label == "Find a setting")
        .unwrap()
        .id
}
fn event(ui: &mut Ui, kind: u32, text: &str, phase: u8) -> i32 {
    let id = field(ui);
    // SAFETY: synthetic input remains readable during synchronous dispatch to this thread's root.
    unsafe {
        eidos_ui_event(
            ui,
            id,
            kind,
            Bytes {
                data: text.as_ptr(),
                len: text.len(),
            },
            phase,
        )
    }
}

#[test]
fn same_caption_preview_stale_pick_and_replay() {
    let (_ui, mut header, log) = mount();
    let duplicate = DATA
        .lines()
        .next()
        .unwrap()
        .replace("Site exceptions", "Content blocking");
    assert!(header.apply(1, Some(duplicate.as_bytes())));
    let search = header.search.clone().unwrap();
    let rows = search.popup().items;
    assert_eq!(rows[0].label, rows[1].label);
    assert_ne!(rows[0].key, rows[1].key);
    let quiet = |_, _| panic!("unexpected popup event");
    search.event(Chosen(rows[1].key.clone()), &quiet);
    let newer = duplicate.replace("revision\":1", "revision\":7");
    assert!(header.apply(7, Some(newer.as_bytes())));
    search.event(Submitted(rows[1].key.clone()), &quiet);
    assert!(log.borrow().is_empty());
    let key = search.popup().items[1].key.clone();
    search.event(Submitted(key.clone()), &quiet);
    search.event(Submitted(key), &quiet);
    assert_eq!(*log.borrow(), [format!("1|{WINDOW}|{SESSION}|7|pick:1")]);
    assert!(!search.popup().open);
}

#[test]
fn editor_survives_edits_and_frames_and_clears_only_for_matching_effect() {
    let (mut ui, mut header, log) = mount();
    let id = field(&ui);
    assert_eq!(event(&mut ui, 1, "test", 0), 0);
    apply(&mut header, 1);
    assert_eq!(event(&mut ui, 1, "a", 1), 1);
    assert!(log.borrow().is_empty());
    assert_eq!(event(&mut ui, 1, "ab", 2), 1);
    assert!(!header.clear_query(1));
    assert!(header.suggestions().is_none());
    event(&mut ui, 3, "", 0);
    assert_eq!(event(&mut ui, 1, "abc", 0), 1);
    apply(&mut header, 4);
    assert_eq!(field(&ui), id);
    assert_eq!(header.search.as_ref().unwrap().query.get(), "abc");
    assert_eq!(event(&mut ui, 3, "", 0), 1);
    event(&mut ui, 3, "", 0);
    assert!(header.clear_query(4));
    assert!(!header.clear_query(4));
    assert!(header.search.as_ref().unwrap().query.get().is_empty());
    assert_eq!(
        *log.borrow(),
        [
            "edit".to_owned(),
            "edit".to_owned(),
            format!("1|{WINDOW}|{SESSION}|4|enter")
        ]
    );
}

#[test]
fn dismissal_preserves_query_and_blocks_old_submission() {
    let (mut ui, mut header, log) = mount();
    let search = header.search.clone().unwrap();
    let changes = RefCell::new(Vec::new());
    let visibility = |rev, open| changes.borrow_mut().push((rev, open));
    apply(&mut header, 2);
    assert!(!search.popup().open);
    event(&mut ui, 1, "synthetic", 0);
    apply(&mut header, 3);
    assert_eq!(
        search.popup().empty_label.as_deref(),
        Some("No matching settings")
    );
    event(&mut ui, 3, "", 0);
    apply(&mut header, 4);
    let key = search.popup().items[0].key.clone();
    search.event(OpenChanged(true), &visibility);
    search.event(OpenChanged(false), &visibility);
    search.event(Submitted(key), &visibility);
    event(&mut ui, 3, "", 0);
    assert_eq!(*changes.borrow(), [(4, true), (4, false)]);
    assert_eq!(search.query.get(), "synthetic");
    assert_eq!(*log.borrow(), ["edit"]);
    assert!(!header.apply(5, None));
    assert!(search.query.get().is_empty());
    assert_eq!(event(&mut ui, 1, "ignored", 0), 0);
    drop(header);
    assert!(!search.popup().open);
}

#[test]
fn both_regular_glyphs_must_be_registered() {
    let catalog = include_str!("../../../../icons/aven_font_icons.h");
    assert!(catalog.contains(r#"{L"magnifyingglass", L"\uF132""#));
    for missing in ["magnifyingglass", "arrow.left"] {
        let mut ui = Ui::new("Settings", "space.aven.component", 600., 48.);
        assert!(WindowsHeader::mount_with_search(
            &mut ui,
            WINDOW,
            SESSION,
            |key| key != missing,
            |_| {},
            |_| {},
            |_, _| {}
        )
        .is_none());
        assert!(!ui
            .inspect()
            .iter()
            .any(|n| n.label == "Find a setting" || n.label == "Back"));
    }
}
