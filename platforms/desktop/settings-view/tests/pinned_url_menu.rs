#[path = "support/menu_model.rs"]
mod menu_model;
#[path = "support/profile_menu.rs"]
pub mod profile_menu;

use aven_settings_view::pinned_url_menu::PinnedURLMenu;
use eidos::{batch, Ui};
use menu_model::assert_menu;
use profile_menu::{invoke, open_named};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const TITLE: &str = "Edit Pinned Page";
type Events = Rc<RefCell<Vec<String>>>;

fn mount() -> (Ui, PinnedURLMenu, Events) {
    let mut ui = Ui::new("Pin", "space.aven.component", 280., 120.);
    let events = Events::default();
    let output = events.clone();
    let view = PinnedURLMenu::mount(&mut ui, SESSION, move |bytes| {
        output
            .borrow_mut()
            .push(String::from_utf8(bytes.to_vec()).unwrap());
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, events)
}

fn page(revision: u64, can_replace: bool) -> Value {
    json!({"version":1,"session":SESSION,"revision":revision,"canReplace":can_replace})
}

fn present(view: &mut PinnedURLMenu, revision: u64, can_replace: bool) {
    assert!(view.apply(
        revision,
        Some(page(revision, can_replace).to_string().as_bytes())
    ));
}

fn absent(ui: &Ui) -> bool {
    !ui.inspect().iter().any(|n| n.text == TITLE)
}

#[test]
fn replace_precedes_edit_and_disabled_replace_cannot_consume_the_frame() {
    let (mut ui, mut view, events) = mount();
    assert!(absent(&ui));
    for (revision, can_replace, action, request) in [
        (1, false, 2, "edit"),
        (2, true, 1, "replace"),
        (3, true, 2, "edit"),
    ] {
        present(&mut view, revision, can_replace);
        assert_menu(
            &mut ui,
            &[
                (1, u32::from(can_replace), "Replace Pinned URL with Current"),
                (2, 1, "Edit…"),
            ],
        );
        if !can_replace {
            let disabled = open_named(&mut ui, TITLE);
            invoke(&mut ui, &disabled, 1);
            invoke(&mut ui, &disabled, 2);
            assert!(events.borrow().is_empty());
        }
        let menu = open_named(&mut ui, TITLE);
        invoke(&mut ui, &menu, action);
        invoke(&mut ui, &menu, action);
        assert_eq!(events.take(), [format!("1|{SESSION}|{revision}|{request}")]);
        assert!(absent(&ui));
    }
}

#[test]
fn revocation_clear_and_drop_reject_queued_actions() {
    let (mut ui, mut view, events) = mount();
    present(&mut view, 1, true);
    let previous = open_named(&mut ui, TITLE);
    batch(|| {
        present(&mut view, 2, false);
        invoke(&mut ui, &previous, 1);
    });
    let latest = open_named(&mut ui, TITLE);
    assert!(!view.apply(1, None));
    assert!(!view.apply(2, Some(page(2, true).to_string().as_bytes())));
    invoke(&mut ui, &latest, 2);
    assert_eq!(events.take(), [format!("1|{SESSION}|2|edit")]);
    present(&mut view, 3, true);
    let cleared = open_named(&mut ui, TITLE);
    batch(|| {
        assert!(!view.apply(4, None));
        invoke(&mut ui, &cleared, 2);
    });
    assert!(absent(&ui));
    present(&mut view, 5, true);
    let retired = open_named(&mut ui, TITLE);
    batch(|| {
        drop(view);
        invoke(&mut ui, &retired, 1);
    });
    assert!(absent(&ui));
    assert!(events.borrow().is_empty());
}

#[test]
fn malformed_or_foreign_frames_remove_the_menu() {
    let (mut ui, mut view, events) = mount();
    let mut revision = 0;
    for (field, value) in [
        ("version", json!(2)),
        ("session", json!(SESSION.to_lowercase())),
        ("session", json!("AAAAAAAA-BBBB-CCCC-DDDD-000000000003")),
        ("revision", json!(0)),
        ("canReplace", Value::Null),
        ("canReplace", json!(1)),
        ("managed", json!(true)),
        ("url", json!("https://unexpected.invalid/")),
    ] {
        revision += 1;
        present(&mut view, revision, true);
        let old = open_named(&mut ui, TITLE);
        revision += 1;
        let mut bad = page(revision, true);
        bad[field] = value;
        assert!(!view.apply(revision, Some(bad.to_string().as_bytes())));
        invoke(&mut ui, &old, 2);
        assert!(absent(&ui));
    }
    let mut full = page(revision + 1, true).to_string().into_bytes();
    full.resize(4096, b' ');
    assert!(view.apply(revision + 1, Some(&full)));
    let mut oversized = page(revision + 2, true).to_string().into_bytes();
    oversized.resize(4097, b' ');
    assert!(!view.apply(revision + 2, Some(&oversized)));
    assert!(absent(&ui));
    assert!(events.borrow().is_empty());
}
