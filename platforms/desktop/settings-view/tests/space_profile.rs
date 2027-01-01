#[path = "support/profile_menu.rs"]
pub mod profile_menu;
use aven_settings_view::space_profile::SpaceProfile;
use eidos::{batch, eidos_ui_event, eidos_ui_updates, Bytes, Commands, Ui};
use profile_menu::{invoke, open_named};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const TITLE: &str = "Set Profile";
type Events = Rc<RefCell<Vec<String>>>;

fn mount() -> (Ui, SpaceProfile, Events) {
    let mut ui = Ui::new("Space", "space.aven.component", 280., 120.);
    let output = Events::default();
    let log = output.clone();
    let view = SpaceProfile::mount(&mut ui, SESSION, move |bytes| {
        log.borrow_mut()
            .push(String::from_utf8(bytes.to_vec()).unwrap());
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, output)
}

fn page(revision: u64) -> Value {
    json!({"version":1,"session":SESSION,"revision":revision,"enabled":true,
        "profiles":["Work","Work"],"selected":1})
}

fn apply(view: &mut SpaceProfile, page: Value) -> bool {
    view.apply(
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

fn assert_menu(ui: &mut Ui, rows: &[(u32, u32, &str)]) {
    let mut expected = 1u64.to_le_bytes().to_vec();
    expected.extend((rows.len() as u32).to_le_bytes());
    for &(action, flags, label) in rows {
        for word in [u32::from(action == 0), action, 0, flags, label.len() as u32] {
            expected.extend(word.to_le_bytes());
        }
        expected.extend(label.as_bytes());
    }
    let mut commands = Commands::default();
    // SAFETY: Inspect the borrowed menu bytes before any other UI operation.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        assert!(commands.len > 0 && !commands.data.is_null());
        let cmd = std::slice::from_raw_parts(commands.data, commands.len)
            .iter()
            .find(|c| c.op == 17 && c.index == 1)
            .unwrap();
        assert!(!cmd.text.data.is_null());
        assert_eq!(
            std::slice::from_raw_parts(cmd.text.data, cmd.text.len),
            expected
        );
    }
}

#[test]
fn duplicate_labels_keep_their_order_and_only_a_change_consumes_the_frame() {
    let (mut ui, mut view, events) = mount();
    assert!(apply(&mut view, page(1)));
    assert_menu(
        &mut ui,
        &[
            (1, 3, "Work"),
            (2, 7, "Work"),
            (0, 0, ""),
            (3, 1, "New Profile…"),
        ],
    );
    let checked = open_named(&mut ui, TITLE);
    invoke(&mut ui, &checked, 2);
    invoke(&mut ui, &checked, 1);
    assert!(events.borrow().is_empty());
    let select = open_named(&mut ui, TITLE);
    invoke(&mut ui, &checked, 3);
    assert!(events.borrow().is_empty());
    invoke(&mut ui, &select, 1);
    invoke(&mut ui, &select, 3);
    assert_eq!(events.take(), [format!("1|{SESSION}|1|assign|0")]);
    assert!(button(&ui).is_none());
    assert!(apply(&mut view, page(2)));
    let new = open_named(&mut ui, TITLE);
    invoke(&mut ui, &new, 3);
    invoke(&mut ui, &new, 3);
    assert_eq!(events.take(), [format!("1|{SESSION}|2|new")]);
}

#[test]
fn tracked_menus_lose_authority_immediately_on_refresh_denial_clear_and_drop() {
    let (mut ui, mut view, events) = mount();
    assert!(apply(&mut view, page(1)));
    let first = open_named(&mut ui, TITLE);
    batch(|| {
        assert!(apply(&mut view, page(2)));
        invoke(&mut ui, &first, 1);
    });
    let current = open_named(&mut ui, TITLE);
    let disabled = json!({"version":1,"session":SESSION,"revision":3,"enabled":false,"profiles":[],"selected":0});
    batch(|| {
        assert!(apply(&mut view, disabled));
        invoke(&mut ui, &current, 3);
    });
    assert_menu(&mut ui, &[]);
    let id = button(&ui).unwrap();
    // SAFETY: Synchronous click on this synthetic UI with no borrowed payload.
    unsafe {
        assert_eq!(eidos_ui_event(&mut ui, id, 0, Bytes::default(), 0), 0);
    }
    assert!(apply(&mut view, page(4)));
    let repeated = open_named(&mut ui, TITLE);
    assert!(!apply(&mut view, page(4)));
    assert!(!view.apply(3, None));
    invoke(&mut ui, &repeated, 3);
    assert_eq!(events.take(), [format!("1|{SESSION}|4|new")]);
    assert!(!apply(&mut view, page(4)));
    assert!(button(&ui).is_none());
    assert!(apply(&mut view, page(5)));
    let cleared = open_named(&mut ui, TITLE);
    assert!(!view.apply(6, None));
    invoke(&mut ui, &cleared, 1);
    assert!(apply(&mut view, page(7)));
    let retired = open_named(&mut ui, TITLE);
    batch(|| {
        drop(view);
        invoke(&mut ui, &retired, 1);
    });
    assert!(button(&ui).is_none());
    assert!(events.borrow().is_empty());
}

#[test]
fn malformed_replacements_retire_the_old_menu_before_dispatch() {
    let (mut ui, mut view, events) = mount();
    let mut rev = 0;
    for (field, value) in [
        ("version", json!(2)),
        ("session", json!(SESSION.to_lowercase())),
        ("session", json!("AAAAAAAA-BBBB-CCCC-DDDD-000000000003")),
        ("profileID", json!(SESSION)),
        ("revision", json!(0)),
        ("enabled", json!(false)),
        ("selected", json!(2)),
        ("profiles", json!([])),
        ("profiles", json!(["Work", " "])),
        ("profiles", json!(["Work", "Bad\n"])),
        ("profiles", json!(["Work", "A\u{2028}B"])),
        ("profiles", json!(["Work", "A\u{2029}B"])),
        ("profiles", json!(["Work", "é".repeat(129)])),
        ("profiles", json!(vec!["A"; 255])),
    ] {
        rev += 1;
        assert!(apply(&mut view, page(rev)));
        let tracked = open_named(&mut ui, TITLE);
        rev += 1;
        let mut invalid = page(rev);
        invalid[field] = value;
        assert!(!view.apply(rev, Some(invalid.to_string().as_bytes())));
        assert!(button(&ui).is_none());
        invoke(&mut ui, &tracked, 1);
    }
    assert!(events.borrow().is_empty());
}

#[test]
fn exact_native_and_json_budgets_are_independent() {
    let (mut ui, mut view, events) = mount();
    let available = 65536 - 8 - 4 - 20 * 256 - "New Profile…".len();
    let mut labels = vec!["x".repeat(available / 254); 254];
    for label in labels.iter_mut().take(available % 254) {
        label.push('x');
    }
    let mut full = page(1);
    full["profiles"] = json!(labels);
    assert!(apply(&mut view, full.clone()));
    let last = open_named(&mut ui, TITLE);
    invoke(&mut ui, &last, 254);
    assert_eq!(events.take(), [format!("1|{SESSION}|1|assign|253")]);
    labels[0].push('x');
    full["profiles"] = json!(labels);
    full["revision"] = json!(2);
    assert!(!apply(&mut view, full));
    let mut padded = page(3).to_string().into_bytes();
    padded.resize(128 * 1024, b' ');
    assert!(view.apply(3, Some(&padded)));
    let mut excessive = page(4).to_string().into_bytes();
    excessive.resize(128 * 1024 + 1, b' ');
    assert!(!view.apply(4, Some(&excessive)));
    assert!(button(&ui).is_none());
}
