use aven_library_view::{ArchiveView, RestoreIntent};
use eidos::{batch, eidos_ui_event, eidos_ui_updates, Bytes, Commands, Ui};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const FIRST: &str = "Restore 東京, archive.invalid · recent";
const LAST: &str = "Restore Archived Tab, archive.invalid · earlier";

fn fixture() -> Value {
    serde_json::from_str(include_str!("fixtures/archive-v1.json")).unwrap()
}

fn mount() -> (Ui, ArchiveView, Rc<RefCell<Vec<RestoreIntent>>>) {
    let mut ui = Ui::new("Library", "space.aven.component", 480., 600.);
    let events = Rc::new(RefCell::new(Vec::new()));
    let output = events.clone();
    let view = ArchiveView::mount(&mut ui, SESSION, move |i| output.borrow_mut().push(i)).unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, events)
}

fn apply(view: &mut ArchiveView, frame: &Value) -> bool {
    view.apply(
        frame["revision"].as_u64().unwrap(),
        Some(&serde_json::to_vec(frame).unwrap()),
        "No Matches",
        |t| {
            if t == 1700000000. {
                "recent".into()
            } else {
                "earlier".into()
            }
        },
    )
}

fn node(ui: &Ui, label: &str) -> u32 {
    ui.inspect()
        .into_iter()
        .find(|n| n.label == label)
        .unwrap()
        .id
}

fn click(ui: &mut Ui, id: u32) {
    // SAFETY: the test owns this UI and the empty payload is valid throughout dispatch.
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
        );
    }
}

fn updates<T>(ui: &mut Ui, read: impl Fn(&eidos::Command) -> Option<T>) -> Vec<T> {
    let mut result = Vec::new();
    let mut commands = Commands::default();
    // SAFETY: copy scalar updates before making any further call on the owned UI.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        if commands.len > 0 {
            for cmd in std::slice::from_raw_parts(commands.data, commands.len) {
                if let Some(value) = read(cmd) {
                    result.push(value);
                }
            }
        }
    }
    result
}

fn moves(ui: &mut Ui) -> Vec<(u32, u32)> {
    updates(ui, |cmd| (cmd.op == 4).then_some((cmd.id, cmd.index)))
}

fn availability(ui: &mut Ui) -> Vec<(u32, bool)> {
    // EIDOS_SET_APPEARANCE, with the enabled property explicitly supplied.
    updates(ui, |cmd| {
        (cmd.op == 5 && cmd.appearance.mask & (1 << 7) != 0)
            .then_some((cmd.id, cmd.appearance.enabled != 0))
    })
}

#[test]
fn swift_fixture_keeps_owner_order_identity_and_exact_restore_bytes() {
    let (mut ui, mut view, events) = mount();
    let mut data = fixture();
    let expected = data["intent"].as_str().unwrap().as_bytes().to_owned();
    let frame = &mut data["frame"];
    assert!(apply(&mut view, frame));
    let first = node(&ui, FIRST);
    let last = node(&ui, LAST);
    let disabled = node(&ui, "Restore Internal, settings · earlier · Unavailable");
    let parent = ui
        .inspect()
        .into_iter()
        .find(|n| n.id == first)
        .unwrap()
        .parent
        .unwrap();
    assert!(moves(&mut ui).contains(&(parent, 0)));
    click(&mut ui, disabled);
    assert!(events.borrow().is_empty());
    click(&mut ui, first);
    assert_eq!(events.borrow_mut().pop().unwrap().wire(), expected);
    frame["revision"] = json!(2);
    frame["rows"][0]["title"] = json!("Updated");
    frame["rows"].as_array_mut().unwrap().reverse();
    batch(|| {
        assert!(apply(&mut view, frame));
        click(&mut ui, first);
    });
    assert!(events.borrow().is_empty());
    assert_eq!(
        node(&ui, "Restore Updated, archive.invalid · recent"),
        first
    );
    assert_eq!(node(&ui, LAST), last);
    assert!(moves(&mut ui).contains(&(parent, 2)));
    click(&mut ui, first);
    assert_eq!(
        events.borrow_mut().pop().unwrap().wire(),
        format!("1|{SESSION}|2|AAAAAAAA-BBBB-CCCC-DDDD-000000000004").as_bytes()
    );
}

