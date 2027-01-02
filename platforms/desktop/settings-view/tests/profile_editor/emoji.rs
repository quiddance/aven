use super::*;

fn editor(mac: bool) -> (Ui, ProfileEditor, Log, Log) {
    let mut ui = Ui::new("Profile", "space.aven.component", 460., 540.);
    let calls = Log::default();
    let events = Log::default();
    let log = calls.clone();
    let output = events.clone();
    let editor = ProfileEditor::mount_with_emoji(
        &mut ui,
        SESSION,
        |_| true,
        move |raw| {
            if mac && raw == "🌏x" {
                "🌏".into()
            } else {
                raw.into()
            }
        },
        move |rev, name, preset, text| {
            let mut log = log.borrow_mut();
            log.push(format!("{rev}:{name}:{preset}:{text}"));
            (text != "bad").then_some(log.len() as u64)
        },
        move |bytes| {
            output
                .borrow_mut()
                .push(String::from_utf8(bytes.to_vec()).unwrap())
        },
    )
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, editor, calls, events)
}

fn page(rev: u64, style: &str, preset: i32, text: &str) -> Value {
    let mut frame = frame(rev, style, "edit", "Work", rev > 1);
    frame["icons"] = json!({"selected":preset,"emoji":text});
    frame
}

fn value(ui: &Ui) -> String {
    ui.inspect()
        .into_iter()
        .find(|n| n.label == "Emoji")
        .unwrap()
        .text
}

#[test]
fn emoji_field_normalizes_commits_and_blocks_submission_during_composition() {
    for style in ["mac", "windows"] {
        let mac = style == "mac";
        let (mut ui, mut editor, calls, events) = editor(mac);
        assert!(editor.apply(1, Some(page(1, style, 1, "").to_string().as_bytes())));
        let field = id(&ui, "Emoji");
        let name = id(&ui, if mac { "Name" } else { "Profile name" });
        let save = id(&ui, "Save");
        let mut commands = Commands::default();
        // SAFETY: Inspect commands before the next operation on this owned UI.
        unsafe {
            assert_eq!(eidos_ui_updates(&mut ui, &mut commands), 1);
            assert!(!commands.data.is_null() && commands.len > 0);
            let updates = std::slice::from_raw_parts(commands.data, commands.len);
            let options = updates
                .iter()
                .filter(|c| c.op == 84)
                .map(|c| (c.id, c.index))
                .collect::<Vec<_>>();
            assert_eq!(options, [(field, if mac { 1 } else { 3 })]);
            let focus = updates
                .iter()
                .filter(|c| c.op == 13)
                .map(|c| c.id)
                .collect::<Vec<_>>();
            assert_eq!(focus, [name]);
            if mac {
                let hint = updates
                    .iter()
                    .find(|c| c.id == field && c.op == 69)
                    .unwrap();
                assert_eq!(
                    std::slice::from_raw_parts(hint.text.data, hint.text.len),
                    "☺".as_bytes()
                );
            } else if cfg!(target_os = "windows") {
                assert!(updates
                    .iter()
                    .any(|c| c.id == field && c.op == 67 && c.index == 64));
            }
        }
        for (marked, peer) in [(name, field), (field, name)] {
            event(&mut ui, marked, 14, "", 1);
            event(&mut ui, peer, 3, "", 0);
            event(&mut ui, save, 0, "", 0);
            event(&mut ui, marked, 14, "", 0);
        }
        event(&mut ui, field, 1, "🌏", 1);
        event(&mut ui, name, 3, "", 0);
        assert_eq!(calls.take(), ["1:Work:1:"]);
        assert!(events.borrow().is_empty());
        event(&mut ui, field, 1, "🌏x", 2);
        let text = if mac { "🌏" } else { "🌏x" };
        assert_eq!(id(&ui, "Emoji"), field);
        assert_eq!(value(&ui), text);
        assert_eq!(calls.take(), [format!("1:Work:-1:{text}")]);
        event(&mut ui, field, 1, "bad", 0);
        event(&mut ui, save, 0, "", 0);
        assert!(events.borrow().is_empty());
        event(&mut ui, field, 1, "", 0);
        event(&mut ui, field, 3, "", 0);
        assert_eq!(
            calls.take(),
            [
                "1:Work:-1:bad",
                if mac { "1:Work:0:" } else { "1:Work:-2:" }
            ]
        );
        assert_eq!(events.take(), [format!("1|{SESSION}|1|save|2")]);
    }
}

