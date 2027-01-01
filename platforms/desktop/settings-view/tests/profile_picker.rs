#[path = "support/menus.rs"]
pub mod menus;
#[path = "support/profile_menu.rs"]
mod profile_menu;

use aven_settings_view::profile_picker::ProfilePicker;
use eidos::{eidos_ui_updates, Commands, Ui};
use profile_menu::{invoke, open};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
type Events = Rc<RefCell<Vec<String>>>;

fn mount() -> (Ui, ProfilePicker, Events) {
    let mut ui = Ui::new("Settings", "space.aven.component", 580., 240.);
    let events = Events::default();
    let output = events.clone();
    let picker = ProfilePicker::mount(&mut ui, WINDOW, SESSION, move |bytes| {
        output
            .borrow_mut()
            .push(String::from_utf8(bytes.to_vec()).unwrap());
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, picker, events)
}

fn frame(revision: u64, style: &str) -> Value {
    json!({"version":1,"window":WINDOW,"session":SESSION,"revision":revision,
        "style":style,"profiles":["Work | Personal","Work | Personal"],"selected":1,
        "spaces":3,"canRemove":false})
}

fn choice(ui: &Ui) -> u32 {
    ui.inspect()
        .iter()
        .find(|n| n.label == "Browsing profile")
        .unwrap()
        .id
}

#[test]
fn duplicate_titles_select_by_position_and_immediately_retire_the_open_menu() {
    for style in ["mac", "windows"] {
        let (mut ui, mut picker, events) = mount();
        assert!(picker.apply(1, Some(frame(1, style).to_string().as_bytes())));
        assert!(ui
            .inspect()
            .iter()
            .any(|n| n.text == "Spaces using this profile: 3"));
        let id = choice(&ui);
        menus::assert_options(
            &mut ui,
            [id],
            [&[("0", "Work | Personal"), ("1", "Work | Personal")]],
            [1],
        );
        let menu = open(&mut ui);
        menus::pick(&mut ui, id, 1);
        assert!(events.borrow().is_empty());
        eidos::batch(|| {
            assert!(menus::pick(&mut ui, id, 0));
            invoke(&mut ui, &menu, 2);
        });
        invoke(&mut ui, &menu, 1);
        assert_eq!(events.take(), [format!("1|{WINDOW}|{SESSION}|1|select|0")]);
    }
}

fn assert_menu(ui: &mut Ui, remove: bool) {
    let mut expected = 1u64.to_le_bytes().to_vec();
    expected.extend(4u32.to_le_bytes());
    for (id, label, enabled) in [
        (1u32, "New Profile…", true),
        (2, "Edit Profile…", true),
        (0, "", false),
        (3, "Remove Profile…", remove),
    ] {
        for word in [
            u32::from(id == 0),
            id,
            0,
            u32::from(enabled),
            label.len() as u32,
        ] {
            expected.extend(word.to_le_bytes());
        }
        expected.extend(label.as_bytes());
    }
    let mut commands = Commands::default();
    // SAFETY: No further UI operations occur while inspecting this command buffer.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        assert!(commands.len > 0 && !commands.data.is_null());
        let command = std::slice::from_raw_parts(commands.data, commands.len)
            .iter()
            .find(|c| c.op == 17 && c.index == 1)
            .unwrap();
        assert!(!command.text.data.is_null());
        assert_eq!(
            std::slice::from_raw_parts(command.text.data, command.text.len),
            expected
        );
    }
}