#[test]
fn restoring_empty_denial_and_dismissal_are_distinct() {
    let (mut ui, mut view, events) = mount();
    let mut frame = fixture()["frame"].take();
    assert!(apply(&mut view, &frame));
    let old = node(&ui, FIRST);
    frame["restoring"] = json!(true);
    frame["revision"] = json!(2);
    assert!(apply(&mut view, &frame));
    click(&mut ui, old);
    frame["revision"] = json!(3);
    frame["restoring"] = json!(false);
    let rows = frame["rows"].take();
    frame["rows"] = json!([]);
    assert!(apply(&mut view, &frame));
    assert!(ui.inspect().iter().any(|n| n.text == "No Matches"));
    click(&mut ui, old);
    assert!(!view.apply(4, None, "No Matches", |_| unreachable!()));
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.text.is_empty() && n.label.is_empty()));
    frame["revision"] = json!(5);
    frame["rows"] = rows;
    assert!(apply(&mut view, &frame));
    assert_ne!(node(&ui, FIRST), old);
    let current = node(&ui, FIRST);
    batch(|| {
        assert!(!view.apply(6, None, "No Matches", |_| unreachable!()));
        frame["revision"] = json!(7);
        assert!(apply(&mut view, &frame));
        click(&mut ui, current);
    });
    assert_ne!(node(&ui, FIRST), current);
    let active = node(&ui, FIRST);
    drop(view);
    click(&mut ui, active);
    assert!(events.borrow().is_empty());
}

#[test]
fn foreign_stale_and_malformed_frames_fail_closed() {
    let (mut ui, mut view, events) = mount();
    let mut frame = fixture()["frame"].take();
    let mut revision = 0;
    for (path, bad) in [
        ("/version", json!(2)),
        ("/session", frame["rows"][0]["id"].clone()),
        ("/rows/1/id", frame["rows"][0]["id"].clone()),
        ("/rows/0/id", json!("bad")),
        ("/rows/0/title", json!("https://archive.invalid/path")),
        ("/rows/0/host", json!("bad\0host")),
        ("/rows/0/host", json!("archive.invalid/secret")),
        ("/rows/0/enabled", json!(1)),
    ] {
        revision += 1;
        frame["revision"] = json!(revision);
        assert!(apply(&mut view, &frame));
        let old = node(&ui, FIRST);
        revision += 1;
        frame["revision"] = json!(revision);
        let mut invalid = frame.clone();
        *invalid.pointer_mut(path).unwrap() = bad;
        assert!(!apply(&mut view, &invalid));
        assert!(!apply(&mut view, &frame));
        assert!(ui
            .inspect()
            .iter()
            .all(|n| n.text.is_empty() && n.label.is_empty()));
        click(&mut ui, old);
    }
    assert!(events.borrow().is_empty());
    assert!(!view.apply(
        revision + 1,
        Some(&serde_json::to_vec(&frame).unwrap()),
        "No Matches",
        |_| unreachable!()
    ));
}

#[test]
fn first_enabled_restore_consumes_the_whole_revision_before_refresh() {
    let (mut ui, mut view, events) = mount();
    let mut frame = fixture()["frame"].take();
    assert!(apply(&mut view, &frame));
    let first = node(&ui, FIRST);
    let last = node(&ui, LAST);
    let disabled = node(&ui, "Restore Internal, settings · earlier · Unavailable");
    let initial = availability(&mut ui);
    assert!(initial.contains(&(disabled, false)));
    assert!(initial.contains(&(first, true)));
    assert!(initial.contains(&(last, true)));
    batch(|| {
        click(&mut ui, disabled);
        click(&mut ui, last);
        click(&mut ui, last);
        click(&mut ui, first);
    });
    let consumed = availability(&mut ui);
    assert!(consumed.contains(&(first, false)));
    assert!(consumed.contains(&(last, false)));
    click(&mut ui, first);
    assert_eq!(events.borrow().len(), 1);
    assert_eq!(
        events.borrow_mut().pop().unwrap().wire(),
        format!("1|{SESSION}|1|AAAAAAAA-BBBB-CCCC-DDDD-000000000002").as_bytes()
    );

    frame["revision"] = json!(2);
    frame["restoring"] = json!(true);
    assert!(apply(&mut view, &frame));
    click(&mut ui, last);
    click(&mut ui, first);
    assert!(events.borrow().is_empty());

    frame["revision"] = json!(3);
    frame["restoring"] = json!(false);
    assert!(apply(&mut view, &frame));
    assert_eq!(node(&ui, FIRST), first);
    assert_eq!(node(&ui, LAST), last);
    click(&mut ui, first);
    click(&mut ui, last);
    assert_eq!(events.borrow().len(), 1);
    assert_eq!(
        events.borrow()[0].wire(),
        format!("1|{SESSION}|3|AAAAAAAA-BBBB-CCCC-DDDD-000000000004").as_bytes()
    );
}

#[path = "support/search.rs"]
mod search;

#[path = "support/rail.rs"]
mod rail;
