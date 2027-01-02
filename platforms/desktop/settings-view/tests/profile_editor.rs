#[path = "support/menus.rs"]
pub mod menus;

use aven_settings_view::profile_editor::ProfileEditor;
use eidos::{eidos_ui_event, eidos_ui_updates, Bytes, Commands, Ui};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
type Log = Rc<RefCell<Vec<String>>>;

#[derive(Clone, Copy)]
enum Editor {
    Profile,
    Space,
    Folder,
    Assigned,
    PinnedUrl,
}

fn mount() -> (Ui, ProfileEditor, Log, Log) {
    mount_editor(Editor::Profile)
}

fn mount_editor(editor: Editor) -> (Ui, ProfileEditor, Log, Log) {
    let space = matches!(editor, Editor::Space);
    let mut ui = Ui::new("Settings", "space.aven.component", 460., 340.);
    let calls = Log::default();
    let output = Log::default();
    let validations = calls.clone();
    let messages = output.clone();
    let validate = move |revision: u64, name: &str, selected: usize, new_name: &str| {
        let mut log = validations.borrow_mut();
        log.push(if space {
            format!("{revision}:{name}:{selected}:{new_name}")
        } else {
            format!("{revision}:{name}")
        });
        if selected == 2 && new_name.is_empty() {
            return None;
        }
        match name {
            "" => None,
            "  " | "bad address" if matches!(editor, Editor::PinnedUrl) => None,
            "zero" => Some(0),
            _ => Some(log.len() as u64),
        }
    };
    let emit = move |bytes: &[u8]| {
        messages
            .borrow_mut()
            .push(String::from_utf8(bytes.to_vec()).unwrap())
    };
    let check = validate.clone();
    let single = move |rev: u64, name: &str| check(rev, name, 0, "");
    let view = match editor {
        Editor::Space => ProfileEditor::mount_new_space(&mut ui, SESSION, validate, emit),
        Editor::PinnedUrl => ProfileEditor::mount_pinned_url(&mut ui, SESSION, single, emit),
        Editor::Profile => ProfileEditor::mount(&mut ui, SESSION, single, emit),
        Editor::Folder => ProfileEditor::mount_new_folder(&mut ui, SESSION, single, emit),
        Editor::Assigned => ProfileEditor::mount_assigned_profile(&mut ui, SESSION, single, emit),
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

struct Dialog {
    panel: u32,
    primary: u32,
    cancel: u32,
    limits: Vec<(u32, u32)>,
    submits: Vec<(u32, u32)>,
}

// The native host routes keys. Inspect its binding, then activate exactly the
// button referenced by the command without simulating OS keyboard delivery.
fn dialog_keys(ui: &mut Ui) -> Dialog {
    let mut commands = Commands::default();
    // SAFETY: Copy the IDs before calling the UI again.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        assert!(commands.len > 0 && !commands.data.is_null());
        let updates = std::slice::from_raw_parts(commands.data, commands.len);
        assert!(!updates.iter().any(|c| c.op == 15 && c.index == 1));
        let mut bindings = updates.iter().filter(|c| c.op == 77);
        let cmd = bindings.next().unwrap();
        assert!(bindings.next().is_none());
        Dialog {
            panel: cmd.id,
            primary: cmd.index,
            cancel: cmd.kind,
            submits: updates
                .iter()
                .filter(|c| c.op == 31)
                .map(|c| (c.id, c.index))
                .collect(),
            limits: updates
                .iter()
                .filter(|c| c.op == 67)
                .map(|c| (c.id, c.index))
                .collect(),
        }
    }
}

#[test]
fn dialog_targets_belong_to_the_current_form_and_retire_on_replacement() {
    for style in ["mac", "windows"] {
        for (editor, mode, action) in [
            (Editor::Profile, "create", "Create Profile"),
            (Editor::Profile, "edit", "Save"),
            (Editor::Space, "create", "Create"),
            (Editor::Folder, "create", "Create"),
            (Editor::Assigned, "create", "Create"),
            (Editor::PinnedUrl, "edit", "Save"),
        ] {
            let (mut ui, mut view, _, events) = mount_editor(editor);
            let present = |ui: &mut Ui, view: &mut ProfileEditor, revision| {
                let page = if matches!(editor, Editor::Space) {
                    let mut page = space_frame(revision, style, "Work", false);
                    page["profiles"]["selected"] = json!(2);
                    page["profiles"]["newName"] = json!("Studio");
                    page
                } else {
                    frame(revision, style, mode, "Work", false)
                };
                assert!(view.apply(revision, Some(page.to_string().as_bytes())));
                let keys = dialog_keys(ui);
                assert_eq!(keys.primary, id(ui, action));
                assert_eq!(keys.cancel, id(ui, "Cancel"));
                let nodes = ui.inspect();
                for child in nodes.iter().filter(|n| matches!(n.kind, 3 | 4)) {
                    let mut current = child.id;
                    while current != keys.panel {
                        current = nodes
                            .iter()
                            .find(|n| n.id == current)
                            .unwrap()
                            .parent
                            .unwrap();
                    }
                }
                let mode = if cfg!(any(target_os = "macos", windows)) {
                    3
                } else {
                    1
                };
                let fields: Vec<_> = nodes.iter().filter(|n| n.kind == 4).collect();
                assert_eq!(
                    fields.len(),
                    if matches!(editor, Editor::Space) {
                        2
                    } else {
                        1
                    }
                );
                assert_eq!(keys.submits.len(), fields.len());
                for field in fields {
                    assert!(keys.submits.contains(&(field.id, mode)));
                    for modifiers in [1, 2, 4, 8] {
                        event(ui, field.id, 3, "", modifiers);
                    }
                }
                assert!(events.borrow().is_empty());
                if cfg!(windows) && style == "windows" && matches!(editor, Editor::Profile) {
                    assert_eq!(keys.limits, [(id(ui, "Profile name"), 4096)]);
                } else {
                    assert!(keys.limits.is_empty());
                }
                keys
            };
            let old = present(&mut ui, &mut view, 1);
            let keys = present(&mut ui, &mut view, 2);
            assert!(!ui.inspect().iter().any(|n| n.id == old.panel));
            event(&mut ui, old.primary, 0, "", 0);
            event(&mut ui, old.cancel, 0, "", 0);
            assert!(events.borrow().is_empty());
            event(&mut ui, keys.primary, 0, "", 0);
            event(&mut ui, keys.cancel, 0, "", 0);
            assert_eq!(events.take(), [format!("1|{SESSION}|2|save|2")]);
            let final_keys = present(&mut ui, &mut view, 3);
            drop(view);
            event(&mut ui, final_keys.cancel, 0, "", 0);
            event(&mut ui, final_keys.primary, 0, "", 0);
            assert!(events.borrow().is_empty());
        }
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
        let escape = dialog_keys(&mut ui).cancel;
        event(&mut ui, field, 1, "", 0);
        assert!(ui
            .inspect()
            .iter()
            .any(|n| n.text.starts_with("Enter a name.")));
        event(&mut ui, save, 0, "", 0);
        if revision == 1 {
            event(&mut ui, cancel, 0, "", 0);
        }
        event(&mut ui, escape, 0, "", 0);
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

fn space_frame(revision: u64, style: &str, name: &str, failed: bool) -> Value {
    let mut page = frame(revision, style, "create", name, failed);
    page["profiles"] = json!({"labels":["Work","Work"],"selected":0,"newName":""});
    page
}

fn assert_focus(ui: &mut Ui, field: u32) {
    let mut commands = Commands::default();
    // SAFETY: Inspect the borrowed buffer before the next dispatch on this owned UI.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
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
}

#[test]
fn new_space_requests_name_focus_and_uses_only_committed_create_tickets() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, calls, events) = mount_editor(Editor::Space);
        let first = space_frame(1, style, "", false);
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
            .any(|n| n.text == "New Profile" || n.text.starts_with("Enter a name.")));
        assert_focus(&mut ui, field);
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
        assert_eq!(
            calls.take(),
            ["1::0:", "1:Work:0:", "1:zero:0:", "1:Studio:0:"]
        );
        assert!(!ui.inspect().iter().any(|n| n.text == "Saving changes…"));

        let retry = space_frame(2, style, "Studio", true);
        assert!(view.apply(2, Some(retry.to_string().as_bytes())));
        let failed = if style == "mac" {
            "The Space was not created. Check the profile and VPN connection, then try again."
        } else {
            "The change was not applied. Please try again."
        };
        assert!(ui.inspect().iter().any(|n| n.text == failed));
        event(&mut ui, create, 0, "", 0);
        let escape = dialog_keys(&mut ui).cancel;
        event(&mut ui, escape, 0, "", 0);
        assert_eq!(events.take(), [format!("1|{SESSION}|2|cancel")]);
        let next = space_frame(3, style, "Studio", false);
        assert!(view.apply(3, Some(next.to_string().as_bytes())));
        let button = id(&ui, "Create");
        let mut edit = space_frame(4, style, "Other", false);
        edit["mode"] = json!("edit");
        assert!(!view.apply(4, Some(edit.to_string().as_bytes())));
        assert!(!ui.inspect().iter().any(|n| n.label == "Name"));
        event(&mut ui, button, 0, "", 0);
        assert!(events.borrow().is_empty());
        assert_eq!(calls.take(), ["2:Studio:0:", "3:Studio:0:"]);
    }
}

