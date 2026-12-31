use aven_settings_view::header::{Choice, WindowsHeader};
use eidos::{batch, eidos_ui_event, Bytes, Ui};
use std::{cell::RefCell, rc::Rc};
const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000003";
const DATA: &str = include_str!("fixtures/search-v1.jsonl");
type Events = Rc<RefCell<Vec<String>>>;

fn mount() -> (Ui, WindowsHeader, Events) {
    let mut ui = Ui::new("Settings", "space.aven.component", 320., 48.);
    let events = Events::default();
    let output = events.clone();
    let header = WindowsHeader::mount(
        &mut ui,
        WINDOW,
        SESSION,
        |s| s == "arrow.left",
        move |bytes| {
            output
                .borrow_mut()
                .push(String::from_utf8(bytes.to_vec()).unwrap())
        },
    )
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, header, events)
}
fn frame(revision: u64) -> &'static str {
    DATA.lines().nth(revision as usize - 1).unwrap()
}
fn apply(view: &mut WindowsHeader, revision: u64) {
    assert!(view.apply(revision, Some(frame(revision).as_bytes())));
}
fn back(ui: &Ui) -> u32 {
    ui.inspect()
        .into_iter()
        .find(|node| node.label == "Back")
        .unwrap()
        .id
}
fn click(ui: &mut Ui, id: u32) -> i32 {
    // SAFETY: the synthetic root and empty event are valid throughout synchronous dispatch.
    unsafe {
        eidos_ui_event(
            ui,
            id,
            0,
            Bytes {
                data: b"".as_ptr(),
                len: 0,
            },
            0,
        )
    }
}

#[test]
fn exact_header_sequence_keeps_empty_results_inert_and_back_independent() {
    let (mut ui, mut view, events) = mount();
    apply(&mut view, 1);
    let disabled = back(&ui);
    assert_eq!(click(&mut ui, disabled), 0);
    assert!(ui
        .inspect()
        .iter()
        .any(|n| n.text == "\u{F018}" && n.label.is_empty()));
    let list = view.suggestions().unwrap();
    assert_eq!(
        list.rows(),
        [
            "Content blocking  ·  Privacy",
            "Site exceptions  ·  Privacy"
        ]
    );
    assert!(!view.choose(&list, Choice::Pick(2)));
    assert!(view.choose(&list, Choice::Pick(1)));
    assert!(!view.choose(&list, Choice::Enter));
    assert!(view.suggestions().is_none());
    apply(&mut view, 2);
    assert!(view.suggestions().is_none());
    apply(&mut view, 3);
    let empty = view.suggestions().unwrap();
    assert_eq!(empty.empty_message(), Some("No matching settings"));
    assert!(!view.choose(&empty, Choice::Pick(0)));
    assert!(!view.choose(&empty, Choice::Enter));
    apply(&mut view, 4);
    let live = view.suggestions().unwrap();
    assert!(view.choose(&live, Choice::Enter));
    let consumed = back(&ui);
    assert_eq!(click(&mut ui, consumed), 0);
    apply(&mut view, 5);
    let button = back(&ui);
    assert_eq!(click(&mut ui, button), 1);
    assert_eq!(click(&mut ui, button), 0);
    assert_eq!(
        *events.borrow(),
        ["1|pick:1", "4|enter", "5|back"].map(|suffix| format!("1|{WINDOW}|{SESSION}|{suffix}"))
    );
}

#[test]
fn stale_clicks_and_snapshots_cannot_cross_updates_or_reopen() {
    let (mut ui, mut view, events) = mount();
    apply(&mut view, 4);
    let list = view.suggestions().unwrap();
    let old = back(&ui);
    let fresh = frame(4).replace("revision\":4", "revision\":8");
    batch(|| {
        assert!(view.apply(8, Some(fresh.as_bytes())));
        click(&mut ui, old);
        assert!(!view.choose(&list, Choice::Enter));
    });
    assert_eq!(click(&mut ui, old), 0);
    let current = view.suggestions().unwrap();
    assert!(!view.choose(&list, Choice::Pick(0)));
    let button = back(&ui);
    assert_eq!(click(&mut ui, button), 1);
    assert!(!view.choose(&current, Choice::Pick(0)));
    assert_eq!(*events.borrow(), [format!("1|{WINDOW}|{SESSION}|8|back")]);
    drop(view);
    assert_eq!(click(&mut ui, button), 0);
    let (_peer, mut reopened, output) = mount();
    apply(&mut reopened, 4);
    assert!(!reopened.choose(&list, Choice::Pick(0)));
    assert!(output.borrow().is_empty());
}

