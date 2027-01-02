#[path = "support/general.rs"]
mod general;

use aven_settings_view::{
    general::{GeneralPane, Heading, OptionalGroups},
    updates::Updates,
};
use eidos::{eidos_ui_event, eidos_ui_updates, Bytes, Commands, Ui};
use general::{groups, id, sessions};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const SWITCH: &str = "Download updates automatically";

fn ui() -> Ui {
    let ui = Ui::new("General", "space.aven.component", 480., 240.);
    ui.on_snapshot(|_| Ok(()));
    ui
}

fn frame(n: u64, action: &str) -> Value {
    json!({"version":1,"window":WINDOW,"session":SESSION,"revision":n,"automatic":false,"canAutomatic":true,"action":action,"canPerform":action!="none","status":if action=="none"{""}else{"Ready"}})
}

fn activate(ui: &mut Ui, id: u32, value: Option<bool>) -> bool {
    // SAFETY: synchronous event on this owned UI without a text payload.
    unsafe {
        eidos_ui_event(
            ui,
            id,
            if value.is_some() { 2 } else { 0 },
            Bytes::default(),
            u8::from(value.unwrap_or_default()),
        ) == 1
    }
}

fn assert_live(ui: &mut Ui, status: Option<u32>) {
    let mut commands = Commands::default();
    let mut live = vec![];
    // SAFETY: copy only scalar fields before any further calls on this UI.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        for i in 0..commands.len {
            let command = &*commands.data.add(i);
            assert!(!matches!(command.op, 13 | 59));
            if command.op == 66 {
                live.push(command.id);
            }
        }
    }
    assert_eq!(
        live,
        status
            .filter(|_| cfg!(windows))
            .into_iter()
            .collect::<Vec<_>>()
    );
}

#[test]
fn automatic_and_actions_respect_independent_permissions_and_share_one_edit() {
    let mut ui = ui();
    let events = Rc::new(RefCell::new(Vec::new()));
    let sink = events.clone();
    let mut view = Updates::mount(&mut ui, WINDOW, SESSION, move |e| {
        sink.borrow_mut().push(e.to_vec())
    })
    .unwrap();
    for (n, action, automatic, can_toggle, perform, suffix) in [
        (1, "none", false, true, false, "automatic|1"),
        (2, "check", true, true, false, "automatic|0"),
        (3, "check", true, false, true, "updates|check"),
        (4, "restart", false, false, false, ""),
        (5, "restart", true, true, true, "updates|restart"),
    ] {
        let mut data = frame(n, action);
        data["automatic"] = json!(automatic);
        data["canAutomatic"] = json!(can_toggle);
        data["canPerform"] = json!(perform);
        assert!(view.apply(n, Some(data.to_string().as_bytes())));
        let nodes = ui.inspect();
        let status = nodes
            .iter()
            .find(|node| node.text == "Ready")
            .map(|node| node.id);
        assert_eq!(status.is_some(), action != "none");
        assert_live(&mut ui, status);
        let toggle = nodes.iter().find(|node| node.label == SWITCH).unwrap().id;
        for (kind, label, title) in [
            ("check", "Check for updates", "Check for Updates"),
            ("restart", "Restart to update Aven", "Restart to Update"),
        ] {
            let button = nodes.iter().find(|node| node.label == label);
            assert_eq!(button.is_some(), kind == action);
            if let Some(button) = button {
                assert!(nodes
                    .iter()
                    .any(|node| node.text == title && node.parent == Some(button.id)));
                if !can_toggle {
                    assert!(!activate(&mut ui, toggle, Some(!automatic)));
                }
                assert_eq!(activate(&mut ui, button.id, None), perform);
                assert!(!activate(&mut ui, button.id, None));
            }
        }
        assert_eq!(
            activate(&mut ui, toggle, Some(!automatic)),
            can_toggle && !perform
        );
        if !suffix.is_empty() {
            assert_eq!(
                events.take(),
                [format!("1|{WINDOW}|{SESSION}|{n}|{suffix}").into_bytes()]
            );
        }
        assert!(events.borrow().is_empty());
    }
}

#[test]
fn invalid_updates_retire_previous_controls() {
    let mut ui = ui();
    let mut view = Updates::mount(&mut ui, WINDOW, SESSION, |_| panic!("unexpected edit")).unwrap();
    for (i, (action, key, value)) in [
        ("none", "canAutomatic", json!(false)),
        ("none", "canPerform", json!(true)),
        ("none", "status", json!("Extra")),
        ("check", "status", json!("")),
        ("restart", "status", json!("a\0b")),
        ("restart", "status", json!("é".repeat(2049))),
        ("check", "action", json!({"check":null})),
        ("check", "action", json!("install")),
        ("check", "automatic", json!(1)),
        ("check", "version", json!(2)),
        ("check", "session", json!(WINDOW)),
        ("check", "window", json!(SESSION)),
        ("check", "revision", json!(0)),
        ("check", "extra", json!(true)),
    ]
    .into_iter()
    .enumerate()
    {
        let n = i as u64 * 2 + 1;
        let mut valid = frame(n, "check");
        valid["status"] = json!("\n".repeat(4096));
        assert!(view.apply(n, Some(valid.to_string().as_bytes())));
        let mut bad = frame(n + 1, action);
        bad[key] = value;
        assert!(!view.apply(n + 1, Some(bad.to_string().as_bytes())));
        assert!(!view.apply(n + 1, Some(frame(n + 1, "none").to_string().as_bytes())));
        assert!(ui
            .inspect()
            .iter()
            .all(|node| node.label.is_empty() && node.text.is_empty()));
    }
}

#[test]
fn updates_require_a_unique_session_and_complete_frame() {
    for i in 3..=5 {
        assert!(sessions().with_updates(id(i)).is_none());
    }
    let scoped = || sessions().with_updates(id(2)).unwrap();
    assert!(scoped().with_updates(id(6)).is_none());
    assert!(scoped().with_transparency(id(2)).is_none());
    assert!(scoped().with_default_browser(id(2)).is_none());
    assert!(sessions()
        .with_transparency(id(2))
        .unwrap()
        .with_updates(id(2))
        .is_none());
    assert!(sessions()
        .with_default_browser(id(2))
        .unwrap()
        .with_updates(id(2))
        .is_none());
    let mut ui = ui();
    let mut pane = GeneralPane::mount(
        &mut ui,
        &id(1),
        scoped(),
        |_| {},
        |_| panic!("unexpected edit"),
    );
    for n in 1..=4 {
        let required = groups(n);
        let refs = required.each_ref().map(Vec::as_slice);
        let data = frame(n, "none").to_string();
        let valid = match n {
            2 => pane.apply(n, refs),
            _ => pane.publish(
                n,
                refs,
                OptionalGroups {
                    updates: Some(if n == 4 { b"{}" } else { data.as_bytes() }),
                    ..Default::default()
                },
            ),
        };
        assert_eq!(valid, n % 2 == 1);
        assert!(!pane.reveal(n - 1, Heading::Updates));
        assert_eq!(pane.reveal(n, Heading::Updates), valid);
        assert!(!pane.reveal(n, Heading::Updates));
        if !valid {
            assert!(ui
                .inspect()
                .iter()
                .all(|node| node.label.is_empty() && node.text.is_empty()));
        }
    }
}