#[test]
fn profile_changes_preserve_commits_and_retry_replaces_both_fields() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, calls, events) = mount_editor(Editor::Space);
        let page = space_frame(1, style, "Studio", false);
        assert!(view.apply(1, Some(page.to_string().as_bytes())));
        let menu = id(&ui, "Profile");
        let name = id(&ui, "Name");
        let create = id(&ui, "Create");
        menus::assert_options(
            &mut ui,
            [menu],
            [&[("0", "Work"), ("1", "Work"), ("2", "New Profile…")]],
            [0],
        );
        assert!(menus::pick(&mut ui, menu, 1));
        assert!(menus::pick(&mut ui, menu, 2));
        let profile = id(&ui, "Profile name");
        assert_eq!(
            ui.inspect()
                .iter()
                .any(|n| n.text == "Created together with this Space."),
            style == "mac"
        );
        event(&mut ui, create, 0, "", 0);
        event(&mut ui, profile, 1, "Team", 0);
        event(&mut ui, profile, 1, "marked", 1);
        event(&mut ui, name, 1, "Office", 0);
        event(&mut ui, name, 3, "", 0);
        event(&mut ui, create, 0, "", 0);
        assert!(events.borrow().is_empty());
        assert!(menus::pick(&mut ui, menu, 0));
        assert!(!ui.inspect().iter().any(|n| n.label == "Profile name"));
        event(&mut ui, profile, 1, "removed", 0);
        event(&mut ui, profile, 3, "", 0);
        assert!(menus::pick(&mut ui, menu, 2));
        let restored = id(&ui, "Profile name");
        assert_ne!(profile, restored);
        assert_eq!(name, id(&ui, "Name"));
        assert!(ui
            .inspect()
            .iter()
            .any(|n| n.id == restored && n.text == "Team"));
        event(&mut ui, name, 1, "marked", 1);
        event(&mut ui, restored, 1, "Team|2", 0);
        event(&mut ui, restored, 3, "", 0);
        assert!(events.borrow().is_empty());
        event(&mut ui, name, 1, "New", 2);
        event(&mut ui, restored, 3, "", 0);
        event(&mut ui, create, 0, "", 0);
        assert_eq!(events.take(), [format!("1|{SESSION}|1|save|9")]);
        assert_eq!(
            calls.take(),
            [
                "1:Studio:0:",
                "1:Studio:1:",
                "1:Studio:2:",
                "1:Studio:2:Team",
                "1:Office:2:Team",
                "1:Office:0:Team",
                "1:Office:2:Team",
                "1:Office:2:Team|2",
                "1:New:2:Team|2"
            ]
        );
        let mut retry = space_frame(2, style, "New", true);
        retry["profiles"]["selected"] = json!(2);
        retry["profiles"]["newName"] = json!("Team|2");
        assert!(view.apply(2, Some(retry.to_string().as_bytes())));
        let current = id(&ui, "Profile name");
        assert!(ui
            .inspect()
            .iter()
            .any(|n| n.id == current && n.text == "Team|2"));
        let _ = menus::pick(&mut ui, menu, 1);
        event(&mut ui, restored, 3, "", 0);
        event(&mut ui, create, 0, "", 0);
        assert!(events.borrow().is_empty());
        assert_eq!(calls.take(), ["2:New:2:Team|2"]);
        event(&mut ui, current, 3, "", 0);
        assert_eq!(events.take(), [format!("1|{SESSION}|2|save|1")]);
    }
}

