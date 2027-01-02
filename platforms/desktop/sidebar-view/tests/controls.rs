use aven_sidebar_view::{Action, Intent, SidebarView};
use eidos::{batch, eidos_ui_event, Bytes, Ui};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const DATA: &[u8] = include_bytes!("../../sidebar-ui/tests/fixtures/sidebar-v1.json");
const TOKEN: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000042";
const W: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000000";
const S: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";

fn id(number: usize) -> String {
    format!("AAAAAAAA-BBBB-CCCC-DDDD-{number:012}")
}

fn mount() -> (Ui, SidebarView, Rc<RefCell<Vec<Intent>>>) {
    let mut ui = Ui::new("Sidebar", "space.aven.component", 320., 720.);
    let events = Rc::new(RefCell::new(Vec::new()));
    let output = events.clone();
    let view = SidebarView::mount(&mut ui, move |intent| output.borrow_mut().push(intent));
    ui.on_snapshot(|_| Ok(()));
    assert!(view.apply(W, S, Some((TOKEN, DATA))));
    (ui, view, events)
}

fn node(ui: &Ui, label: &str) -> u32 {
    ui.inspect()
        .into_iter()
        .find(|n| n.label == label)
        .unwrap()
        .id
}

fn click(ui: &mut Ui, id: u32) -> i32 {
    let empty = Bytes {
        data: b"".as_ptr(),
        len: 0,
    };
    // SAFETY: this test owns the live UI on this thread and sends a synchronous empty click.
    unsafe { eidos_ui_event(ui, id, 0, empty, 0) }
}

#[test]
fn independent_controls_emit_scoped_actions() {
    let (mut ui, _view, events) = mount();
    let mut fixture = include_str!("fixtures/actions-v1.txt").lines();
    for (label, action) in [
        ("Essential Mail", Action::Activate(id(2))),
        ("Pinned", Action::Activate(id(3))),
        (
            "Folder Работа › 東京, Collapsed",
            Action::ToggleFolder(id(5)),
        ),
        ("📂 \"Notes\", In tab selection", Action::Activate(id(6))),
        ("New Tab", Action::NewTab),
        ("Regular", Action::Activate(id(7))),
        (
            "Split View, Left, In tab selection",
            Action::ActivatePane {
                split: id(10),
                tab: id(8),
            },
        ),
        (
            "Split View, Right, Active",
            Action::ActivatePane {
                split: id(10),
                tab: id(9),
            },
        ),
    ] {
        let target = node(&ui, label);
        assert_eq!(click(&mut ui, target), 1);
        let event = events.borrow_mut().pop().unwrap();
        assert_eq!(event.wire(), fixture.next().unwrap().as_bytes());
        assert_eq!(event.window, W);
        assert_eq!(event.space, S);
        assert!(event.action == action);
    }
    assert!(fixture.next().is_none());
    assert!(events.borrow().is_empty());
}

#[test]
fn moving_and_renaming_retains_controls_and_reacts_to_selection() {
    let (mut ui, view, events) = mount();
    let regular = node(&ui, "Regular");
    let pane = node(&ui, "Split View, Left, In tab selection");
    let folder = node(&ui, "Folder Работа › 東京, Collapsed");
    let mut data: Value = serde_json::from_slice(DATA).unwrap();
    let rows = data["rows"].as_array_mut().unwrap();
    rows[3]["folder"]["collapsed"] = json!(false);
    rows[7]["regular"]["tab"]["title"] = json!("Renamed");
    rows[8]["split"]["panes"][1]["active"] = json!(false);
    rows[8]["split"]["panes"][0]["active"] = json!(true);
    rows[8]["split"]["panes"].as_array_mut().unwrap().reverse();
    rows.swap(7, 8);
    assert!(view.apply(W, S, Some((TOKEN, &serde_json::to_vec(&data).unwrap()))));
    assert_eq!(node(&ui, "Renamed"), regular);
    assert_eq!(node(&ui, "Folder Работа › 東京, Expanded"), folder);
    assert_eq!(
        node(&ui, "Split View, Left, Active, in tab selection"),
        pane
    );
    assert!(ui.inspect().iter().any(|n| n.text == "Renamed"));
    assert!(!ui.inspect().iter().any(|n| n.text == "Regular"));
    assert_eq!(click(&mut ui, pane), 1);
    assert!(
        events.borrow()[0].action
            == Action::ActivatePane {
                split: id(10),
                tab: id(8)
            }
    );
}

