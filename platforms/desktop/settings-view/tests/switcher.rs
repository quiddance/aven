#[path = "support/menus.rs"]
mod menus;
use aven_settings_view::switcher::Switcher;
use eidos::{batch, Ui};
use menus::{menus, pick};
use serde_json::json;
use std::{cell::RefCell, rc::Rc};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
type Events = Rc<RefCell<Vec<String>>>;

fn mount() -> (Ui, Switcher, Events) {
    let mut ui = Ui::new("Settings", "space.aven.component", 480., 300.);
    let events = Events::default();
    let output = events.clone();
    let view = Switcher::mount(&mut ui, WINDOW, SESSION, move |event| {
        output
            .borrow_mut()
            .push(String::from_utf8(event.to_owned()).unwrap())
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, events)
}

fn frame(revision: u64, [layout, count, scope]: [u32; 3]) -> Vec<u8> {
    serde_json::to_vec(
        &json!({"version":1,"window":WINDOW,"session":SESSION,"revision":revision,
        "layout":(["list","gallery"][layout as usize]),"count":([3,5,7][count as usize]),
        "scope":(["currentSpace","allSpaces"][scope as usize])}),
    )
    .unwrap()
}

#[test]
fn native_menu_options_selection_and_exact_single_use_changes() {
    let (mut ui, mut view, events) = mount();
    let mut selected = [0, 1, 1];
    for (i, (menu, key, suffix)) in [
        (0, 1, "layout|gallery"),
        (1, 2, "count|7"),
        (2, 0, "scope|currentSpace"),
        (0, 0, "layout|list"),
        (1, 0, "count|3"),
        (2, 1, "scope|allSpaces"),
        (1, 1, "count|5"),
    ]
    .into_iter()
    .enumerate()
    {
        let revision = i as u64 + 1;
        assert!(view.apply(revision, Some(&frame(revision, selected))));
        let ids = menus(&mut ui, selected);
        assert!(pick(&mut ui, ids[menu], selected[menu]));
        assert!(pick(&mut ui, ids[menu], u32::MAX));
        assert!(events.borrow().is_empty());
        assert!(pick(&mut ui, ids[menu], key));
        assert!(pick(&mut ui, ids[menu], selected[menu]));
        assert!(pick(&mut ui, ids[0], 1 - selected[0]));
        assert_eq!(
            events.take(),
            [format!("1|{WINDOW}|{SESSION}|{revision}|{suffix}")]
        );
        selected[menu] = key;
    }
}

#[test]
fn superseded_edits_clear_and_new_session_retire_old_menus() {
    let (mut ui, mut view, events) = mount();
    let selected = [0, 1, 1];
    assert!(view.apply(1, Some(&frame(1, selected))));
    let old = menus(&mut ui, selected);
    batch(|| {
        assert!(pick(&mut ui, old[0], 1));
        assert!(view.apply(2, Some(&frame(2, selected))));
        assert!(pick(&mut ui, old[1], 2));
    });
    let current = menus(&mut ui, selected);
    assert!(!pick(&mut ui, old[0], 1));
    assert!(events.borrow().is_empty());
    assert!(!view.apply(3, None));
    assert!(!pick(&mut ui, current[2], 0));
    assert!(view.apply(4, Some(&frame(4, selected))));
    let retired = menus(&mut ui, selected);
    drop(view);
    assert_eq!(Rc::strong_count(&events), 1);
    let session = "AAAAAAAA-BBBB-CCCC-DDDD-000000000003";
    let output = events.clone();
    let mut next = Switcher::mount(&mut ui, WINDOW, session, move |e| {
        output
            .borrow_mut()
            .push(String::from_utf8(e.to_vec()).unwrap())
    })
    .unwrap();
    let new = String::from_utf8(frame(1, selected))
        .unwrap()
        .replace(SESSION, session);
    assert!(next.apply(1, Some(new.as_bytes())));
    let reopened = menus(&mut ui, selected);
    assert!(!pick(&mut ui, retired[1], 2));
    assert!(events.borrow().is_empty());
    assert!(pick(&mut ui, reopened[1], 2));
    assert_eq!(events.take(), [format!("1|{WINDOW}|{session}|1|count|7")]);
}

#[test]
fn invalid_owner_replay_and_malformed_objects_fail_closed() {
    let (mut ui, mut view, events) = mount();
    assert!(Switcher::mount(&mut ui, &WINDOW.to_lowercase(), SESSION, |_| {}).is_none());
    assert!(Switcher::mount(&mut ui, WINDOW, "", |_| {}).is_none());
    let selected = [0, 1, 1];
    assert!(!view.apply(0, Some(&frame(0, selected))));
    assert!(view.apply(1, Some(&frame(1, selected))));
    let old = menus(&mut ui, selected);
    assert!(!view.apply(1, Some(&frame(1, selected))));
    assert!(!pick(&mut ui, old[2], 0));
    for (i, (field, value)) in [
        ("layout", json!("Gallery")),
        ("scope", json!("all")),
        ("count", json!(4)),
        ("count", json!("5")),
        ("version", json!(2)),
        ("revision", json!(1)),
        ("session", json!(WINDOW)),
        ("window", json!(SESSION)),
        ("extra", json!(true)),
    ]
    .into_iter()
    .enumerate()
    {
        let n = i as u64 * 2 + 2;
        assert!(view.apply(n, Some(&frame(n, selected))));
        let ids = menus(&mut ui, selected);
        let mut bad: serde_json::Value = serde_json::from_slice(&frame(n + 1, selected)).unwrap();
        bad[field] = value;
        assert!(!view.apply(n + 1, Some(&serde_json::to_vec(&bad).unwrap())));
        assert!(!view.apply(n + 1, Some(&frame(n + 1, selected))));
        assert!(!pick(&mut ui, ids[1], 2));
    }
    let array = json!([1, WINDOW, SESSION, 20, "list", 5, "allSpaces"]);
    assert!(!view.apply(20, Some(array.to_string().as_bytes())));
    let duplicate =
        String::from_utf8(frame(21, selected))
            .unwrap()
            .replacen('{', r#"{"count":5,"#, 1);
    assert!(!view.apply(21, Some(duplicate.as_bytes())));
    assert!(events.borrow().is_empty());
}