#[test]
fn only_space_creation_accepts_bounded_named_profile_choices() {
    let (_, mut profile, _, _) = mount();
    let page = space_frame(1, "mac", "Studio", false);
    assert!(!profile.apply(1, Some(page.to_string().as_bytes())));
    let (mut ui, mut view, calls, events) = mount_editor(Editor::Space);
    assert!(!view.apply(
        1,
        Some(
            frame(1, "mac", "create", "Studio", false)
                .to_string()
                .as_bytes()
        )
    ));
    let mut rev = 1;
    for choices in [
        Value::Null,
        json!([["Work"], 0, ""]),
        json!({"labels":["Work"],"selected":0}),
        json!({"labels":["Work"],"selected":0,"newName":"","id":"private"}),
        json!({"labels":[],"selected":0,"newName":""}),
        json!({"labels":["Work"],"selected":2,"newName":""}),
        json!({"labels":["  "],"selected":0,"newName":""}),
        json!({"labels":["Bad\n"],"selected":0,"newName":""}),
        json!({"labels":["é".repeat(2049)],"selected":0,"newName":""}),
        json!({"labels":vec!["A";257],"selected":0,"newName":""}),
        json!({"labels":vec!["A".repeat(4096);16],"selected":0,"newName":""}),
        json!({"labels":["Work"],"selected":0,"newName":"Bad\n"}),
        json!({"labels":["Work"],"selected":1,"newName":"😀".repeat(2049)}),
    ] {
        rev += 1;
        let mut good = space_frame(rev, "windows", "Studio", false);
        good["profiles"]["labels"] = json!(vec!["A"; 256]);
        assert!(view.apply(rev, Some(good.to_string().as_bytes())));
        let old = id(&ui, "Create");
        rev += 1;
        let mut bad = space_frame(rev, "windows", "Studio", false);
        bad["profiles"] = choices;
        assert!(!view.apply(rev, Some(bad.to_string().as_bytes())));
        assert!(!ui.inspect().iter().any(|n| n.label == "Profile"));
        event(&mut ui, old, 0, "", 0);
        assert_eq!(calls.take(), [format!("{}:Studio:0:", rev - 1)]);
    }
    assert!(events.borrow().is_empty());
}

