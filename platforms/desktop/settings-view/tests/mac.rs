use aven_settings_view::header::{MacEvent, MacSearch};
use eidos::{batch, eidos_ui_event, Bytes, Ui};
use std::{cell::RefCell, rc::Rc};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000003";
const DATA: &str = include_str!("fixtures/search-v1.jsonl");
const FIELD: &str = "Find a setting";
type Log = Rc<RefCell<Vec<String>>>;

fn mount() -> (Ui, MacSearch, Log) {
    let mut ui = Ui::new("Settings", "space.aven.component", 440., 48.);
    let log = Log::default();
    let sink = log.clone();
    let obs = log.clone();
    let view = MacSearch::mount(
        &mut ui,
        WINDOW,
        SESSION,
        move |bytes| {
            sink.borrow_mut()
                .push(String::from_utf8(bytes.to_vec()).unwrap())
        },
        move |rev, event| {
            let tag = match event {
                MacEvent::Edit(value) => {
                    assert!(value.starts_with("synthetic"));
                    "edit"
                }
                MacEvent::Escape => "escape",
                MacEvent::OpenChanged(true) => "open",
                MacEvent::OpenChanged(false) => "closed",
            };
            obs.borrow_mut().push(format!("{rev}:{tag}"));
        },
    )
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, log)
}
fn apply(view: &mut MacSearch, rev: u64) {
    assert!(view.apply(
        rev,
        Some(DATA.lines().nth(rev as usize - 1).unwrap().as_bytes())
    ));
}
fn find(ui: &Ui, label: &str) -> Option<u32> {
    ui.inspect()
        .iter()
        .find(|n| n.label == label || n.text == label)
        .map(|n| n.id)
}
fn send(ui: &mut Ui, id: u32, kind: u32, bytes: &[u8], phase: u8) -> i32 {
    // SAFETY: synthetic input and root stay live throughout synchronous dispatch.
    unsafe {
        eidos_ui_event(
            ui,
            id,
            kind,
            Bytes {
                data: bytes.as_ptr(),
                len: bytes.len(),
            },
            phase,
        )
    }
}
fn popup(ui: &mut Ui, id: u32, kind: u32, revision: u64, index: u32) {
    // Eidos list revision is independent of the Swift frame revision.
    let mut bytes = revision.to_le_bytes().to_vec();
    bytes.extend(index.to_le_bytes());
    assert_eq!(send(ui, id, kind, &bytes, 0), 1);
}

#[test]
fn explicit_open_preview_replacement_and_activation() {
    let (mut ui, mut view, log) = mount();
    assert_eq!(find(&ui, FIELD), None);
    apply(&mut view, 1);
    let id = find(&ui, FIELD).unwrap();
    assert_eq!(find(&ui, "Back"), None);
    popup(&mut ui, id, 10, 1, 1);
    popup(&mut ui, id, 8, 1, 1);
    batch(|| {
        apply(&mut view, 4);
        popup(&mut ui, id, 9, 1, 1);
    });
    assert_eq!(find(&ui, FIELD), Some(id));
    assert_eq!(*log.borrow(), ["1:open"]);
    popup(&mut ui, id, 9, 2, 1);
    assert_eq!(
        *log.borrow(),
        [
            "1:open".to_owned(),
            format!("1|{WINDOW}|{SESSION}|4|pick:1")
        ]
    );
    assert!(find(&ui, FIELD).is_none());
    assert!(!view.apply(5, None));
    send(&mut ui, id, 1, b"synthetic", 0);
    assert_eq!(log.borrow().len(), 2);
}

#[test]
fn bare_enter_needs_an_open_selectable_list() {
    let (mut ui, mut view, log) = mount();
    apply(&mut view, 2);
    let id = find(&ui, FIELD).unwrap();
    send(&mut ui, id, 3, b"", 0);
    apply(&mut view, 3);
    send(&mut ui, id, 3, b"", 0);
    apply(&mut view, 4);
    assert_eq!(send(&mut ui, id, 3, b"", 0), 1);
    assert_eq!(*log.borrow(), [format!("1|{WINDOW}|{SESSION}|4|enter")]);
    assert!(find(&ui, FIELD).is_none());
}

#[test]
fn popup_close_preserves_editor_and_escape_after_edits_retires_it() {
    let (mut ui, mut view, log) = mount();
    apply(&mut view, 4);
    let id = find(&ui, FIELD).unwrap();
    let back = find(&ui, "Back").unwrap();
    popup(&mut ui, id, 10, 1, 0);
    send(&mut ui, id, 3, b"", 0);
    assert_eq!(send(&mut ui, id, 1, b"synthetic", 1), 1);
    assert_eq!(*log.borrow(), ["4:closed"]);
    assert_eq!(send(&mut ui, id, 1, b"synthetic", 2), 1);
    send(&mut ui, back, 0, b"", 0);
    assert_eq!(find(&ui, "Back"), None);
    assert_eq!(send(&mut ui, id, 1, b"synthetic2", 0), 1);
    popup(&mut ui, id, 11, 2, 0);
    assert_eq!(*log.borrow(), ["4:closed", "4:edit", "4:edit", "4:escape"]);
    assert!(find(&ui, FIELD).is_none());
    assert!(!view.apply(5, Some(DATA.lines().last().unwrap().as_bytes())));
}

#[test]
fn contextual_back_and_explicit_or_invalid_teardown() {
    let (mut ui, mut view, log) = mount();
    apply(&mut view, 2);
    let old = find(&ui, "Back").unwrap();
    batch(|| {
        apply(&mut view, 3);
        send(&mut ui, old, 0, b"", 0);
    });
    let current = find(&ui, "Back").unwrap();
    assert_ne!(old, current);
    assert_eq!(send(&mut ui, current, 0, b"", 0), 1);
    assert_eq!(*log.borrow(), [format!("1|{WINDOW}|{SESSION}|3|back")]);
    assert!(find(&ui, FIELD).is_none());
    for clear in [true, false] {
        let (mut ui, mut view, log) = mount();
        apply(&mut view, 1);
        let id = find(&ui, FIELD).unwrap();
        if clear {
            view.dismiss();
        } else {
            assert!(!view.apply(2, Some(b"{}")));
        }
        assert!(find(&ui, FIELD).is_none());
        send(&mut ui, id, 1, b"synthetic", 0);
        assert!(log.borrow().is_empty());
    }
}

#[test]
fn reopened_editor_never_accepts_retired_input() {
    let (mut ui, mut old, log) = mount();
    apply(&mut old, 1);
    let stale = find(&ui, FIELD).unwrap();
    old.dismiss();
    let session = "AAAAAAAA-BBBB-CCCC-DDDD-000000000004";
    let mut next = MacSearch::mount(
        &mut ui,
        WINDOW,
        session,
        |_| panic!("unexpected action"),
        |_, _| panic!("unexpected observation"),
    )
    .unwrap();
    assert!(next.apply(
        1,
        Some(
            DATA.lines()
                .next()
                .unwrap()
                .replace(SESSION, session)
                .as_bytes()
        )
    ));
    let current = find(&ui, FIELD).unwrap();
    assert_ne!(stale, current);
    send(&mut ui, stale, 1, b"synthetic", 0);
    send(&mut ui, stale, 3, b"", 0);
    send(&mut ui, stale, 9, &[0; 12], 0);
    assert_eq!(find(&ui, FIELD), Some(current));
    assert!(log.borrow().is_empty());
    drop(next);
    assert_eq!(find(&ui, FIELD), None);
}
