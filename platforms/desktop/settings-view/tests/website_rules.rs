#[path = "support/menus.rs"]
pub mod menus;

use aven_settings_view::website_rules::WebsiteRules;
use eidos::{eidos_ui_event, Bytes, Ui};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const PICKER: &str = "Profile for b.example";
const REMOVE: &str = "Remove rule for b.example";
type Events = Rc<RefCell<Vec<String>>>;

fn mount() -> (Ui, WebsiteRules, Events) {
    let mut ui = Ui::new("Settings", "space.aven.component", 580., 430.);
    let events = Events::default();
    let output = events.clone();
    let view = WebsiteRules::mount(&mut ui, WINDOW, SESSION, move |bytes| {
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
        "profiles":["Work|1","Work|1"],"rules":[{"host":"a.example","selected":0},{"host":"b.example","selected":1}]})
}

fn id(ui: &Ui, label: &str) -> u32 {
    ui.inspect()
        .iter()
        .find(|node| node.label == label)
        .unwrap_or_else(|| panic!("missing {label}"))
        .id
}

fn click(ui: &mut Ui, id: u32) {
    // SAFETY: the synthetic UI owns the synchronous event and no payload is read.
    unsafe {
        eidos_ui_event(ui, id, 0, Bytes::default(), 0);
    }
}

#[test]
fn duplicate_labels_preserve_selection_and_actions_are_scoped_and_single_use() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, events) = mount();
        assert!(view.apply(1, Some(frame(1, style).to_string().as_bytes())));
        for text in [
            "Website Profiles",
            "Open a website with a specific profile in any Space. Rules match the exact host.",
            "a.example",
            "b.example",
        ] {
            assert!(ui.inspect().iter().any(|n| n.text == text));
        }
        let menu = id(&ui, PICKER);
        let remove = id(&ui, REMOVE);
        let done = id(&ui, "Done");
        menus::pick(&mut ui, menu, 2);
        menus::pick(&mut ui, menu, 1);
        assert!(events.borrow().is_empty());
        eidos::batch(|| {
            assert!(menus::pick(&mut ui, menu, 0));
            assert!(!view.reveal(1));
        });
        click(&mut ui, remove);
        click(&mut ui, done);
        assert_eq!(
            events.take(),
            [format!("1|{WINDOW}|{SESSION}|1|profile|1:0")]
        );

        assert!(view.apply(2, Some(frame(2, style).to_string().as_bytes())));
        assert!(view.reveal(2));
        assert!(!view.reveal(2));
        click(&mut ui, remove);
        click(&mut ui, done);
        menus::pick(&mut ui, menu, 1);
        assert!(events.borrow().is_empty());
        let current = id(&ui, REMOVE);
        click(&mut ui, current);
        click(&mut ui, current);
        assert_eq!(events.take(), [format!("1|{WINDOW}|{SESSION}|2|remove|1")]);

        let mut empty = frame(3, style);
        empty["rules"] = json!([]);
        empty["profiles"] = json!([]);
        assert!(view.apply(3, Some(empty.to_string().as_bytes())));
        assert!(ui
            .inspect()
            .iter()
            .any(|n| n.text == "No website profiles assigned"));
        assert!(!ui
            .inspect()
            .iter()
            .any(|n| n.label == PICKER || n.label == REMOVE));
        let done = id(&ui, "Done");
        click(&mut ui, done);
        click(&mut ui, done);
        assert_eq!(events.take(), [format!("1|{WINDOW}|{SESSION}|3|done|1")]);
    }
}

#[test]
fn invalid_replacements_retire_old_rows_and_reject_replay() {
    let (mut ui, mut view, events) = mount();
    let rules = |count: usize| {
        Value::Array(
            (0..count)
                .map(|i| json!({"host":format!("{i:04}.example"),"selected":0}))
                .collect(),
        )
    };
    let mut revision = 0;
    for (key, value) in [
        ("window", json!(SESSION)),
        ("session", json!(WINDOW)),
        ("revision", json!(0)),
        ("version", json!(2)),
        ("style", json!("linux")),
        ("extra", json!(true)),
        ("rules", Value::Null),
        ("rules", json!([["a", 0]])),
        ("rules", json!([{"host":"a","selected":2}])),
        ("rules", json!([{"host":"a","selected":-1}])),
        ("rules", json!([{"host":"a","selected":0,"extra":1}])),
        ("rules", json!([{"host":" ","selected":0}])),
        ("rules", json!([{"host":"a\n","selected":0}])),
        (
            "rules",
            json!([{"host":"a","selected":0},{"host":"a","selected":1}]),
        ),
        (
            "rules",
            json!([{"host":"b","selected":0},{"host":"a","selected":1}]),
        ),
        ("rules", rules(4097)),
        ("profiles", json!([])),
        ("profiles", json!(["a", "\t"])),
        ("profiles", json!(["a", " "])),
        ("profiles", json!(["a", "é".repeat(2049)])),
        ("profiles", json!(vec!["a"; 4097])),
        ("profiles", json!(vec!["a".repeat(4000); 259])),
    ] {
        revision += 1;
        assert!(view.apply(
            revision,
            Some(frame(revision, "mac").to_string().as_bytes())
        ));
        let remove = id(&ui, REMOVE);
        let menu = id(&ui, PICKER);
        revision += 1;
        let mut bad = frame(revision, "mac");
        bad[key] = value;
        assert!(
            !view.apply(revision, Some(bad.to_string().as_bytes())),
            "{key}"
        );
        click(&mut ui, remove);
        menus::pick(&mut ui, menu, 0);
        assert!(!ui.inspect().iter().any(|n| n.label == "Done"));
        assert!(!view.apply(
            revision,
            Some(frame(revision, "mac").to_string().as_bytes())
        ));
    }
    revision += 1;
    let mut large = frame(revision, "mac");
    large["profiles"] = json!(vec!["a".repeat(4096); 128]);
    large["rules"] = rules(16);
    assert!(!view.apply(revision, Some(large.to_string().as_bytes())));
    revision += 1;
    let mut oversized = frame(revision, "mac").to_string();
    oversized.push_str(&" ".repeat(1 << 20));
    assert!(!view.apply(revision, Some(oversized.as_bytes())));
    assert!(events.borrow().is_empty());
}
