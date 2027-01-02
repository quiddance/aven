use super::*;
use aven_sidebar_view::RenameExit;
use eidos::{eidos_ui_focus, eidos_ui_updates, Commands};

fn mount_editor() -> (Ui, SidebarView, Events) {
    let mut ui = Ui::new("Sidebar", "space.aven.component", 320., 720.);
    let log = Events::default();
    let menu = log.clone();
    let edits = log.clone();
    let exits = log.clone();
    let view = SidebarView::mount_with_rename(
        &mut ui,
        |_| panic!("unexpected row activation"),
        move |bytes| menu.borrow_mut().push(bytes.to_vec()),
        move |session, revision, draft| {
            edits
                .borrow_mut()
                .push(format!("{session}:{revision}:{draft}").into_bytes());
            draft != "denied"
        },
        move |bytes| exits.borrow_mut().push(bytes.to_vec()),
    );
    ui.on_snapshot(|_| Ok(()));
    (ui, view, log)
}

fn editor(style: &str) -> Value {
    json!({"version":1,"window":id(0),"space":id(1),"presentation":id(201),"session":id(501),
        "tab":id(7),"revision":1,"title":"Regular","draft":"Regular","style":style,"failed":false})
}

fn present(view: &SidebarView, frame: &Value) -> bool {
    view.apply_with_rename(
        &id(0),
        &id(1),
        Some((&id(201), DATA, frame.to_string().as_bytes())),
    )
}

fn event(ui: &mut Ui, field: u32, kind: u32, text: &str, phase: u8) {
    let bytes = Bytes {
        data: text.as_ptr(),
        len: text.len(),
    };
    // SAFETY: the UI and borrowed bytes live through this call.
    assert_eq!(unsafe { eidos_ui_event(ui, field, kind, bytes, phase) }, 1);
}

fn focus(ui: &mut Ui, field: u32) {
    let bytes = [1u32.to_le_bytes(), field.to_le_bytes(), 0u32.to_le_bytes()].concat();
    let snapshot = Bytes {
        data: bytes.as_ptr(),
        len: bytes.len(),
    };
    // SAFETY: the snapshot and owned UI stay live for this synchronous call.
    assert_eq!(unsafe { eidos_ui_focus(ui, snapshot) }, 1);
}

#[test]
fn menu_to_inline_editor_replaces_only_the_addressed_row() {
    for style in ["mac", "windows"] {
        let (mut ui, view, log) = mount_editor();
        let mut menu = frame(1);
        menu["editing"] = editing(style, false);
        assert!(apply(&view, 1, &menu));
        let neighbor = node(&ui, "Pinned");
        let row = node(&ui, "Regular");
        let opening = open(&mut ui, row);
        invoke(&mut ui, &opening, if style == "mac" { 2 } else { 5 });
        assert_eq!(log.take(), [format!("1|{}|1|rename", id(101)).into_bytes()]);
        let plain = node(&ui, "Regular");
        batch(|| {
            assert!(present(&view, &editor(style)));
            click(&mut ui, plain);
            invoke(&mut ui, &opening, 1);
        });
        assert_eq!(neighbor, node(&ui, "Pinned"));
        assert!(!ui.inspect().iter().any(|n| n.label == "Regular"));
        let field = node(&ui, "Rename Regular");
        let mut commands = Commands::default();
        // SAFETY: read the borrowed update buffer before any other UI operation.
        unsafe {
            assert_eq!(eidos_ui_updates(&mut ui, &mut commands), 1);
            assert!(!commands.data.is_null() && commands.len > 0);
            let updates = std::slice::from_raw_parts(commands.data, commands.len);
            for op in [13, 75] {
                assert!(updates.iter().any(|c| c.id == field && c.op == op));
            }
            assert!(updates
                .iter()
                .any(|c| c.id == field && c.op == 31 && c.index == 3));
        }
        focus(&mut ui, field);
        event(&mut ui, field, 14, "", 1);
        event(&mut ui, field, 3, "", 0);
        assert!(!view.finish_rename(&id(501), 1, RenameExit::Cancel));
        event(&mut ui, field, 1, "marked", 1);
        event(&mut ui, field, 3, "", 0);
        assert!(log.borrow().is_empty());
        event(&mut ui, field, 1, "  Name  ", 2);
        event(&mut ui, field, 3, "", 1);
        event(&mut ui, field, 3, "", 0);
        event(&mut ui, field, 3, "", 0);
        assert_eq!(
            log.take(),
            [
                format!("{}:1:  Name  ", id(501)).into_bytes(),
                format!("1|{}|1|submit", id(501)).into_bytes(),
            ]
        );
        assert!(view.apply(&id(0), &id(1), Some((&id(202), DATA))));
        assert_eq!(neighbor, node(&ui, "Pinned"));
        assert!(!ui.inspect().iter().any(|n| n.id == field));
    }
}

#[test]
fn retry_preserves_the_windows_field_and_requires_the_same_draft() {
    let (mut ui, view, log) = mount_editor();
    let mut page = editor("windows");
    assert!(present(&view, &page));
    let field = node(&ui, "Rename Regular");
    focus(&mut ui, field);
    event(&mut ui, field, 1, "Draft", 0);
    event(&mut ui, field, 3, "", 0);
    page["draft"] = json!("Draft");
    page["failed"] = json!(true);
    page["revision"] = json!(2);
    assert!(present(&view, &page));
    assert_eq!(field, node(&ui, "Rename Regular"));
    assert!(ui
        .inspect()
        .iter()
        .any(|n| n.id == field && n.text == "Draft"));
    assert!(ui
        .inspect()
        .iter()
        .any(|n| n.text == "Could not rename this tab. Press Enter to retry."));
    assert!(!view.finish_rename(&id(501), 1, RenameExit::Cancel));
    event(&mut ui, field, 3, "", 0);
    assert_eq!(
        log.take(),
        [
            format!("{}:1:Draft", id(501)).into_bytes(),
            format!("1|{}|1|submit", id(501)).into_bytes(),
            format!("1|{}|2|submit", id(501)).into_bytes(),
        ]
    );
    page["draft"] = json!("changed");
    page["revision"] = json!(3);
    assert!(!present(&view, &page));
}

