#[path = "support/menu_model.rs"]
mod menu_model;
#[path = "support/profile_menu.rs"]
pub mod profile_menu;

use aven_settings_view::glance::Glance;
use eidos::{batch, eidos_ui_event, Bytes, Ui};
use menu_model::assert_menu;
use profile_menu::{invoke, open_named};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const TITLE: &str = "Choose Space";
type Events = Rc<RefCell<Vec<String>>>;

fn mount() -> (Ui, Glance, Events) {
    let mut ui = Ui::new("Glance", "space.aven.component", 340., 40.);
    let events = Events::default();
    let output = events.clone();
    let view = Glance::mount(&mut ui, SESSION, move |bytes| {
        output
            .borrow_mut()
            .push(String::from_utf8(bytes.to_vec()).unwrap());
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, events)
}

fn page(rev: u64, style: &str) -> Value {
    json!({"version":1,"session":SESSION,"revision":rev,"style":style,"current":1,"enabled":true,
        "spaces":[{"name":"Work","enabled":true},{"name":"Work","enabled":true},
                  {"name":"Other","enabled":false}]})
}

fn apply(view: &mut Glance, data: Value) -> bool {
    view.apply(
        data["revision"].as_u64().unwrap(),
        Some(data.to_string().as_bytes()),
    )
}

fn primary(ui: &Ui) -> u32 {
    ui.inspect()
        .iter()
        .find(|n| n.kind == 15 && n.label == "Open in Work")
        .unwrap()
        .id
}

fn click(ui: &mut Ui, id: u32) -> bool {
    // SAFETY: The test owns the live UI for this synchronous dispatch.
    unsafe { eidos_ui_event(ui, id, 0, Bytes::default(), 0) == 1 }
}

#[test]
fn primary_and_menu_have_distinct_rights_and_one_delivery() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, events) = mount();
        let mut disabled = page(1, style);
        disabled["enabled"] = json!(false);
        assert!(apply(&mut view, disabled));
        let button = primary(&ui);
        let menu = ui.inspect().iter().find(|n| n.text == TITLE).unwrap().id;
        assert!(!click(&mut ui, button));
        assert!(!click(&mut ui, menu));
        let mut blocked = page(2, style);
        blocked["spaces"][1]["enabled"] = json!(false);
        assert!(apply(&mut view, blocked));
        let button = primary(&ui);
        assert!(!click(&mut ui, button));
        assert_eq!(ui.inspect().iter().any(|n| n.text == "⌘O"), style == "mac");
        assert_menu(&mut ui, &[(1, 1, "Work"), (2, 0, "Work"), (3, 0, "Other")]);
        let menu = open_named(&mut ui, TITLE);
        invoke(&mut ui, &menu, 2);
        assert!(events.borrow().is_empty());
        let menu = open_named(&mut ui, TITLE);
        invoke(&mut ui, &menu, 1);
        invoke(&mut ui, &menu, 1);
        assert_eq!(events.take(), [format!("1|{SESSION}|2|open|0")]);
        assert!(apply(&mut view, page(3, style)));
        let button = primary(&ui);
        let menu = open_named(&mut ui, TITLE);
        batch(|| {
            assert!(click(&mut ui, button));
            click(&mut ui, button);
            invoke(&mut ui, &menu, 2);
        });
        assert_eq!(events.take(), [format!("1|{SESSION}|3|primary")]);
        assert!(!click(&mut ui, button));
        assert!(apply(&mut view, page(4, style)));
        let button = primary(&ui);
        let menu = open_named(&mut ui, TITLE);
        batch(|| {
            invoke(&mut ui, &menu, 2);
            click(&mut ui, button);
        });
        assert_eq!(events.take(), [format!("1|{SESSION}|4|open|1")]);
    }
}

#[test]
fn refresh_clear_and_drop_revoke_both_actions_before_batched_removal() {
    let (mut ui, mut view, events) = mount();
    assert!(apply(&mut view, page(1, "mac")));
    let old = primary(&ui);
    let menu = open_named(&mut ui, TITLE);
    batch(|| {
        assert!(apply(&mut view, page(2, "mac")));
        click(&mut ui, old);
        invoke(&mut ui, &menu, 1);
    });
    let current = primary(&ui);
    assert!(!view.apply(1, None));
    assert!(!view.apply(2, None));
    assert_eq!(primary(&ui), current);
    let menu = open_named(&mut ui, TITLE);
    batch(|| {
        assert!(!view.apply(3, None));
        click(&mut ui, current);
        invoke(&mut ui, &menu, 1);
    });
    assert!(apply(&mut view, page(4, "windows")));
    let last = primary(&ui);
    let menu = open_named(&mut ui, TITLE);
    batch(|| {
        drop(view);
        click(&mut ui, last);
        invoke(&mut ui, &menu, 1);
    });
    assert!(events.borrow().is_empty());
    assert!(!ui
        .inspect()
        .iter()
        .any(|n| n.text == TITLE || n.label.starts_with("Open in ")));
}

#[test]
fn strict_frames_and_full_native_menu_budget() {
    let (mut ui, mut view, events) = mount();
    let budget = 65536 - 12 - 20 * 256;
    let mut full = page(1, "windows");
    full["spaces"] = json!((0..256)
        .map(|i| json!({"name":"x".repeat(budget/256 + usize::from(i<budget%256)), "enabled":true}))
        .collect::<Vec<_>>());
    let mut bytes = full.to_string().into_bytes();
    bytes.resize(128 * 1024, b' ');
    assert!(view.apply(1, Some(&bytes)));
    let menu = open_named(&mut ui, TITLE);
    invoke(&mut ui, &menu, 256);
    assert_eq!(events.take(), [format!("1|{SESSION}|1|open|255")]);
    full["spaces"][0]["name"] = json!("x".repeat(budget / 256 + 2));
    let mut rev = 1;
    for (key, value) in [
        ("spaces", full["spaces"].clone()),
        (
            "spaces",
            json!(vec![json!({"name":"x","enabled":true}); 257]),
        ),
        ("spaces", json!([])),
        ("spaces", json!([{"name":"x","enabled":true},["Work",true]])),
        (
            "spaces",
            json!([{"name":" ","enabled":true},{"name":"Work","enabled":true}]),
        ),
        ("current", json!(3)),
        ("style", json!("linux")),
        ("enabled", json!(1)),
        ("session", json!("AAAAAAAA-BBBB-CCCC-DDDD-000000000003")),
        ("id", json!(0)),
    ] {
        rev += 1;
        let mut invalid = page(rev, "mac");
        invalid[key] = value;
        assert!(!apply(&mut view, invalid));
    }
    assert!(events.borrow().is_empty());
}

#[path = "glance/header.rs"]
mod header;
