use aven_settings_view::profile_editor::ProfileEditor;
use eidos::{eidos_ui_event, eidos_ui_shortcut, eidos_ui_updates, Bytes, Commands, Ui};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
type Log = Rc<RefCell<Vec<String>>>;

fn mount() -> (Ui, ProfileEditor, Log, Log) {
    mount_editor(false)
}

fn mount_editor(space: bool) -> (Ui, ProfileEditor, Log, Log) {
    let mut ui = Ui::new("Settings", "space.aven.component", 460., 340.);
    let calls = Log::default();
    let output = Log::default();
    let validations = calls.clone();
    let messages = output.clone();
    let validate = move |revision: u64, name: &str| {
        let mut log = validations.borrow_mut();
        log.push(format!("{revision}:{name}"));
        match name {
            "" => None,
            "zero" => Some(0),
            _ => Some(log.len() as u64),
        }
    };
    let emit = move |bytes: &[u8]| {
        messages
            .borrow_mut()
            .push(String::from_utf8(bytes.to_vec()).unwrap())
    };
    let view = if space {
        ProfileEditor::mount_new_space(&mut ui, SESSION, validate, emit)
    } else {
        ProfileEditor::mount(&mut ui, SESSION, validate, emit)
    }
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, calls, output)
}

fn frame(revision: u64, style: &str, mode: &str, name: &str, failed: bool) -> Value {
    json!({"version":1,"session":SESSION,"revision":revision,"style":style,"mode":mode,"name":name,"failed":failed})
}

fn id(ui: &Ui, label: &str) -> u32 {
    ui.inspect()
        .iter()
        .find(|n| n.label == label || (n.kind == 3 && n.text == label))
        .unwrap_or_else(|| panic!("missing {label}"))
        .id
}

fn event(ui: &mut Ui, id: u32, kind: u32, text: &str, phase: u8) {
    // SAFETY: The synthetic UI and text buffer outlive the synchronous dispatch.
    unsafe {
        eidos_ui_event(
            ui,
            id,
            kind,
            Bytes {
                data: text.as_ptr(),
                len: text.len(),
            },
            phase,
        );
    }
}

#[test]
fn initial_validation_commits_preedit_and_retry_use_only_the_current_ticket() {
    for (style, label) in [("mac", "Name"), ("windows", "Profile name")] {
        let (mut ui, mut view, calls, events) = mount();
        let first = frame(1, style, "create", "", false).to_string();
        assert!(view.apply(1, Some(first.as_bytes())));
        let field = id(&ui, label);
        let create = id(&ui, "Create Profile");
        assert!(ui.inspect().iter().any(|n| n.text == "New Profile"));
        assert_eq!(
            ui.inspect()
                .iter()
                .any(|n| n.text == "Keep sign-ins, history, and extensions separate."),
            style == "mac"
        );
        event(&mut ui, field, 3, "", 0);
        event(&mut ui, field, 1, "One", 0);
        event(&mut ui, field, 1, "marked", 1);
        event(&mut ui, field, 3, "", 0);
        event(&mut ui, create, 0, "", 0);
        event(&mut ui, field, 1, "zero", 2);
        event(&mut ui, create, 0, "", 0);
        event(&mut ui, field, 1, "", 0);
        event(&mut ui, field, 3, "", 0);
        assert!(events.borrow().is_empty());
        assert_eq!(field, id(&ui, label));
        event(&mut ui, field, 1, "Two|2", 0);
        event(&mut ui, field, 3, "", 0);
        event(&mut ui, create, 0, "", 0);
        event(&mut ui, field, 1, "late", 0);
        assert_eq!(events.take(), [format!("1|{SESSION}|1|save|5")]);
        assert_eq!(
            ui.inspect().iter().any(|n| n.text == "Saving changes…"),
            style == "windows"
        );
        let retry = frame(2, style, "create", "Two|2", true).to_string();
        assert!(view.apply(2, Some(retry.as_bytes())));
        assert!(!view.apply(1, Some(first.as_bytes())));
        assert!(!view.apply(2, Some(retry.as_bytes())));
        let current = id(&ui, label);
        assert_ne!(current, field);
        assert!(ui
            .inspect()
            .iter()
            .any(|n| n.id == current && n.text == "Two|2"));
        assert!(ui
            .inspect()
            .iter()
            .any(|n| n.text.contains("could not be saved")));
        event(&mut ui, field, 1, "retired", 0);
        event(&mut ui, create, 0, "", 0);
        let retry = id(&ui, "Create Profile");
        event(&mut ui, retry, 0, "", 0);
        assert_eq!(events.take(), [format!("1|{SESSION}|2|save|6")]);
        assert_eq!(
            *calls.borrow(),
            ["1:", "1:One", "1:zero", "1:", "1:Two|2", "2:Two|2"]
        );
    }
}