#[test]
fn rejected_input_clears_rows_and_retires_old_clicks() {
    let (mut ui, view, events) = mount();
    for (window, space, bytes) in [
        (W, S, None),
        (W, S, Some(&b"{"[..])),
        (S, S, Some(DATA)),
        (W, W, Some(DATA)),
    ] {
        let target = node(&ui, "Regular");
        batch(|| {
            assert!(!view.apply(window, space, bytes.map(|b| (TOKEN, b))));
            let _ = click(&mut ui, target);
        });
        assert!(ui
            .inspect()
            .iter()
            .all(|n| n.label.is_empty() && n.text.is_empty()));
        assert_eq!(click(&mut ui, target), 0);
        assert!(view.apply(W, S, Some((TOKEN, DATA))));
        assert_ne!(node(&ui, "Regular"), target);
        assert!(events.borrow().is_empty());
    }
}

#[test]
fn same_ids_in_a_new_scope_cannot_reuse_the_old_target() {
    let (mut ui, view, events) = mount();
    let old = node(&ui, "New Tab");
    let mut data: Value = serde_json::from_slice(DATA).unwrap();
    data["space"] = json!(id(99));
    assert!(view.apply(
        W,
        &id(99),
        Some((TOKEN, &serde_json::to_vec(&data).unwrap()))
    ));
    let new = node(&ui, "New Tab");
    assert_ne!(old, new);
    assert_eq!(click(&mut ui, old), 0);
    assert!(events.borrow().is_empty());
    assert_eq!(click(&mut ui, new), 1);
    assert_eq!(events.borrow()[0].space, id(99));
}

#[test]
fn batched_revocation_and_restore_retires_same_scope_controls() {
    let (mut ui, view, events) = mount();
    let old = node(&ui, "Regular");
    batch(|| {
        assert!(!view.apply(W, S, None));
        assert!(view.apply(W, S, Some((TOKEN, DATA))));
        let _ = click(&mut ui, old);
    });
    assert_ne!(node(&ui, "Regular"), old);
    assert_eq!(click(&mut ui, old), 0);
    assert!(events.borrow().is_empty());
}

#[test]
fn duplicates_and_blank_titles_have_independent_named_targets() {
    let (mut ui, view, events) = mount();
    let mut data: Value = serde_json::from_slice(DATA).unwrap();
    let regular = node(&ui, "Regular");
    let pin = node(&ui, "Pinned");
    data["rows"][7]["regular"]["tab"]["title"] = json!("Pinned");
    data["rows"][0]["essential"]["tab"]["title"] = json!("  ");
    assert!(view.apply(W, S, Some((TOKEN, &serde_json::to_vec(&data).unwrap()))));
    assert_eq!(
        ui.inspect().iter().filter(|n| n.label == "Pinned").count(),
        2
    );
    let _ = node(&ui, "Essential Untitled Tab");
    assert_eq!(click(&mut ui, pin), 1);
    assert_eq!(click(&mut ui, regular), 1);
    assert!(events.borrow()[0].action == Action::Activate(id(3)));
    assert!(events.borrow()[1].action == Action::Activate(id(7)));
}

#[test]
fn removed_panes_and_a_retired_mount_are_inert() {
    let (mut ui, view, events) = mount();
    let pane = node(&ui, "Split View, Right, Active");
    let regular = node(&ui, "Regular");
    let mut data: Value = serde_json::from_slice(DATA).unwrap();
    data["rows"].as_array_mut().unwrap().pop();
    assert!(view.apply(W, S, Some((TOKEN, &serde_json::to_vec(&data).unwrap()))));
    assert_eq!(click(&mut ui, pane), 0);
    assert_eq!(node(&ui, "Regular"), regular);
    drop(view);
    assert_eq!(click(&mut ui, regular), 0);
    assert!(events.borrow().is_empty());
}

#[test]
fn a_new_binding_token_updates_retained_callbacks_and_rejects_old_clicks_in_flight() {
    let (mut ui, view, events) = mount();
    let regular = node(&ui, "Regular");
    batch(|| {
        assert!(view.apply(W, S, Some((&id(43), DATA))));
        let _ = click(&mut ui, regular);
    });
    assert!(events.borrow().is_empty());
    assert_eq!(node(&ui, "Regular"), regular);
    assert_eq!(click(&mut ui, regular), 1);
    let bytes = events.borrow()[0].wire();
    assert_eq!(
        bytes,
        format!("1|{W}|{S}|{}|tab|{}", id(43), id(7)).as_bytes()
    );
    assert!(!view.apply(W, S, Some(("invalid", DATA))));
    assert_eq!(click(&mut ui, regular), 0);
}

#[path = "support/artwork.rs"]
mod artwork;

#[path = "support/clear.rs"]
mod clear;

#[path = "support/essentials.rs"]
mod essentials;

#[path = "support/folder.rs"]
mod folder;

#[path = "support/new_tab.rs"]
mod new_tab;
