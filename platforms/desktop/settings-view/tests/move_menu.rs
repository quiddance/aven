#[path = "support/menu_model.rs"]
mod menu_model;
#[path = "support/profile_menu.rs"]
pub mod profile_menu;

use aven_settings_view::move_menu::MoveMenu;
use eidos::{batch, Ui};
use menu_model::assert_menu;
use profile_menu::{invoke, open_named};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const TITLE: &str = "Move to";
type Events = Rc<RefCell<Vec<String>>>;

fn mount() -> (Ui, MoveMenu, Events) {
    let mut ui = Ui::new("Pin", "space.aven.component", 280., 120.);
    let events = Events::default();
    let output = events.clone();
    let view = MoveMenu::mount(&mut ui, SESSION, move |bytes| {
        output
            .borrow_mut()
            .push(String::from_utf8(bytes.to_vec()).unwrap());
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, events)
}

fn page(revision: u64, enabled: bool) -> Value {
    json!({"version":1,"session":SESSION,"revision":revision,"current":1,
        "spaces":[{"name":"Work","enabled":true},{"name":"Work","enabled":enabled},
                  {"name":"Other","enabled":false}]})
}

fn apply(view: &mut MoveMenu, page: Value) -> bool {
    view.apply(
        page["revision"].as_u64().unwrap(),
        Some(page.to_string().as_bytes()),
    )
}

fn absent(ui: &Ui) -> bool {
    !ui.inspect().iter().any(|n| n.text == TITLE)
}

#[test]
fn current_and_disabled_destinations_follow_the_owner_even_with_duplicate_labels() {
    let (mut ui, mut view, events) = mount();
    for (revision, enabled, action, request) in [
        (1, false, 1, "move|0"),
        (2, true, 2, "move|1"),
        (3, false, 4, "new"),
    ] {
        assert!(apply(&mut view, page(revision, enabled)));
        assert_menu(
            &mut ui,
            &[
                (1, 1, "Work"),
                (2, 6 + u32::from(enabled), "Work"),
                (3, 0, "Other"),
                (0, 0, ""),
                (4, 1, "New Space…"),
            ],
        );
        let disabled = open_named(&mut ui, TITLE);
        invoke(&mut ui, &disabled, if enabled { 3 } else { 2 });
        invoke(&mut ui, &disabled, 1);
        assert!(events.borrow().is_empty());
        let menu = open_named(&mut ui, TITLE);
        invoke(&mut ui, &menu, action);
        invoke(&mut ui, &menu, action);
        assert_eq!(events.take(), [format!("1|{SESSION}|{revision}|{request}")]);
        assert!(absent(&ui));
    }
}

#[test]
fn refresh_clear_and_drop_retire_tracked_destinations() {
    let (mut ui, mut view, events) = mount();
    assert!(apply(&mut view, page(1, true)));
    let previous = open_named(&mut ui, TITLE);
    batch(|| {
        assert!(apply(&mut view, page(2, false)));
        invoke(&mut ui, &previous, 2);
    });
    let current = open_named(&mut ui, TITLE);
    assert!(!view.apply(1, None));
    assert!(!apply(&mut view, page(2, true)));
    invoke(&mut ui, &current, 1);
    assert_eq!(events.take(), [format!("1|{SESSION}|2|move|0")]);
    assert!(apply(&mut view, page(3, true)));
    let cleared = open_named(&mut ui, TITLE);
    batch(|| {
        assert!(!view.apply(4, None));
        invoke(&mut ui, &cleared, 4);
    });
    assert!(absent(&ui));
    assert!(apply(&mut view, page(5, true)));
    let retired = open_named(&mut ui, TITLE);
    batch(|| {
        drop(view);
        invoke(&mut ui, &retired, 1);
    });
    assert!(absent(&ui));
    assert!(events.borrow().is_empty());
}

#[test]
fn malformed_and_foreign_replacements_clear_names_and_actions() {
    let (mut ui, mut view, events) = mount();
    let mut revision = 0;
    for (field, value) in [
        ("version", json!(2)),
        ("session", json!("AAAAAAAA-BBBB-CCCC-DDDD-000000000003")),
        ("revision", json!(0)),
        ("id", json!(1)),
        ("current", json!(3)),
        ("spaces", json!([])),
        ("spaces", json!([["A", true]])),
        ("spaces", json!([{"name":"A","enabled":true,"id":1}])),
        ("spaces", json!([{"name":"A"}])),
        ("spaces", json!([{"name":" ","enabled":true}])),
        ("spaces", json!([{"name":"x\n","enabled":false}])),
        ("spaces", json!([{"name":"x\u{2028}","enabled":true}])),
        ("spaces", json!([{"name":"é".repeat(129),"enabled":true}])),
        (
            "spaces",
            json!(vec![json!({"name":"A","enabled":true}); 255]),
        ),
    ] {
        revision += 1;
        assert!(apply(&mut view, page(revision, true)));
        let old = open_named(&mut ui, TITLE);
        revision += 1;
        let mut bad = page(revision, true);
        bad["current"] = json!(0);
        bad[field] = value;
        assert!(!view.apply(revision, Some(bad.to_string().as_bytes())));
        invoke(&mut ui, &old, 1);
        assert!(absent(&ui));
    }
    assert!(events.borrow().is_empty());
}

#[test]
fn exact_frame_and_native_menu_limits_include_separator_and_new_space() {
    let (mut ui, mut view, events) = mount();
    let mut single = page(1, false);
    single["current"] = json!(0);
    single["spaces"] = json!([{"name":"Only","enabled":false}]);
    let mut full = single.to_string().into_bytes();
    full.resize(128 * 1024, b' ');
    assert!(view.apply(1, Some(&full)));
    let menu = open_named(&mut ui, TITLE);
    invoke(&mut ui, &menu, 2);
    assert_eq!(events.take(), [format!("1|{SESSION}|1|new")]);
    let mut oversized = page(2, true).to_string().into_bytes();
    oversized.resize(128 * 1024 + 1, b' ');
    assert!(!view.apply(2, Some(&oversized)));
    let available = 65536 - 12 - 20 * 256 - "New Space…".len();
    let mut spaces: Vec<_> = (0..254)
        .map(|index| {
            let bytes = available / 254 + usize::from(index < available % 254);
            json!({"name":"x".repeat(bytes),"enabled":true})
        })
        .collect();
    let mut limit = page(3, true);
    limit["spaces"] = json!(spaces);
    assert!(apply(&mut view, limit));
    let menu = open_named(&mut ui, TITLE);
    invoke(&mut ui, &menu, 254);
    assert_eq!(events.take(), [format!("1|{SESSION}|3|move|253")]);
    spaces[0]["name"] = json!("x".repeat(available / 254 + 2));
    let mut larger = page(4, true);
    larger["spaces"] = json!(spaces);
    assert!(!apply(&mut view, larger));
    assert!(absent(&ui));
}