fn escape_invocation(ui: &mut Ui) -> Vec<u8> {
    let mut commands = Commands::default();
    // SAFETY: Read this UI's command bytes before dispatching anything else.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        assert!(commands.len > 0 && !commands.data.is_null());
        let cmd = std::slice::from_raw_parts(commands.data, commands.len)
            .iter()
            .rev()
            .find(|c| c.op == 15 && c.index == 1)
            .unwrap();
        assert_eq!(cmd.text.len, 28);
        assert!(!cmd.text.data.is_null());
        let payload = std::slice::from_raw_parts(cmd.text.data, cmd.text.len);
        assert_eq!(payload[8..12], 1u32.to_le_bytes());
        let mut invocation = 1u32.to_le_bytes().to_vec();
        invocation.extend(cmd.id.to_le_bytes());
        invocation.extend_from_slice(&payload[..8]);
        invocation
    }
}

fn escape(ui: &mut Ui, invocation: &[u8]) {
    // SAFETY: Invocation bytes live through synchronous shortcut dispatch.
    unsafe {
        eidos_ui_shortcut(
            ui,
            Bytes {
                data: invocation.as_ptr(),
                len: invocation.len(),
            },
        );
    }
}

#[test]
fn edit_replaces_draft_and_cancel_and_escape_each_revoke_the_frame() {
    let (mut ui, mut view, calls, events) = mount();
    for revision in 1..=2 {
        let page = frame(revision, "windows", "edit", "Original", false);
        assert!(view.apply(revision, Some(page.to_string().as_bytes())));
        assert!(ui.inspect().iter().any(|n| n.text == "Edit Profile"));
        let field = id(&ui, "Profile name");
        let save = id(&ui, "Save");
        let cancel = id(&ui, "Cancel");
        let key = escape_invocation(&mut ui);
        event(&mut ui, field, 1, "", 0);
        assert!(ui
            .inspect()
            .iter()
            .any(|n| n.text.starts_with("Enter a name.")));
        event(&mut ui, save, 0, "", 0);
        if revision == 1 {
            event(&mut ui, cancel, 0, "", 0);
        }
        escape(&mut ui, &key);
        assert_eq!(events.take(), [format!("1|{SESSION}|{revision}|cancel")]);
        event(&mut ui, cancel, 0, "", 0);
        assert!(events.borrow().is_empty());
    }
    assert_eq!(*calls.borrow(), ["1:Original", "1:", "2:Original", "2:"]);
}

#[test]
fn invalid_clear_and_drop_retire_queued_actions_and_validation() {
    let (mut ui, mut view, calls, events) = mount();
    let mut revision = 0;
    for (key, value) in [
        ("session", json!(SESSION.to_lowercase())),
        ("session", json!("AAAAAAAA-BBBB-CCCC-DDDD-000000000003")),
        ("version", json!(2)),
        ("revision", json!(0)),
        ("style", json!("other")),
        ("mode", json!("rename")),
        ("failed", Value::Null),
        ("icon", json!("extra")),
        ("name", json!("\n")),
        ("name", json!("😀".repeat(2049))),
        ("name", json!("a".repeat(65536))),
    ] {
        revision += 1;
        let good = frame(revision, "windows", "edit", "Work", false);
        assert!(view.apply(revision, Some(good.to_string().as_bytes())));
        let field = id(&ui, "Profile name");
        let save = id(&ui, "Save");
        revision += 1;
        let mut bad = frame(revision, "windows", "edit", "Work", false);
        bad[key] = value;
        assert!(!view.apply(revision, Some(bad.to_string().as_bytes())));
        assert!(!ui.inspect().iter().any(|n| n.label == "Profile name"));
        event(&mut ui, field, 1, "stale", 0);
        event(&mut ui, save, 0, "", 0);
        assert_eq!(calls.take(), [format!("{}:Work", revision - 1)]);
    }
    let activate = |view: &mut ProfileEditor, ui: &mut Ui, revision| {
        let good = frame(revision, "mac", "edit", "Work", false);
        assert!(view.apply(revision, Some(good.to_string().as_bytes())));
        (id(ui, "Name"), id(ui, "Save"))
    };
    let (field, save) = activate(&mut view, &mut ui, revision + 1);
    assert!(!view.apply(revision + 2, None));
    event(&mut ui, field, 1, "late", 0);
    event(&mut ui, save, 0, "", 0);
    let (field, save) = activate(&mut view, &mut ui, revision + 3);
    drop(view);
    event(&mut ui, field, 1, "late", 0);
    event(&mut ui, save, 0, "", 0);
    assert_eq!(calls.borrow().len(), 2);
    assert!(events.borrow().is_empty());
}

