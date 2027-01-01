#[path = "support/menus.rs"]
pub mod menus;

use aven_settings_view::traffic::TrafficControl;
use eidos::{eidos_ui_event, Bytes, Ui};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const MENU: &str = "Default destination";
const UP: &str = "Move Rule Up";
const DOWN: &str = "Move Rule Down";
const REMOVE: &str = "Remove Rule";
type Events = Rc<RefCell<Vec<String>>>;

fn mount() -> (Ui, TrafficControl, Events) {
    let mut ui = Ui::new("Settings", "space.aven.component", 760., 530.);
    let events = Events::default();
    let output = events.clone();
    let view = TrafficControl::mount(&mut ui, WINDOW, SESSION, move |bytes| {
        output
            .borrow_mut()
            .push(String::from_utf8(bytes.to_vec()).unwrap());
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, events)
}

fn frame(revision: u64, style: &str) -> Value {
    json!({"version":1,"window":WINDOW,"session":SESSION,"revision":revision,"style":style,
        "spaces":["Work","Home"],"fallback":2,"canAdd":true,"canSave":true,
        "rules":[{"enabled":true,"match":"Host","pattern":"one.example","space":1},
                 {"enabled":false,"match":"URL contains","pattern":"two","space":0}]})
}

fn unavailable(revision: u64, style: &str) -> Value {
    json!({"version":1,"window":WINDOW,"session":SESSION,"revision":revision,"style":style,
        "spaces":[],"rules":[],"fallback":0,"canAdd":false,"canSave":false,"unavailable":"Reopen Traffic Control."})
}

fn id(ui: &Ui, label: &str, row: usize) -> u32 {
    let mut ids: Vec<_> = ui
        .inspect()
        .iter()
        .filter(|node| node.label == label)
        .map(|node| node.id)
        .collect();
    ids.sort_unstable();
    ids[row]
}
fn click(ui: &mut Ui, id: u32) {
    // SAFETY: the UI owns the synchronous synthetic event and no payload is read.
    unsafe {
        eidos_ui_event(ui, id, 0, Bytes::default(), 0);
    }
}

#[test]
fn summaries_and_actions_preserve_owner_order_and_consume_one_revision() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, events) = mount();
        for (i, (title, row, suffix)) in [
            ("Add Rule", 0, "add|1"),
            (UP, 1, "up|1"),
            (DOWN, 0, "down|0"),
            (REMOVE, 0, "remove|0"),
            (REMOVE, 1, "remove|1"),
            ("Cancel", 0, "cancel|1"),
            ("Save", 0, "save|1"),
        ]
        .into_iter()
        .enumerate()
        {
            let revision = i as u64 + 1;
            assert!(view.apply(
                revision,
                Some(frame(revision, style).to_string().as_bytes())
            ));
            let mut nodes = ui.inspect();
            nodes.sort_by_key(|n| n.id);
            for text in [
                "Traffic Control",
                "For all other links",
                if style == "mac" {
                    "Routing rules"
                } else {
                    "Links from other apps use the first matching rule."
                },
            ] {
                assert!(nodes.iter().any(|n| n.text == text));
            }
            let summary = [
                "Enabled",
                "Host",
                "one.example",
                "Home",
                "Disabled",
                "URL contains",
                "two",
                "Work",
            ];
            let labels: Vec<_> = nodes
                .iter()
                .map(|n| n.text.as_str())
                .filter(|t| summary.contains(t))
                .collect();
            assert_eq!(labels, summary);
            for blocked in [id(&ui, UP, 0), id(&ui, DOWN, 1)] {
                click(&mut ui, blocked);
            }
            assert!(events.borrow().is_empty());
            let action = id(&ui, title, row);
            let menu = id(&ui, MENU, 0);
            click(&mut ui, action);
            click(&mut ui, action);
            menus::pick(&mut ui, menu, 1);
            assert!(!view.reveal(revision));
            assert_eq!(
                events.take(),
                [format!("1|{WINDOW}|{SESSION}|{revision}|{suffix}")]
            );
        }
    }
}

#[test]
fn fallback_includes_glance_current_and_duplicate_space_names() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, events) = mount();
        for index in 0..4 {
            let revision = index as u64 + 1;
            let mut f = frame(revision, style);
            f["spaces"] = json!(["Work", "Work"]);
            f["fallback"] = json!((index + 1) % 4);
            f["rules"][0]["pattern"] = json!("");
            f["rules"][0]["match"] = json!("URL starts with");
            f["rules"][1]["match"] = json!("URL equals");
            assert!(view.apply(revision, Some(f.to_string().as_bytes())));
            let menu = id(&ui, MENU, 0);
            menus::pick(&mut ui, menu, 4);
            menus::pick(&mut ui, menu, (index + 1) % 4);
            assert!(events.borrow().is_empty());
            eidos::batch(|| {
                assert!(menus::pick(&mut ui, menu, index));
                assert!(!view.reveal(revision));
            });
            assert_eq!(
                events.take(),
                [format!("1|{WINDOW}|{SESSION}|{revision}|fallback|{index}")]
            );
        }
    }
}