#[test]
fn batched_selection_and_save_use_the_live_profile_and_committed_space_name() {
    for style in ["mac", "windows"] {
        for by_return in [true, false] {
            let (mut ui, mut view, calls, events) = mount_editor(Editor::Space);
            let page = space_frame(1, style, "Studio", false);
            assert!(view.apply(1, Some(page.to_string().as_bytes())));
            let menu = id(&ui, "Profile");
            let name = id(&ui, "Name");
            let create = id(&ui, "Create");
            eidos::batch(|| {
                assert!(menus::pick(&mut ui, menu, 1));
                if by_return {
                    event(&mut ui, name, 1, "Office", 0);
                    event(&mut ui, name, 3, "", 0);
                } else {
                    event(&mut ui, create, 0, "", 0);
                }
            });
            let expected = if by_return {
                "1:Office:1:"
            } else {
                "1:Studio:1:"
            };
            assert_eq!(calls.take(), ["1:Studio:0:", expected]);
            assert_eq!(events.take(), [format!("1|{SESSION}|1|save|2")]);
        }
    }
}

#[test]
fn batched_hidden_edits_and_return_are_inert_and_marked_space_blocks_create() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, calls, events) = mount_editor(Editor::Space);
        let mut page = space_frame(1, style, "Studio", false);
        page["profiles"]["selected"] = json!(2);
        page["profiles"]["newName"] = json!("Team");
        assert!(view.apply(1, Some(page.to_string().as_bytes())));
        let menu = id(&ui, "Profile");
        let name = id(&ui, "Name");
        let profile = id(&ui, "Profile name");
        let create = id(&ui, "Create");
        eidos::batch(|| {
            assert!(menus::pick(&mut ui, menu, 1));
            event(&mut ui, profile, 1, "queued", 0);
            event(&mut ui, profile, 3, "", 0);
            event(&mut ui, name, 1, "marked", 1);
            event(&mut ui, create, 0, "", 0);
        });
        assert!(events.borrow().is_empty());
        assert!(menus::pick(&mut ui, menu, 2));
        let current = id(&ui, "Profile name");
        assert!(ui
            .inspect()
            .iter()
            .any(|n| n.id == current && n.text == "Team"));
        eidos::batch(|| {
            event(&mut ui, name, 1, "Office", 2);
            event(&mut ui, name, 3, "", 0);
        });
        assert_eq!(
            calls.take(),
            [
                "1:Studio:2:Team",
                "1:Studio:1:Team",
                "1:Studio:2:Team",
                "1:Office:2:Team"
            ]
        );
        assert_eq!(events.take(), [format!("1|{SESSION}|1|save|4")]);
    }
}