#[test]
fn explicit_exit_requires_current_session_focus_and_composition() {
    for (blur, composing, suffix) in [
        (false, false, "cancel"),
        (true, false, "blur"),
        (true, true, "cancel"),
    ] {
        let (mut ui, view, log) = mount_editor();
        assert!(present(&view, &editor("windows")));
        let field = node(&ui, "Rename Regular");
        assert!(!view.finish_rename(&id(501), 1, RenameExit::Blur));
        focus(&mut ui, field);
        assert!(!view.finish_rename(&id(502), 1, RenameExit::Cancel));
        assert!(!view.finish_rename(&id(501), 1, RenameExit::Blur));
        if composing {
            event(&mut ui, field, 14, "", 1);
        }
        let reason = if blur {
            focus(&mut ui, 0);
            RenameExit::Blur
        } else {
            RenameExit::Cancel
        };
        assert!(view.finish_rename(&id(501), 1, reason));
        assert!(!view.finish_rename(&id(501), 1, RenameExit::Blur));
        assert_eq!(
            log.take(),
            [format!("1|{}|1|{suffix}", id(501)).into_bytes()]
        );
    }
}

#[test]
fn replacement_and_denial_retire_queued_callbacks() {
    let (mut ui, view, log) = mount_editor();
    let mut page = editor("mac");
    assert!(present(&view, &page));
    let old = node(&ui, "Rename Regular");
    focus(&mut ui, old);
    batch(|| {
        page["session"] = json!(id(502));
        assert!(present(&view, &page));
        event(&mut ui, old, 1, "stale", 0);
        event(&mut ui, old, 3, "", 0);
    });
    let field = node(&ui, "Rename Regular");
    assert_ne!(field, old);
    focus(&mut ui, field);
    event(&mut ui, field, 1, "denied", 0);
    assert_eq!(log.take(), [format!("{}:1:denied", id(502)).into_bytes()]);
    assert!(!ui.inspect().iter().any(|n| n.id == field));
    assert!(!present(&view, &page));
}

#[test]
fn only_a_fresh_scoped_regular_row_can_open() {
    let (_ui, view, _) = mount_editor();
    for (key, value) in [
        ("window", json!(id(3))),
        ("space", json!(id(3))),
        ("presentation", json!(id(3))),
        ("session", json!(id(7))),
        ("tab", json!(id(8))),
        ("draft", json!("changed")),
        ("title", json!("wrong")),
        ("style", json!("Mac")),
        ("failed", json!(true)),
        ("extra", Value::Null),
        ("revision", json!(2)),
    ] {
        let mut invalid = editor("mac");
        invalid[key] = value;
        assert!(!present(&view, &invalid));
    }
    assert!(present(&view, &editor("mac")));
}

#[test]
fn retry_while_unfocused_needs_a_new_focus_cycle_after_blur_or_return() {
    for submit in [false, true] {
        let (mut ui, view, log) = mount_editor();
        let mut page = editor("windows");
        assert!(present(&view, &page));
        let field = node(&ui, "Rename Regular");
        focus(&mut ui, field);
        event(&mut ui, field, 1, "Draft", 0);
        if submit {
            event(&mut ui, field, 3, "", 0);
        }
        focus(&mut ui, 0);
        if !submit {
            assert!(view.finish_rename(&id(501), 1, RenameExit::Blur));
        }
        page["failed"] = json!(true);
        page["revision"] = json!(2);
        page["draft"] = json!("Draft");
        assert!(present(&view, &page));
        assert!(!view.finish_rename(&id(501), 2, RenameExit::Blur));
        assert_eq!(log.borrow().len(), 2);
        focus(&mut ui, field);
        assert!(view.finish_rename(&id(501), 2, RenameExit::Cancel));
    }
}

#[test]
fn batched_session_reuse_cannot_restore_retired_drafts_or_handlers() {
    let (mut ui, view, log) = mount_editor();
    let page = editor("windows");
    assert!(present(&view, &page));
    let old = node(&ui, "Rename Regular");
    focus(&mut ui, old);
    event(&mut ui, old, 1, "private draft", 0);
    assert_eq!(
        log.take(),
        [format!("{}:1:private draft", id(501)).into_bytes()]
    );
    batch(|| {
        let mut other = page.clone();
        other["session"] = json!(id(502));
        assert!(present(&view, &other));
        assert!(present(&view, &page));
        event(&mut ui, old, 1, "stale", 0);
        event(&mut ui, old, 3, "", 0);
    });
    assert!(log.borrow().is_empty());
    let fresh = node(&ui, "Rename Regular");
    assert_ne!(old, fresh);
    assert!(ui
        .inspect()
        .iter()
        .any(|n| n.id == fresh && n.text == "Regular"));
    focus(&mut ui, fresh);
    event(&mut ui, fresh, 1, "Fresh", 0);
    event(&mut ui, fresh, 3, "", 0);
    assert_eq!(
        log.take(),
        [
            format!("{}:1:Fresh", id(501)).into_bytes(),
            format!("1|{}|1|submit", id(501)).into_bytes(),
        ]
    );
}