#[test]
fn invalid_or_missing_delivery_revokes_back_and_results() {
    let mut v: serde_json::Value = serde_json::from_str(frame(4)).unwrap();
    v["rows"] = serde_json::json!(vec!["Static"; 65]);
    let f = frame(4);
    for bad in [
        None,
        Some(v.to_string()),
        Some(frame(1).to_owned()),
        Some(f.replace(WINDOW, SESSION)),
        Some(f.replace(SESSION, WINDOW)),
        Some(f.replace("Search", "\\n")),
        Some(f.replace("Search", &"X".repeat(257))),
        Some(f.replace("\"rows\"", "\"query\":\"\",\"rows\"")),
        Some(f.replace("\"rows\"", "\"empty\":null,\"rows\"")),
        Some(f.replace("\"rows\"", "\"empty\":\"No matching settings\",\"rows\"")),
        Some(f.to_owned() + &" ".repeat(32768)),
    ] {
        let (mut ui, mut view, events) = mount();
        let previous = frame(4).replace("revision\":4", "revision\":3");
        assert!(view.apply(3, Some(previous.as_bytes())));
        let list = view.suggestions().unwrap();
        let old = back(&ui);
        assert!(!view.apply(4, bad.as_deref().map(str::as_bytes)));
        assert!(view.suggestions().is_none());
        assert!(!view.choose(&list, Choice::Enter));
        assert_eq!(click(&mut ui, old), 0);
        assert!(!view.apply(4, Some(f.as_bytes())));
        assert!(events.borrow().is_empty());
    }
}

#[test]
fn requires_valid_identity_and_existing_regular_font_glyph() {
    let mut ui = Ui::new("Settings", "space.aven.component", 320., 48.);
    assert!(WindowsHeader::mount(&mut ui, "bad", SESSION, |_| true, |_| {}).is_none());
    assert!(WindowsHeader::mount(&mut ui, WINDOW, SESSION, |_| false, |_| {}).is_none());
    assert!(include_str!("../../icons/aven_font_icons.h").contains(r#"{L"arrow.left", L"\uF018""#));
}

#[test]
fn repeated_titles_still_emit_the_bound_index_and_stale_delivery_clears() {
    let (mut ui, mut view, events) = mount();
    let duplicate = frame(1).replace("Site exceptions", "Content blocking");
    assert!(view.apply(1, Some(duplicate.as_bytes())));
    let shown = view.suggestions().unwrap();
    assert_eq!(shown.rows()[0], shown.rows()[1]);
    assert!(view.choose(&shown, Choice::Pick(1)));
    apply(&mut view, 4);
    let live = view.suggestions().unwrap();
    let id = back(&ui);
    assert!(!view.apply(3, Some(frame(3).as_bytes())));
    assert!(!view.choose(&live, Choice::Enter));
    assert_eq!(click(&mut ui, id), 0);
    assert_eq!(*events.borrow(), [format!("1|{WINDOW}|{SESSION}|1|pick:1")]);
}

#[test]
fn paired_sidebar_leaves_detail_and_history_back_to_permanent_header() {
    use aven_settings_view::SettingsView;
    let (mut ui, mut header, events) = mount();
    let mut sidebar = SettingsView::mount_with_windows_header(
        &mut ui,
        WINDOW,
        "AAAAAAAA-BBBB-CCCC-DDDD-000000000002",
        |_| panic!("header click reached sidebar"),
    )
    .unwrap();
    let fixtures: serde_json::Value =
        serde_json::from_str(include_str!("fixtures/navigation-v1.json")).unwrap();
    let mut nav = fixtures[1]["frame"].clone();
    assert_eq!(nav["back"], "Back");
    batch(|| {
        assert!(sidebar.apply(1, Some(&serde_json::to_vec(&nav).unwrap())));
        apply(&mut header, 2);
    });
    let count = |ui: &Ui| ui.inspect().iter().filter(|n| n.label == "Back").count();
    assert_eq!(count(&ui), 1);
    let detail = back(&ui);
    nav.as_object_mut().unwrap().remove("back");
    nav["revision"] = 2.into();
    batch(|| {
        assert!(sidebar.apply(2, Some(&serde_json::to_vec(&nav).unwrap())));
        apply(&mut header, 4);
    });
    assert_eq!(count(&ui), 1);
    assert_eq!(click(&mut ui, detail), 0);
    let history = back(&ui);
    assert_eq!(click(&mut ui, history), 1);
    assert_eq!(*events.borrow(), [format!("1|{WINDOW}|{SESSION}|4|back")]);
    batch(|| {
        assert!(!sidebar.apply(3, None));
        assert!(!header.apply(5, None));
    });
    assert!(ui.inspect().iter().all(|n| n.label.is_empty()));
    assert!(header.suggestions().is_none());
}