#[test]
fn native_menu_uses_owner_permission_even_with_one_visible_profile() {
    for style in ["mac", "windows"] {
        let (mut ui, mut picker, events) = mount();
        assert!(picker.apply(1, Some(frame(1, style).to_string().as_bytes())));
        assert_menu(&mut ui, false);
        let disabled = open(&mut ui);
        invoke(&mut ui, &disabled, 3);
        assert!(events.borrow().is_empty());
        for (revision, action, name) in [(2, 1, "new"), (3, 2, "edit"), (4, 3, "remove")] {
            let mut page = frame(revision, style);
            page["profiles"] = json!(["Only visible"]);
            page["selected"] = json!(0);
            page["canRemove"] = json!(true);
            page["spaces"] = json!(0);
            assert!(picker.apply(revision, Some(page.to_string().as_bytes())));
            assert_menu(&mut ui, true);
            assert!(ui
                .inspect()
                .iter()
                .any(|n| n.text == "Spaces using this profile: 0"));
            let menu = open(&mut ui);
            invoke(&mut ui, &menu, action);
            invoke(&mut ui, &menu, action);
            assert_eq!(
                events.take(),
                [format!("1|{WINDOW}|{SESSION}|{revision}|manage|{name}")]
            );
        }
    }
}

#[test]
fn replacement_replay_clear_and_drop_revoke_menu_tracking_and_choices() {
    let (mut ui, mut picker, events) = mount();
    let page = |revision| frame(revision, "mac").to_string();
    assert!(picker.apply(1, Some(page(1).as_bytes())));
    let id = choice(&ui);
    let stale = open(&mut ui);
    assert!(picker.apply(2, Some(page(2).as_bytes())));
    let replay = open(&mut ui);
    invoke(&mut ui, &stale, 1);
    menus::pick(&mut ui, id, 0);
    assert!(!picker.apply(2, Some(page(2).as_bytes())));
    invoke(&mut ui, &replay, 2);
    assert!(picker.apply(3, Some(page(3).as_bytes())));
    let cleared = open(&mut ui);
    assert!(!picker.apply(4, None));
    invoke(&mut ui, &cleared, 1);
    assert!(picker.apply(5, Some(page(5).as_bytes())));
    let retired = open(&mut ui);
    drop(picker);
    invoke(&mut ui, &retired, 2);
    assert!(events.borrow().is_empty());
}

#[test]
fn malformed_frames_cannot_leave_an_existing_menu_live() {
    let (mut ui, mut picker, events) = mount();
    let mut revision = 0;
    for (key, value) in [
        ("version", json!(0)),
        ("window", json!(SESSION)),
        ("session", json!(SESSION.to_lowercase())),
        ("revision", json!(0)),
        ("style", json!("linux")),
        ("profiles", json!([])),
        ("profiles", json!(vec!["A"; 257])),
        ("profiles", json!(["ok", " \t"])),
        ("profiles", json!(["ok", "A\nB"])),
        ("profiles", json!(["ok", "😀".repeat(1025)])),
        ("profiles", json!(vec!["a".repeat(4096); 16])),
        ("selected", json!(2)),
        ("selected", json!(-1)),
        ("spaces", json!(-1)),
        ("spaces", json!(4294967296u64)),
        ("canRemove", Value::Null),
        ("extra", json!(true)),
    ] {
        revision += 1;
        assert!(picker.apply(
            revision,
            Some(frame(revision, "windows").to_string().as_bytes())
        ));
        let menu = open(&mut ui);
        revision += 1;
        let mut page = frame(revision, "windows");
        page[key] = value;
        assert!(!picker.apply(revision, Some(page.to_string().as_bytes())));
        invoke(&mut ui, &menu, 1);
        assert!(!ui.inspect().iter().any(|n| n.label == "Browsing profile"));
    }
    assert!(events.borrow().is_empty());
}