#[test]
fn new_space_requests_name_focus_and_uses_only_committed_create_tickets() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, calls, events) = mount_editor(true);
        let first = frame(1, style, "create", "", false);
        assert!(view.apply(1, Some(first.to_string().as_bytes())));
        let field = id(&ui, "Name");
        let create = id(&ui, "Create");
        let nodes = ui.inspect();
        assert!(nodes.iter().any(|n| n.text == "New Space"));
        assert_eq!(
            nodes
                .iter()
                .any(|n| n.text == "A place for your tabs, pins, and folders."),
            style == "mac"
        );
        assert!(!nodes
            .iter()
            .any(|n| n.text.contains("Profile") || n.text.starts_with("Enter a name.")));
        let mut commands = Commands::default();
        // SAFETY: Inspect the borrowed buffer before the next dispatch on this owned UI.
        unsafe {
            assert_eq!(eidos_ui_updates(&mut ui, &mut commands), 1);
            assert!(commands.len > 0 && !commands.data.is_null());
            let updates = std::slice::from_raw_parts(commands.data, commands.len);
            assert_eq!(
                updates
                    .iter()
                    .filter(|c| c.op == 13)
                    .map(|c| c.id)
                    .collect::<Vec<_>>(),
                [field]
            );
        }
        event(&mut ui, create, 0, "", 0);
        event(&mut ui, field, 1, "Work", 0);
        event(&mut ui, field, 1, "marked", 1);
        event(&mut ui, field, 3, "", 0);
        event(&mut ui, create, 0, "", 0);
        event(&mut ui, field, 1, "zero", 2);
        event(&mut ui, create, 0, "", 0);
        assert!(events.borrow().is_empty());
        event(&mut ui, field, 1, "Studio", 0);
        event(&mut ui, field, 3, "", 0);
        event(&mut ui, create, 0, "", 0);
        assert_eq!(events.take(), [format!("1|{SESSION}|1|save|4")]);
        assert_eq!(calls.take(), ["1:", "1:Work", "1:zero", "1:Studio"]);
        assert!(!ui.inspect().iter().any(|n| n.text == "Saving changes…"));

        let retry = frame(2, style, "create", "Studio", true);
        assert!(view.apply(2, Some(retry.to_string().as_bytes())));
        let failed = if style == "mac" {
            "The Space was not created. Check the profile and VPN connection, then try again."
        } else {
            "The change was not applied. Please try again."
        };
        assert!(ui.inspect().iter().any(|n| n.text == failed));
        event(&mut ui, create, 0, "", 0);
        let key = escape_invocation(&mut ui);
        escape(&mut ui, &key);
        assert_eq!(events.take(), [format!("1|{SESSION}|2|cancel")]);
        let next = frame(3, style, "create", "Studio", false);
        assert!(view.apply(3, Some(next.to_string().as_bytes())));
        let button = id(&ui, "Create");
        let edit = frame(4, style, "edit", "Other", false);
        assert!(!view.apply(4, Some(edit.to_string().as_bytes())));
        assert!(!ui.inspect().iter().any(|n| n.label == "Name"));
        event(&mut ui, button, 0, "", 0);
        assert!(events.borrow().is_empty());
        assert_eq!(calls.take(), ["2:Studio", "3:Studio"]);
    }
}
