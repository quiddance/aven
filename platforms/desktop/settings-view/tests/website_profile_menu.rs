#[path = "support/menu_model.rs"]
mod menu_model;
#[path = "support/profile_menu.rs"]
pub mod profile_menu;

use aven_settings_view::website_profile_menu::WebsiteProfileMenu;
use eidos::{batch, eidos_ui_event, Bytes, Ui};
use menu_model::assert_menu;
use profile_menu::{invoke, open_named};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const TITLE: &str = "Website Profile";
const NONE: &str = "No Website Rule";
type Events = Rc<RefCell<Vec<String>>>;

fn mount() -> (Ui, WebsiteProfileMenu, Events) {
    let mut ui = Ui::new("Tab", "space.aven.component", 280., 120.);
    let events = Events::default();
    let output = events.clone();
    let menu = WebsiteProfileMenu::mount(&mut ui, SESSION, move |bytes| {
        output
            .borrow_mut()
            .push(String::from_utf8(bytes.to_vec()).unwrap());
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, menu, events)
}

fn page(revision: u64, selected: usize) -> Value {
    json!({"version":1,"session":SESSION,"revision":revision,"enabled":true,
        "profiles":["Work","Work"],"selected":selected})
}

fn apply(menu: &mut WebsiteProfileMenu, page: Value) -> bool {
    menu.apply(
        page["revision"].as_u64().unwrap(),
        Some(page.to_string().as_bytes()),
    )
}

fn button(ui: &Ui) -> Option<u32> {
    ui.inspect()
        .iter()
        .find(|n| n.kind == 3 && n.text == TITLE)
        .map(|n| n.id)
}

#[test]
fn checked_no_rule_and_duplicate_profiles_use_distinct_positions() {
    let (mut ui, mut menu, events) = mount();
    for (revision, selected, target) in [(1, 0, 1), (2, 1, 2), (3, 2, 0)] {
        assert!(apply(&mut menu, page(revision, selected)));
        let flags = |index: usize| if selected == index { 7 } else { 3 };
        assert_menu(
            &mut ui,
            &[
                (1, flags(0), NONE),
                (2, flags(1), "Work"),
                (3, flags(2), "Work"),
            ],
        );
        let checked = open_named(&mut ui, TITLE);
        invoke(&mut ui, &checked, selected as u32 + 1);
        invoke(&mut ui, &checked, target + 1);
        assert!(events.borrow().is_empty());
        let next = open_named(&mut ui, TITLE);
        invoke(&mut ui, &next, target + 1);
        invoke(&mut ui, &next, target + 1);
        assert_eq!(
            events.take(),
            [format!("1|{SESSION}|{revision}|choose|{target}")]
        );
        assert!(button(&ui).is_none());
    }
}

#[test]
fn batched_replacement_disable_and_drop_revoke_tracked_choices() {
    let (mut ui, mut menu, events) = mount();
    assert!(apply(&mut menu, page(1, 0)));
    let old = open_named(&mut ui, TITLE);
    batch(|| {
        assert!(apply(&mut menu, page(2, 0)));
        invoke(&mut ui, &old, 3);
    });
    let current = open_named(&mut ui, TITLE);
    batch(|| {
        let disabled = json!({"version":1,"session":SESSION,"revision":3,"enabled":false,"profiles":[],"selected":0});
        assert!(apply(&mut menu, disabled));
        invoke(&mut ui, &current, 2);
    });
    assert_menu(&mut ui, &[]);
    let disabled = button(&ui).unwrap();
    // SAFETY: Synchronous click on this synthetic UI with no borrowed payload.
    unsafe {
        assert_eq!(eidos_ui_event(&mut ui, disabled, 0, Bytes::default(), 0), 0);
    }
    assert!(apply(&mut menu, page(4, 2)));
    let fresh = open_named(&mut ui, TITLE);
    assert!(!menu.apply(3, None));
    assert!(!apply(&mut menu, page(4, 0)));
    invoke(&mut ui, &fresh, 1);
    assert_eq!(events.take(), [format!("1|{SESSION}|4|choose|0")]);
    assert!(apply(&mut menu, page(5, 2)));
    let cleared = open_named(&mut ui, TITLE);
    assert!(!menu.apply(6, None));
    invoke(&mut ui, &cleared, 1);
    assert!(apply(&mut menu, page(7, 2)));
    let retired = open_named(&mut ui, TITLE);
    batch(|| {
        drop(menu);
        invoke(&mut ui, &retired, 1);
    });
    assert!(button(&ui).is_none());
    assert!(events.borrow().is_empty());
}

#[test]
fn invalid_replacements_cannot_keep_old_names_or_actions() {
    let (mut ui, mut menu, events) = mount();
    let mut revision = 0;
    for (field, value) in [
        ("version", json!(2)),
        ("session", json!(SESSION.to_lowercase())),
        ("session", json!("AAAAAAAA-BBBB-CCCC-DDDD-000000000003")),
        ("revision", json!(0)),
        ("host", json!("unexpected.invalid")),
        ("selected", json!(3)),
        ("enabled", json!(false)),
        ("profiles", json!([])),
        ("profiles", json!(["  "])),
        ("profiles", json!(["Bad\n"])),
        ("profiles", json!(["A\u{2028}B"])),
        ("profiles", json!(["A\u{2029}B"])),
        ("profiles", json!(["é".repeat(129)])),
        ("profiles", json!(vec!["A"; 256])),
    ] {
        revision += 1;
        assert!(apply(&mut menu, page(revision, 0)));
        let tracked = open_named(&mut ui, TITLE);
        revision += 1;
        let mut bad = page(revision, 0);
        bad[field] = value;
        assert!(!menu.apply(revision, Some(bad.to_string().as_bytes())));
        assert!(button(&ui).is_none());
        invoke(&mut ui, &tracked, 2);
    }
    let mut disabled = page(revision + 1, 1);
    disabled["enabled"] = json!(false);
    disabled["profiles"] = json!([]);
    assert!(!apply(&mut menu, disabled));
    assert!(events.borrow().is_empty());
}

#[test]
fn no_rule_and_255_profiles_fit_the_exact_native_menu_limit() {
    let (mut ui, mut menu, events) = mount();
    let available = 65536 - 8 - 4 - 20 * 256 - NONE.len();
    let mut labels = vec!["x".repeat(available / 255); 255];
    for label in labels.iter_mut().take(available % 255) {
        label.push('x');
    }
    let mut full = page(1, 0);
    full["profiles"] = json!(labels);
    assert!(apply(&mut menu, full));
    let last = open_named(&mut ui, TITLE);
    invoke(&mut ui, &last, 256);
    assert_eq!(events.take(), [format!("1|{SESSION}|1|choose|255")]);
    let mut selected = page(2, 255);
    selected["profiles"] = json!(labels);
    assert!(apply(&mut menu, selected));
    let checked = open_named(&mut ui, TITLE);
    invoke(&mut ui, &checked, 256);
    assert!(events.borrow().is_empty());
    labels[0].push('x');
    let mut excessive = page(3, 255);
    excessive["profiles"] = json!(labels);
    assert!(!apply(&mut menu, excessive));
    assert!(button(&ui).is_none());
}