#[test]
fn addressed_space_items_share_name_submission_and_use_their_own_copy() {
    for (editor, title, subtitle) in [
        (Editor::Folder, "New Folder", "Keep related pins together."),
        (
            Editor::Assigned,
            "New Profile",
            "This Space’s tabs will reopen with separate cookies and sign-ins.",
        ),
    ] {
        for style in ["mac", "windows"] {
            let (mut ui, mut view, calls, events) = mount_editor(editor);
            let page = frame(1, style, "create", "", false);
            assert!(view.apply(1, Some(page.to_string().as_bytes())));
            let nodes = ui.inspect();
            let has = |text: &str| nodes.iter().any(|n| n.text == text);
            assert!(has(title));
            assert_eq!(has(subtitle), style == "mac");
            let caption = "This space’s tabs will reopen in the new profile, with separate cookies and logins.";
            assert_eq!(
                has(caption),
                style == "windows" && matches!(editor, Editor::Assigned)
            );
            assert!(!has("Create Profile") && !has("Save"));
            assert!(!nodes.iter().any(|n| n.label == "Profile"
                || n.label == "Profile name"
                || n.text.starts_with("Enter a name.")));
            let name = id(&ui, "Name");
            assert_focus(&mut ui, name);
            let create = id(&ui, "Create");
            let cancel = id(&ui, "Cancel");
            event(&mut ui, create, 0, "", 0);
            event(&mut ui, name, 1, "Work|1", 0);
            event(&mut ui, name, 1, "pending", 1);
            event(&mut ui, create, 0, "", 0);
            assert!(events.borrow().is_empty());
            event(&mut ui, name, 1, "Atlas", 2);
            event(&mut ui, name, 3, "", 0);
            event(&mut ui, create, 0, "", 0);
            event(&mut ui, cancel, 0, "", 0);
            assert_eq!(events.take(), [format!("1|{SESSION}|1|save|3")]);
            assert_eq!(calls.take(), ["1:", "1:Work|1", "1:Atlas"]);

            let retry = frame(2, style, "create", "Atlas", true);
            assert_eq!(
                view.apply(2, Some(retry.to_string().as_bytes())),
                style == "windows"
            );
            event(&mut ui, name, 1, "stale", 0);
            event(&mut ui, create, 0, "", 0);
            assert!(events.borrow().is_empty());
            if style == "windows" {
                let current = id(&ui, "Name");
                assert_ne!(current, name);
                assert!(ui
                    .inspect()
                    .iter()
                    .any(|n| n.id == current && n.text == "Atlas"));
                assert!(ui
                    .inspect()
                    .iter()
                    .any(|n| n.text == "The change was not applied. Please try again."));
                let retry = id(&ui, "Create");
                event(&mut ui, retry, 0, "", 0);
                assert_eq!(calls.take(), ["2:Atlas"]);
                assert_eq!(events.take(), [format!("1|{SESSION}|2|save|1")]);
            } else {
                assert!(calls.borrow().is_empty());
                assert!(!ui.inspect().iter().any(|n| n.label == "Name"));
            }
        }
    }
}