#[test]
fn bounded_owner_labels_never_become_action_keys_or_survive_redaction() {
    let (mut ui, mut picker, events) = mount();
    let mut largest = frame(1, "mac");
    largest["profiles"] = json!(vec!["A".repeat(240); 256]);
    largest["spaces"] = json!(u32::MAX);
    let mut bytes = largest.to_string().into_bytes();
    assert!(bytes.len() < 64 * 1024);
    bytes.resize(64 * 1024, b' ');
    assert!(picker.apply(1, Some(&bytes)));
    let id = choice(&ui);
    assert!(menus::pick(&mut ui, id, 255));
    assert_eq!(
        events.take(),
        [format!("1|{WINDOW}|{SESSION}|1|select|255")]
    );

    let mut limited = frame(2, "mac");
    limited["profiles"] = json!(["Only authorized"]);
    limited["selected"] = json!(0);
    limited["spaces"] = json!(1);
    assert!(picker.apply(2, Some(limited.to_string().as_bytes())));
    let current = choice(&ui);
    menus::assert_options(&mut ui, [current], [&[("0", "Only authorized")]], [0]);
    assert!(!ui.inspect().iter().any(|n| n.text.contains("4294967295")));
    menus::pick(&mut ui, id, 1);
    menus::pick(&mut ui, current, 255);
    assert!(events.borrow().is_empty());

    let positional = json!([1, WINDOW, SESSION, 3, "mac", ["A"], 0, 1, true]);
    assert!(!picker.apply(3, Some(positional.to_string().as_bytes())));
    assert!(!ui.inspect().iter().any(|n| n.label == "Browsing profile"));
}

fn layout(ui: &mut Ui, width: f32, frames: &mut std::collections::HashMap<u32, eidos::Frame>) {
    unsafe extern "C" fn measure(
        _: *mut std::ffi::c_void,
        _: u32,
        _: f32,
        _: f32,
    ) -> eidos::UiSize {
        eidos::UiSize {
            width: 96.,
            height: 18.,
        }
    }
    let mut updates = eidos::Frames::default();
    // SAFETY: The synthetic UI stays live while copying each changed absolute frame.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut Commands::default()), 1);
        assert_eq!(
            eidos::eidos_ui_layout(
                ui,
                width,
                176.,
                Some(measure),
                std::ptr::null_mut(),
                &mut updates
            ),
            1
        );
        for index in 0..updates.len {
            let frame = *updates.data.add(index);
            frames.insert(frame.id, frame);
        }
    }
}

#[test]
fn header_keeps_the_same_controls_and_count_when_resized() {
    for style in ["mac", "windows"] {
        let (mut ui, mut picker, events) = mount();
        assert!(picker.apply(1, Some(frame(1, style).to_string().as_bytes())));
        let nodes = ui.inspect();
        let text = |title: &str| nodes.iter().find(|n| n.text == title).unwrap();
        let caption = text("Browsing profile");
        let menu = text("Manage Profiles");
        let count = text("Spaces using this profile: 3");
        let id = choice(&ui);
        let mut frames = std::collections::HashMap::new();
        for width in [560., 460., 479., 480., 560.] {
            layout(&mut ui, width, &mut frames);
            assert_eq!(id, choice(&ui));
            let label = frames[&caption.id];
            let control = frames[&id];
            let button = frames[&menu.id];
            let spaces = frames[&count.id];
            assert_eq!(control.y, button.y);
            assert!(control.x + control.width + 12. <= button.x);
            assert_eq!(spaces.x, label.x);
            let gap = spaces.y - control.y - control.height;
            if style == "mac" {
                let card = frames[&count.parent.unwrap()];
                assert_eq!((card.x, card.width), (28., width - 56.));
                assert_eq!((label.x, label.y), (42., 12.));
                assert_eq!(control.x, label.x + label.width + 12.);
                assert_eq!(control.x + control.width, label.x + 260.);
                assert_eq!(button.x + button.width, width - 42.);
                assert_eq!(gap, 10.);
                assert_eq!(card.height, spaces.y + spaces.height + 12.);
            } else {
                assert_eq!(control.width, 160.);
                assert_eq!(button.x + button.width, width);
                if width < 480. {
                    assert_eq!(control.x, label.x);
                    assert_eq!(control.y, label.y + label.height + 8.);
                    assert_eq!(gap, 8.);
                } else {
                    assert_eq!(control.x, label.x + label.width + 12.);
                    assert_eq!(control.y, label.y);
                    assert_eq!(gap, 16.);
                }
            }
        }
        assert!(events.borrow().is_empty());
        assert!(menus::pick(&mut ui, id, 0));
        assert_eq!(events.take(), [format!("1|{WINDOW}|{SESSION}|1|select|0")]);
    }
}