#[test]
fn empty_rules_keep_options_but_unavailability_retires_everything_except_cancel() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, events) = mount();
        let mut single = frame(1, style);
        single["rules"].as_array_mut().unwrap().pop();
        assert!(view.apply(1, Some(single.to_string().as_bytes())));
        let remove = id(&ui, REMOVE, 0);
        assert_eq!(ui.inspect().iter().any(|n| n.label == UP), style == "mac");

        let mut empty = frame(2, style);
        empty["rules"] = json!([]);
        empty["canAdd"] = json!(false);
        empty["canSave"] = json!(false);
        assert!(view.apply(2, Some(empty.to_string().as_bytes())));
        let text = if style == "mac" {
            "No routing rules"
        } else {
            "No rules yet. Links use the default destination below."
        };
        assert!(ui.inspect().iter().any(|n| n.text == text));
        let menu = id(&ui, MENU, 0);
        let cancel = id(&ui, "Cancel", 0);
        for button in [remove, id(&ui, "Save", 0), id(&ui, "Add Rule", 0)] {
            click(&mut ui, button);
        }
        assert!(events.borrow().is_empty());
        assert!(view.apply(3, Some(unavailable(3, style).to_string().as_bytes())));
        let nodes = ui.inspect();
        assert!(nodes.iter().any(|n| n.text == "Reopen Traffic Control."));
        assert!(!nodes.iter().any(|n| n.text == text
            || [UP, DOWN, REMOVE, MENU, "Save", "Add Rule"].contains(&n.label.as_str())));
        menus::pick(&mut ui, menu, 0);
        click(&mut ui, cancel);
        assert!(events.borrow().is_empty());
        let current = id(&ui, "Cancel", 0);
        click(&mut ui, current);
        assert_eq!(events.take(), [format!("1|{WINDOW}|{SESSION}|3|cancel|1")]);
    }
}

#[test]
fn malformed_or_replayed_frames_revoke_controls() {
    let (mut ui, mut view, events) = mount();
    let mut revision = 0;
    for (key, value) in [
        ("window", json!(SESSION)),
        ("session", json!(WINDOW)),
        ("revision", json!(0)),
        ("version", json!(2)),
        ("style", json!("linux")),
        ("extra", json!(1)),
        ("unavailable", Value::Null),
        ("unavailable", json!("Locked")),
        ("spaces", json!([" ", "Home"])),
        ("spaces", json!(["Home", "a\nb"])),
        ("spaces", json!(vec!["a"; 4095])),
        ("spaces", json!(["Home", "é".repeat(2049)])),
        ("fallback", json!(4)),
        ("fallback", json!(-1)),
        ("canSave", json!(1)),
        ("canAdd", Value::Null),
        ("rules", json!([[true, "Host", "a", 0]])),
        (
            "rules",
            json!([{"enabled":true,"match":"host","pattern":"","space":1}]),
        ),
        (
            "rules",
            json!([{"enabled":true,"match":"Host","pattern":"a","space":2}]),
        ),
        (
            "rules",
            json!([{"enabled":true,"match":"Host","pattern":"a\n","space":1}]),
        ),
        (
            "rules",
            json!([{"enabled":true,"match":"Host","pattern":"a","space":1,"extra":0}]),
        ),
        (
            "rules",
            json!(vec![frame(1, "mac")["rules"][0].clone(); 4097]),
        ),
    ] {
        revision += 1;
        assert!(view.apply(
            revision,
            Some(frame(revision, "mac").to_string().as_bytes())
        ));
        let save = id(&ui, "Save", 0);
        revision += 1;
        let mut bad = frame(revision, "mac");
        bad[key] = value;
        assert!(
            !view.apply(revision, Some(bad.to_string().as_bytes())),
            "{key}"
        );
        click(&mut ui, save);
        assert!(!ui.inspect().iter().any(|n| n.label == "Cancel"));
        assert!(!view.apply(
            revision,
            Some(frame(revision, "mac").to_string().as_bytes())
        ));
    }
    for (key, value) in [
        ("spaces", json!(["Home"])),
        ("canSave", json!(true)),
        ("fallback", json!(1)),
        ("unavailable", json!(" ")),
    ] {
        revision += 1;
        let mut bad = unavailable(revision, "windows");
        bad[key] = value;
        assert!(!view.apply(revision, Some(bad.to_string().as_bytes())));
    }
    revision += 1;
    let mut large = frame(revision, "windows").to_string();
    large.push_str(&" ".repeat(1 << 20));
    assert!(!view.apply(revision, Some(large.as_bytes())));
    assert!(events.borrow().is_empty());
}