#[test]
fn addressed_space_items_reject_edits_and_picker_data_and_allow_cancel() {
    for editor in [Editor::Folder, Editor::Assigned] {
        let (mut ui, mut view, calls, events) = mount_editor(editor);
        let edit = frame(1, "mac", "edit", "Work", false);
        let space = space_frame(2, "windows", "Work", false);
        assert!(!view.apply(1, Some(edit.to_string().as_bytes())));
        assert!(!view.apply(2, Some(space.to_string().as_bytes())));
        assert!(calls.borrow().is_empty());
        let page = frame(3, "mac", "create", "", false);
        assert!(view.apply(3, Some(page.to_string().as_bytes())));
        let cancel = id(&ui, "Cancel");
        let escape = dialog_keys(&mut ui).cancel;
        event(&mut ui, cancel, 0, "", 0);
        event(&mut ui, escape, 0, "", 0);
        assert_eq!(events.take(), [format!("1|{SESSION}|3|cancel")]);
    }
}

#[test]
fn pinned_url_attempts_report_invalid_input_without_emitting_and_accept_correction() {
    for (style, label, error) in [
        ("mac", "Name or URL", "Enter a valid browser address."),
        (
            "windows",
            "Saved URL",
            "Enter a full address, such as https://example.com.",
        ),
    ] {
        let (mut ui, mut view, calls, events) = mount_editor(Editor::PinnedUrl);
        let initial = frame(1, style, "edit", "https://pin.invalid/", false);
        assert!(view.apply(1, Some(initial.to_string().as_bytes())));
        let field = id(&ui, label);
        let save = id(&ui, "Save");
        assert_focus(&mut ui, field);
        let nodes = ui.inspect();
        assert!(nodes.iter().any(|n| n.text == "Edit Pinned Page"));
        assert!(nodes
            .iter()
            .any(|n| n.id == field && n.text == "https://pin.invalid/"));
        assert_eq!(
            nodes.iter().any(|n| n.text == "Saved URL"),
            style == "windows"
        );
        assert!(!nodes
            .iter()
            .any(|n| n.text == "Name"
                || n.text == "Keep sign-ins, history, and extensions separate."));
        event(&mut ui, field, 1, "marked", 1);
        event(&mut ui, save, 0, "", 0);
        event(&mut ui, field, 1, "bad address", 2);
        assert!(!ui.inspect().iter().any(|n| n.text == error));
        event(&mut ui, field, 1, "pending", 1);
        event(&mut ui, field, 3, "", 0);
        event(&mut ui, save, 0, "", 0);
        assert!(!ui.inspect().iter().any(|n| n.text == error));
        event(&mut ui, field, 1, "bad address", 2);
        event(&mut ui, save, 0, "", 0);
        assert!(ui.inspect().iter().any(|n| n.text == error));
        event(&mut ui, field, 1, "zero", 0);
        event(&mut ui, field, 3, "", 0);
        assert!(events.borrow().is_empty());
        assert_eq!(id(&ui, label), field);
        event(&mut ui, field, 1, "https://next.invalid/", 0);
        event(&mut ui, field, 3, "", 0);
        event(&mut ui, save, 0, "", 0);
        assert_eq!(events.take(), [format!("1|{SESSION}|1|save|4")]);
        assert_eq!(
            calls.take(),
            [
                "1:https://pin.invalid/",
                "1:bad address",
                "1:zero",
                "1:https://next.invalid/"
            ]
        );
        let retry = frame(2, style, "edit", "https://next.invalid/", true);
        assert_eq!(
            view.apply(2, Some(retry.to_string().as_bytes())),
            style == "windows"
        );
        event(&mut ui, field, 1, "stale", 0);
        event(&mut ui, save, 0, "", 0);
        assert!(events.borrow().is_empty());
        if style == "windows" {
            let current = id(&ui, label);
            assert_ne!(current, field);
            assert!(ui
                .inspect()
                .iter()
                .any(|n| n.id == current && n.text == "https://next.invalid/"));
            assert!(ui
                .inspect()
                .iter()
                .any(|n| n.text == "The change was not applied. Please try again."));
            let retry = id(&ui, "Save");
            event(&mut ui, retry, 0, "", 0);
            assert_eq!(events.take(), [format!("1|{SESSION}|2|save|1")]);
            assert_eq!(calls.take(), ["2:https://next.invalid/"]);
        } else {
            assert!(!ui.inspect().iter().any(|n| n.label == label));
            assert!(calls.borrow().is_empty());
        }
    }
}