#[test]
fn preset_or_reset_retires_even_queued_emoji_edits_and_return() {
    for (style, button, preset) in [
        ("mac", "Home", 1),
        ("windows", "Home", 1),
        ("windows", "Use Default", -2),
    ] {
        let (mut ui, mut editor, calls, events) = editor(style == "mac");
        assert!(editor.apply(1, Some(page(1, style, -1, "🌏").to_string().as_bytes())));
        let old = id(&ui, "Emoji");
        let pick = id(&ui, button);
        eidos::batch(|| {
            event(&mut ui, old, 1, "marked", 1);
            event(&mut ui, pick, 0, "", 0);
            event(&mut ui, old, 1, "late", 2);
            event(&mut ui, old, 3, "", 0);
        });
        assert_eq!(value(&ui), "");
        assert_eq!(
            calls.take(),
            ["1:Work:-1:🌏".to_string(), format!("1:Work:{preset}:")]
        );
        assert!(events.borrow().is_empty());
        let fresh = id(&ui, "Emoji");
        assert_ne!(old, fresh);
        event(&mut ui, old, 1, "late", 0);
        event(&mut ui, fresh, 1, "🌏", 0);
        event(&mut ui, fresh, 3, "", 0);
        assert_eq!(events.take(), [format!("1|{SESSION}|1|save|1")]);
        assert!(editor.apply(2, Some(page(2, style, -1, "🌏").to_string().as_bytes())));
        event(&mut ui, fresh, 1, "late", 0);
        assert_eq!(value(&ui), "🌏");
        assert_eq!(calls.take(), ["1:Work:-1:🌏", "2:Work:-1:🌏"]);
        let cancel = id(&ui, "Cancel");
        event(&mut ui, cancel, 0, "", 0);
        assert_eq!(events.take(), [format!("1|{SESSION}|2|cancel")]);
    }
}

#[test]
fn emoji_contract_is_explicit_consistent_and_bounded() {
    let mut ui = Ui::new("Profile", "space.aven.component", 460., 540.);
    let mut legacy = ProfileEditor::mount_with_icons(
        &mut ui,
        SESSION,
        |_| true,
        |_, _, _| panic!(),
        |_| panic!(),
    )
    .unwrap();
    assert!(!legacy.apply(1, Some(page(1, "windows", -1, "").to_string().as_bytes())));
    for style in ["mac", "windows"] {
        let mac = style == "mac";
        let (_, mut editor, _, _) = editor(mac);
        for (index, bad) in [
            json!({"selected":1}),
            json!({"selected":1,"emoji":null}),
            json!({"selected":-1,"emoji":"🌏","extra":0}),
            json!({"selected":1,"emoji":"🌏"}),
            json!({"selected":-2,"emoji":"🌏"}),
            json!({"selected":-1,"emoji":"\n"}),
            json!({"selected":-1,"emoji":"x".repeat(16385)}),
            json!({"selected":-1,"emoji":if mac {"🌏x".to_string()} else {"x".repeat(65)}}),
            json!({"selected":-1,"emoji":if mac {"".to_string()} else {"世".repeat(43)}}),
        ]
        .into_iter()
        .enumerate()
        {
            let rev = index as u64 + 1;
            let mut frame = page(rev, style, -1, "🌏");
            frame["icons"] = bad;
            assert!(!editor.apply(rev, Some(frame.to_string().as_bytes())));
        }
    }
}

fn report_focus(ui: &mut Ui, field: u32) {
    let bytes = [1_u32, field, 0].map(u32::to_le_bytes).concat();
    // SAFETY: The focus snapshot stays live through synchronous delivery.
    let ok = unsafe {
        eidos::eidos_ui_focus(
            ui,
            Bytes {
                data: bytes.as_ptr(),
                len: bytes.len(),
            },
        )
    };
    assert_eq!(ok, 1);
}

fn selects_field(ui: &mut Ui, field: u32) -> bool {
    let mut commands = Commands::default();
    // SAFETY: Read the batch before the next operation on the owned UI.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        commands.len > 0
            && std::slice::from_raw_parts(commands.data, commands.len)
                .iter()
                .any(|c| c.id == field && c.op == 13 && c.index == 1)
    }
}

#[test]
fn windows_native_focus_selection_has_no_second_request_from_rust() {
    let (mut ui, mut editor, calls, _) = editor(false);
    assert!(editor.apply(1, Some(page(1, "windows", -1, "🌏").to_string().as_bytes())));
    let field = id(&ui, "Emoji");
    assert!(!selects_field(&mut ui, field));
    report_focus(&mut ui, field);
    assert!(!selects_field(&mut ui, field));
    event(&mut ui, field, 1, "🌈", 0);
    report_focus(&mut ui, field);
    assert!(!selects_field(&mut ui, field));
    assert_eq!(value(&ui), "🌈");
    report_focus(&mut ui, 0);
    event(&mut ui, field, 14, "", 1);
    report_focus(&mut ui, field);
    assert!(!selects_field(&mut ui, field));
    event(&mut ui, field, 14, "", 0);
    assert!(!selects_field(&mut ui, field));
    report_focus(&mut ui, 0);
    report_focus(&mut ui, field);
    assert!(!selects_field(&mut ui, field));
    assert_eq!(calls.take(), ["1:Work:-1:🌏", "1:Work:-1:🌈"]);
}
