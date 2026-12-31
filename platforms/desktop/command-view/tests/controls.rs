use aven_command_ui::CommandRows;
use aven_command_view::{Action, CommandView, Intent};
use eidos::{batch, eidos_ui_event, eidos_ui_updates, Bytes, Commands, DesignTokens, Ui};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const OTHER: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const DATA: &str = include_str!("../../command-ui/tests/fixtures/command-v1.json");

fn frame(index: usize) -> Value {
    serde_json::from_str::<Vec<Value>>(DATA)
        .unwrap()
        .remove(index)
}

fn mount() -> (Ui, CommandView, Rc<RefCell<Vec<Intent>>>) {
    let mut ui = Ui::new("Commands", "space.aven.component", 640., 360.);
    let events = Rc::new(RefCell::new(Vec::new()));
    let output = events.clone();
    let view = CommandView::mount(&mut ui, SESSION, move |i| output.borrow_mut().push(i)).unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, events)
}

fn apply(view: &mut CommandView, data: &Value) -> bool {
    view.apply(
        data["revision"].as_u64().unwrap(),
        Some(&serde_json::to_vec(data).unwrap()),
    )
}

fn node(ui: &Ui, label: &str) -> u32 {
    ui.inspect().iter().find(|n| n.label == label).unwrap().id
}

fn parent(ui: &Ui, id: u32) -> u32 {
    ui.inspect()
        .iter()
        .find(|n| n.id == id)
        .unwrap()
        .parent
        .unwrap()
}

fn click(ui: &mut Ui, id: u32) -> i32 {
    // SAFETY: the synthetic UI lives on this thread and the empty click is synchronous.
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

#[derive(Default)]
struct Changes {
    moved: Vec<(u32, u32)>,
    selected: Vec<(u32, bool)>,
    enabled: Vec<(u32, bool)>,
}

fn changes(ui: &mut Ui) -> Changes {
    let mut commands = Commands::default();
    let mut result = Changes::default();
    // SAFETY: read the owned UI's output before any subsequent call. Copy only scalar fields.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        if commands.len != 0 {
            for c in std::slice::from_raw_parts(commands.data, commands.len) {
                match c.op {
                    4 => result.moved.push((c.id, c.index)), // EIDOS_MOVE
                    5 if c.appearance.mask & (1 << 7) != 0 => {
                        result.enabled.push((c.id, c.appearance.enabled != 0));
                    }
                    35 => result.selected.push((c.id, c.checked != 0)), // EIDOS_SET_LIST_ITEM
                    _ => {}
                }
            }
        }
    }
    result
}

#[test]
fn distinct_groups_emit_only_scoped_opaque_actions() {
    let (mut ui, mut view, events) = mount();
    let data = serde_json::to_vec(&frame(0)).unwrap();
    let mut model = CommandRows::new(SESSION).unwrap();
    assert!(model.replace(1, Some(&data)));
    let rows = model.rows().unwrap();
    assert!(view.apply(1, Some(&data)));
    let result = node(&ui, "New Document");
    let site = node(&ui, "東京, https://example.test/news, Frequent site");
    assert_ne!(
        parent(&ui, parent(&ui, result)),
        parent(&ui, parent(&ui, site))
    );
    assert_eq!(click(&mut ui, result), 1);
    assert_eq!(click(&mut ui, site), 1);
    let emitted = events.borrow();
    assert_eq!(emitted.len(), 2);
    assert!(emitted
        .iter()
        .all(|i| i.session.as_ref() == SESSION && i.revision == 1));
    assert!(emitted[0].action == Action::Result(rows.list[0].handle));
    assert!(emitted[1].action == Action::Frequent(rows.frequent[0].handle));
}

#[test]
fn reordered_controls_keep_identity_and_follow_the_new_selection() {
    let (mut ui, mut view, events) = mount();
    let mut data = frame(0);
    let extra = json!({"handle": 7, "title":"Other", "detail":"", "hint":"Open", "selected":false,"enabled":true});
    data["list"].as_array_mut().unwrap().push(extra);
    assert!(apply(&mut view, &data));
    let first = node(&ui, "New Document");
    let second = node(&ui, "Other, Open");
    let old = changes(&mut ui);
    assert!(old.selected.contains(&(first, true)));
    assert!(old.selected.contains(&(second, false)));
    data["revision"] = json!(2);
    data["list"][0]["selected"] = json!(false);
    data["list"][1]["selected"] = json!(true);
    data["list"][1]["title"] = json!("Renamed");
    data["list"].as_array_mut().unwrap().reverse();
    batch(|| {
        assert!(apply(&mut view, &data));
        let _ = click(&mut ui, second);
    });
    assert!(events.borrow().is_empty());
    assert_eq!(node(&ui, "New Document"), first);
    assert_eq!(node(&ui, "Renamed, Open"), second);
    assert!(!ui.inspect().iter().any(|n| n.text == "Other"));
    let new = changes(&mut ui);
    assert!(new.selected.contains(&(first, false)));
    assert!(new.selected.contains(&(second, true)));
    assert!(new.moved.contains(&(parent(&ui, second), 0)));
    assert!(new.moved.contains(&(parent(&ui, first), 1)));
    assert_eq!(click(&mut ui, second), 1);
    assert_eq!(events.borrow()[0].revision, 2);
}