#[test]
fn pinned_url_only_accepts_edit_and_honors_blank_submission_and_cancel() {
    for (style, label) in [("mac", "Name or URL"), ("windows", "Saved URL")] {
        let (mut ui, mut view, calls, events) = mount_editor(Editor::PinnedUrl);
        let create = frame(1, style, "create", "", false);
        assert!(!view.apply(1, Some(create.to_string().as_bytes())));
        let mut extra = space_frame(2, style, "", false);
        extra["mode"] = json!("edit");
        assert!(!view.apply(2, Some(extra.to_string().as_bytes())));
        assert!(calls.borrow().is_empty());
        let page = frame(3, style, "edit", "https://pin.invalid/", false);
        assert!(view.apply(3, Some(page.to_string().as_bytes())));
        let field = id(&ui, label);
        let save = id(&ui, "Save");
        let cancel = id(&ui, "Cancel");
        event(&mut ui, field, 1, "  ", 0);
        event(&mut ui, field, 14, "", 1);
        event(&mut ui, save, 0, "", 0);
        event(&mut ui, field, 3, "", 0);
        assert!(!ui.inspect().iter().any(|n| n.text.starts_with("Enter a ")));
        event(&mut ui, field, 14, "", 0);
        event(&mut ui, field, 3, "", 1);
        assert!(!ui.inspect().iter().any(|n| n.text.starts_with("Enter a ")));
        event(&mut ui, save, 0, "", 0);
        assert_eq!(
            ui.inspect().iter().any(|n| n.text.starts_with("Enter a ")),
            style == "windows"
        );
        event(&mut ui, field, 3, "", 0);
        assert!(ui.inspect().iter().any(|n| n.text.starts_with("Enter a ")));
        event(&mut ui, field, 14, "", 1);
        event(&mut ui, cancel, 0, "", 0);
        event(&mut ui, field, 14, "", 0);
        event(&mut ui, field, 1, "late", 0);
        assert_eq!(events.take(), [format!("1|{SESSION}|3|cancel")]);
        assert_eq!(calls.take(), ["3:https://pin.invalid/", "3:  "]);
    }
}

fn primary_enabled(ui: &mut Ui, button: u32) -> bool {
    let mut commands = Commands::default();
    // SAFETY: Read the synthetic UI's borrowed updates before the next dispatch.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        assert!(commands.len > 0 && !commands.data.is_null());
        let updates = std::slice::from_raw_parts(commands.data, commands.len);
        let last = updates
            .iter()
            .rev()
            .find(|c| c.id == button && c.op == 5 && c.appearance.mask & (1 << 7) != 0)
            .unwrap();
        last.appearance.enabled != 0
    }
}

