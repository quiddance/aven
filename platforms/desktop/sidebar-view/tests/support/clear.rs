use super::*;
use eidos::{eidos_ui_focus, eidos_ui_updates, Commands};

const LABEL: &str = "Clear Tabs in Work";

fn grant(style: &str, n: usize, enabled: bool) -> Value {
    json!({"version":1,"window":W,"space":S,"presentation":id(n),"style":style,"name":"Work","enabled":enabled})
}

fn apply(view: &SidebarView, n: usize, grant: &Value) -> bool {
    view.apply_with_clear(W, S, Some((&id(n), DATA, grant.to_string().as_bytes())))
}

#[test]
fn revealed_clear_is_scoped_to_one_divider_and_keeps_the_other_controls() {
    for (style, glyph) in [("mac", "\u{F012}"), ("windows", "\u{F1CB}")] {
        let (mut ui, view, events) = mount();
        let neighbors = |ui: &Ui| ["Pinned", "New Tab", "Regular"].map(|label| node(ui, label));
        let before = neighbors(&ui);
        assert!(apply(&view, 101, &grant(style, 101, true)));
        let button = node(&ui, LABEL);
        let nodes = ui.inspect();
        assert_eq!(
            nodes
                .iter()
                .filter(|n| n.label == LABEL && n.kind == 15)
                .count(),
            1
        );
        assert!(nodes.iter().any(|n| n.text == glyph));
        assert!(nodes.iter().any(|n| n.text == "Clear"));
        assert_eq!(neighbors(&ui), before);
        let mut commands = Commands::default();
        let focus = [1u32.to_le_bytes(), button.to_le_bytes(), 0u32.to_le_bytes()].concat();
        // SAFETY: inspect this owned root's updates before the next event. The
        // focus snapshot lives until the synchronous call returns.
        unsafe {
            assert_eq!(eidos_ui_updates(&mut ui, &mut commands), 1);
            assert!(!commands.data.is_null());
            let updates = std::slice::from_raw_parts(commands.data, commands.len);
            if style == "mac" {
                assert!(updates
                    .iter()
                    .any(|c| c.id == button && c.op == 50 && c.parent == 140));
            }
            for hovered in [1, 0] {
                assert_eq!(
                    eidos_ui_event(&mut ui, button, 4, Bytes::default(), hovered),
                    1
                );
            }
            assert_eq!(
                eidos_ui_focus(
                    &mut ui,
                    Bytes {
                        data: focus.as_ptr(),
                        len: focus.len()
                    }
                ),
                1
            );
        }
        assert!(events.borrow().is_empty());
        batch(|| {
            click(&mut ui, button);
            click(&mut ui, button);
            click(&mut ui, before[1]);
        });
        let actions = events.take();
        assert_eq!(actions.len(), 1);
        assert_eq!(
            actions[0].wire(),
            format!("1|{W}|{S}|{}|clear", id(101)).as_bytes()
        );
        assert!(view.apply(W, S, Some((&id(102), DATA))));
        assert_eq!(neighbors(&ui), before);
        assert!(!ui.inspect().iter().any(|n| n.label == LABEL));
        click(&mut ui, button);
        click(&mut ui, before[1]);
        assert_eq!(
            events.take()[0].wire(),
            format!("1|{W}|{S}|{}|new", id(102)).as_bytes()
        );
    }
}

#[test]
fn disabled_replaced_and_revoked_grants_cannot_clear() {
    let (mut ui, view, events) = mount();
    assert!(apply(&view, 101, &grant("windows", 101, false)));
    let disabled = node(&ui, LABEL);
    click(&mut ui, disabled);
    assert!(events.borrow().is_empty());
    assert!(apply(&view, 102, &grant("windows", 102, true)));
    let old = node(&ui, LABEL);
    batch(|| {
        assert!(apply(&view, 103, &grant("windows", 103, true)));
        click(&mut ui, old);
    });
    assert!(events.borrow().is_empty());
    let button = node(&ui, LABEL);
    let new = node(&ui, "New Tab");
    batch(|| {
        click(&mut ui, new);
        click(&mut ui, button);
    });
    let actions = events.take();
    assert_eq!(actions.len(), 1);
    assert!(actions[0].action == Action::NewTab);
    assert!(!apply(&view, 103, &grant("windows", 103, true)));
    assert!(apply(&view, 104, &grant("mac", 104, true)));
    let current = node(&ui, LABEL);
    batch(|| {
        assert!(!view.apply_with_clear(W, S, None));
        click(&mut ui, current);
    });
    assert!(events.borrow().is_empty());
    assert!(!ui.inspect().iter().any(|n| n.label == LABEL));
}

#[test]
fn malformed_grants_and_misplaced_dividers_fail_closed() {
    let (ui, view, _) = mount();
    for (field, value) in [
        ("version", json!(2)),
        ("space", json!(W)),
        ("window", json!(S)),
        ("presentation", json!(id(102))),
        ("style", json!("linux")),
        ("enabled", Value::Null),
        ("name", json!(" ")),
        ("name", json!("bad\n")),
        ("name", json!("é".repeat(2049))),
        ("extra", json!(0)),
    ] {
        let mut invalid = grant("mac", 101, true);
        invalid[field] = value;
        assert!(!apply(&view, 101, &invalid));
        assert!(!ui
            .inspect()
            .iter()
            .any(|n| n.label.starts_with("Clear Tabs")));
    }
    let mut rows: Value = serde_json::from_slice(DATA).unwrap();
    rows["rows"].as_array_mut().unwrap().swap(5, 6);
    assert!(!view.apply_with_clear(
        W,
        S,
        Some((
            &id(101),
            rows.to_string().as_bytes(),
            grant("mac", 101, true).to_string().as_bytes()
        ))
    ));
}