#[test]
fn selected_disabled_result_cannot_emit_and_retired_targets_disappear() {
    let (mut ui, mut view, events) = mount();
    assert!(apply(&mut view, &frame(0)));
    let old = node(&ui, "New Document");
    assert!(apply(&mut view, &frame(1)));
    let disabled = node(&ui, "unsupported:example, Cannot Open Address");
    let update = changes(&mut ui);
    assert!(update.selected.contains(&(disabled, true)));
    assert!(update.enabled.contains(&(disabled, false)));
    assert_eq!(click(&mut ui, disabled), 0);
    let mut tokens = DesignTokens::new();
    tokens.set("list-item/gap", 16.);
    ui.set_tokens(tokens).unwrap();
    assert_eq!(click(&mut ui, disabled), 0);
    assert_eq!(click(&mut ui, old), 0);
    assert!(events.borrow().is_empty());
}

#[test]
fn rejection_clear_and_drop_invalidate_callbacks_before_batch_flush() {
    let (mut ui, mut view, events) = mount();
    let mut data = frame(0);
    assert!(apply(&mut view, &data));
    for revision in [2, 4, 6, 8] {
        let old = node(&ui, "New Document");
        batch(|| {
            let mut wrong = data.clone();
            wrong["revision"] = json!(revision);
            wrong["session"] = json!(OTHER);
            let accepted = match revision {
                2 => apply(&mut view, &wrong),
                4 => view.apply(4, None),
                6 => view.apply(6, Some(b"{")),
                _ => apply(&mut view, &data),
            };
            assert!(!accepted);
            let _ = click(&mut ui, old);
            data["revision"] = json!(revision + 1);
            assert!(apply(&mut view, &data));
            let _ = click(&mut ui, old);
        });
        assert_ne!(node(&ui, "New Document"), old);
        assert_eq!(click(&mut ui, old), 0);
    }
    let old = node(&ui, "New Document");
    batch(|| {
        drop(view);
        let _ = click(&mut ui, old);
    });
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.label.is_empty() && n.text.is_empty()));
    assert!(events.borrow().is_empty());
}

#[test]
fn frequent_only_and_enabled_updates_reuse_the_existing_tile() {
    let (mut ui, mut view, events) = mount();
    let mut data = frame(0);
    data["list"] = json!([]);
    assert!(apply(&mut view, &data));
    let id = node(&ui, "東京, https://example.test/news, Frequent site");
    assert!(changes(&mut ui).selected.contains(&(id, false)));
    for (revision, enabled) in [(2, false), (3, true)] {
        data["revision"] = json!(revision);
        data["frequent"][0]["enabled"] = json!(enabled);
        assert!(apply(&mut view, &data));
        assert_eq!(
            node(&ui, "東京, https://example.test/news, Frequent site"),
            id
        );
        assert!(changes(&mut ui).enabled.contains(&(id, enabled)));
        assert_eq!(click(&mut ui, id), i32::from(enabled));
    }
    let emitted = events.borrow();
    assert_eq!(emitted.len(), 1);
    assert_eq!(emitted[0].revision, 3);
    assert!(matches!(emitted[0].action, Action::Frequent(_)));
}

#[test]
fn denial_removes_visible_text_and_labels_from_both_groups() {
    let (mut ui, mut view, events) = mount();
    assert!(apply(&mut view, &frame(0)));
    let result = node(&ui, "New Document");
    let site = node(&ui, "東京, https://example.test/news, Frequent site");
    assert!(!view.apply(2, None));
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.label.is_empty() && n.text.is_empty()));
    assert_eq!(click(&mut ui, result), 0);
    assert_eq!(click(&mut ui, site), 0);
    assert!(events.borrow().is_empty());
}