#[test]
fn unchanged_preedit_blocks_primary_and_return_without_revalidating() {
    for style in ["mac", "windows"] {
        let profile = if style == "mac" {
            "Name"
        } else {
            "Profile name"
        };
        let url = if style == "mac" {
            "Name or URL"
        } else {
            "Saved URL"
        };
        for (editor, mode, label, button) in [
            (Editor::Profile, "create", profile, "Create Profile"),
            (Editor::Profile, "edit", profile, "Save"),
            (Editor::Assigned, "create", "Name", "Create"),
            (Editor::Folder, "create", "Name", "Create"),
            (Editor::PinnedUrl, "edit", url, "Save"),
        ] {
            let (mut ui, mut view, calls, events) = mount_editor(editor);
            let initial = if matches!(editor, Editor::PinnedUrl) {
                "https://pin.invalid/"
            } else {
                "Team"
            };
            let page = frame(1, style, mode, initial, false);
            assert!(view.apply(1, Some(page.to_string().as_bytes())));
            let field = id(&ui, label);
            let primary = id(&ui, button);
            assert_focus(&mut ui, field);
            eidos::batch(|| {
                event(&mut ui, field, 14, "", 1);
                event(&mut ui, primary, 0, "", 0);
                event(&mut ui, field, 3, "", 0);
            });
            assert!(!primary_enabled(&mut ui, primary));
            event(&mut ui, field, 1, initial, 1);
            event(&mut ui, field, 3, "", 0);
            event(&mut ui, primary, 0, "", 0);
            assert!(events.borrow().is_empty());
            event(&mut ui, field, 1, initial, 2);
            assert!(primary_enabled(&mut ui, primary));
            assert_eq!(id(&ui, label), field);
            assert_eq!(calls.take(), [format!("1:{initial}")]);
            assert!(events.borrow().is_empty());
            event(&mut ui, primary, 0, "", 0);
            assert_eq!(events.take(), [format!("1|{SESSION}|1|save|1")]);
        }
    }
}

#[test]
fn either_space_field_blocks_the_other_until_composition_ends_or_inline_is_hidden() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, calls, events) = mount_editor(Editor::Space);
        let mut page = space_frame(1, style, "Studio", false);
        page["profiles"]["selected"] = json!(2);
        page["profiles"]["newName"] = json!("Team");
        assert!(view.apply(1, Some(page.to_string().as_bytes())));
        let name = id(&ui, "Name");
        let profile = id(&ui, "Profile name");
        let menu = id(&ui, "Profile");
        let create = id(&ui, "Create");
        assert_focus(&mut ui, name);
        for (marked, peer) in [(name, profile), (profile, name)] {
            eidos::batch(|| {
                event(&mut ui, marked, 14, "", 1);
                event(&mut ui, peer, 3, "", 0);
                event(&mut ui, create, 0, "", 0);
            });
            assert!(!primary_enabled(&mut ui, create));
            assert!(events.borrow().is_empty());
            event(&mut ui, marked, 14, "", 0);
            assert!(primary_enabled(&mut ui, create));
        }
        event(&mut ui, profile, 14, "", 1);
        assert!(menus::pick(&mut ui, menu, 0));
        assert!(primary_enabled(&mut ui, create));
        assert!(!ui.inspect().iter().any(|n| n.label == "Profile name"));
        assert!(menus::pick(&mut ui, menu, 2));
        let fresh = id(&ui, "Profile name");
        assert_ne!(profile, fresh);
        event(&mut ui, fresh, 14, "", 1);
        event(&mut ui, profile, 14, "", 0);
        event(&mut ui, name, 3, "", 0);
        assert!(!primary_enabled(&mut ui, create));
        assert!(events.borrow().is_empty());
        event(&mut ui, fresh, 14, "", 0);
        event(&mut ui, name, 3, "", 0);
        assert_eq!(events.take(), [format!("1|{SESSION}|1|save|3")]);
        assert_eq!(
            calls.take(),
            ["1:Studio:2:Team", "1:Studio:0:Team", "1:Studio:2:Team"]
        );
    }
}

#[path = "profile_editor/icons.rs"]
mod icons;

#[path = "profile_editor/emoji.rs"]
mod emoji;

#[path = "profile_editor/tab_icon.rs"]
mod tab_icon;
