use super::*;

fn editor(available: impl Fn(&str) -> bool + 'static) -> (Ui, ProfileEditor, Log, Log) {
    let mut ui = Ui::new("Settings", "space.aven.component", 460., 540.);
    let calls = Log::default();
    let events = Log::default();
    let check = calls.clone();
    let output = events.clone();
    let view = ProfileEditor::mount_with_icons(
        &mut ui,
        SESSION,
        available,
        move |revision, name, preset| {
            let mut log = check.borrow_mut();
            log.push(format!("{revision}:{name}:{preset}"));
            (!name.is_empty() && preset != 2).then_some(log.len() as u64)
        },
        move |bytes| {
            output
                .borrow_mut()
                .push(String::from_utf8(bytes.to_vec()).unwrap())
        },
    )
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, calls, events)
}

fn page(revision: u64, style: &str, name: &str, selected: i32) -> Value {
    let mut value = frame(revision, style, "edit", name, revision > 1);
    value["icons"] = json!({"selected":selected});
    value
}

fn assert_grid(ui: &mut Ui, style: &str, selected: Option<u32>) {
    let nodes = ui.inspect();
    let grid = nodes
        .iter()
        .find(|n| n.label == "Home")
        .unwrap()
        .parent
        .unwrap();
    let mut ancestor = grid;
    let viewport = loop {
        let node = nodes.iter().find(|n| n.id == ancestor).unwrap();
        if node.kind == 6 {
            break node.id;
        }
        ancestor = node.parent.unwrap();
    };
    let mut commands = Commands::default();
    // SAFETY: Copy the identifiers before another call on this owned UI.
    let checked = unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        assert!(!commands.data.is_null() && commands.len > 0);
        let updates = std::slice::from_raw_parts(commands.data, commands.len);
        let reveals = updates
            .iter()
            .filter(|c| c.op == 64)
            .map(|c| (c.id, c.index))
            .collect::<Vec<_>>();
        assert_eq!(
            reveals,
            selected
                .map(|id| (id, viewport))
                .into_iter()
                .collect::<Vec<_>>()
        );
        let mut grids = updates.iter().filter(|c| c.op == 76);
        if style == "windows" {
            let nav = grids.next().unwrap();
            assert_eq!((nav.id, nav.index), (grid, 6));
        }
        assert!(grids.next().is_none());
        updates
            .iter()
            .filter(|c| c.op == 35 && c.checked != 0)
            .map(|c| c.id)
            .collect::<Vec<_>>()
    };
    assert_eq!(checked, selected.into_iter().collect::<Vec<_>>());
    let tiles: Vec<_> = nodes.iter().filter(|n| n.parent == Some(grid)).collect();
    assert_eq!(tiles.len(), 84);
    assert!(tiles.iter().all(|n| n.kind == 15 && !n.label.is_empty()));
}

#[test]
fn below_fold_person_reveals_only_on_open_and_retry() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, _, _) = editor(|_| true);
        for revision in [1, 2] {
            let draft = page(revision, style, "Work", 32);
            assert!(view.apply(revision, Some(draft.to_string().as_bytes())));
            let person = id(&ui, "Person");
            assert_grid(&mut ui, style, Some(person));
            let home = id(&ui, "Home");
            event(&mut ui, home, 0, "", 0);
            let mut commands = Commands::default();
            // SAFETY: Inspect this UI's pending changes before the next event.
            unsafe {
                assert_eq!(eidos_ui_updates(&mut ui, &mut commands), 1);
                assert!(commands.len > 0 && !commands.data.is_null());
                let changes = std::slice::from_raw_parts(commands.data, commands.len);
                assert!(changes
                    .iter()
                    .any(|c| c.op == 35 && c.id == home && c.checked != 0));
                assert!(!changes.iter().any(|c| matches!(c.op, 64 | 13)));
            }
        }
    }
}

#[test]
fn presets_share_the_committed_name_and_one_ticket_across_edits_and_retry() {
    for (style, field_label) in [("mac", "Name"), ("windows", "Profile name")] {
        let (mut ui, mut view, calls, events) = editor(|_| true);
        assert!(view.apply(1, Some(page(1, style, "Work", -1).to_string().as_bytes())));
        assert_grid(&mut ui, style, None);
        let field = id(&ui, field_label);
        let home = id(&ui, "Home");
        let briefcase = id(&ui, "Briefcase");
        let save = id(&ui, "Save");
        let icon = ui
            .inspect()
            .into_iter()
            .find(|n| n.parent == Some(home))
            .unwrap();
        assert!(icon.label.is_empty());
        assert_eq!(
            icon.text,
            if style == "mac" && cfg!(target_vendor = "apple") {
                "required:house.fill"
            } else {
                "\u{F10A}"
            }
        );
        event(&mut ui, briefcase, 0, "", 0);
        event(&mut ui, save, 0, "", 0);
        assert!(events.borrow().is_empty());
        eidos::batch(|| {
            event(&mut ui, field, 1, "Studio", 0);
            event(&mut ui, home, 0, "", 0);
            event(&mut ui, home, 0, "", 0);
            event(&mut ui, field, 3, "", 0);
        });
        assert_eq!(
            calls.take(),
            ["1:Work:-1", "1:Work:2", "1:Studio:2", "1:Studio:1"]
        );
        assert_eq!(events.take(), [format!("1|{SESSION}|1|save|4")]);
        event(&mut ui, briefcase, 0, "", 0);
        assert!(calls.borrow().is_empty());
        // SAFETY: Drain the owned UI's old updates before inspecting the retry.
        let mut commands = Commands::default();
        unsafe {
            assert_eq!(eidos_ui_updates(&mut ui, &mut commands), 1);
        }
        assert!(view.apply(2, Some(page(2, style, "Studio", 1).to_string().as_bytes())));
        let fresh_home = id(&ui, "Home");
        assert_ne!(home, fresh_home);
        assert_grid(&mut ui, style, Some(fresh_home));
        event(&mut ui, briefcase, 0, "", 0);
        event(&mut ui, save, 0, "", 0);
        let fresh = id(&ui, field_label);
        let circle = id(&ui, "Circle");
        event(&mut ui, fresh, 14, "", 1);
        event(&mut ui, circle, 0, "", 0);
        event(&mut ui, fresh, 3, "", 0);
        assert!(events.borrow().is_empty());
        event(&mut ui, fresh, 14, "", 0);
        event(&mut ui, fresh, 3, "", 0);
        assert_eq!(calls.take(), ["2:Studio:1", "2:Studio:0"]);
        assert_eq!(events.take(), [format!("1|{SESSION}|2|save|2")]);
    }
}

#[test]
fn icon_frames_require_opt_in_valid_indices_and_mac_template_preflight() {
    let (mut ui, mut view, calls, events) = editor(|key| key != "house.fill");
    assert!(!view.apply(1, Some(page(1, "mac", "Work", 0).to_string().as_bytes())));
    assert!(calls.borrow().is_empty());
    assert!(!ui.inspect().iter().any(|n| n.label == "Circle"));
    let mut good = page(2, "windows", "Work", 83);
    good["mode"] = json!("create");
    assert!(view.apply(2, Some(good.to_string().as_bytes())));
    let tools = id(&ui, "Tools");
    assert_grid(&mut ui, "windows", Some(tools));
    let cancel = id(&ui, "Cancel");
    let old = id(&ui, "Circle");
    event(&mut ui, cancel, 0, "", 0);
    event(&mut ui, old, 0, "", 0);
    assert_eq!(events.take(), [format!("1|{SESSION}|2|cancel")]);
    assert_eq!(calls.take(), ["2:Work:83"]);
    let (_legacy_ui, mut legacy, _, _) = mount();
    assert!(!legacy.apply(2, Some(good.to_string().as_bytes())));
    assert!(!view.apply(
        3,
        Some(
            frame(3, "windows", "create", "Work", false)
                .to_string()
                .as_bytes()
        )
    ));
    for (index, bad) in [
        Value::Null,
        json!([-1]),
        json!({}),
        json!({"selected":-2}),
        json!({"selected":84}),
        json!({"selected":0,"name":"Circle"}),
        json!({"selected":"0"}),
    ]
    .into_iter()
    .enumerate()
    {
        let revision = index as u64 + 4;
        let mut value = page(revision, "windows", "Work", 0);
        value["icons"] = bad;
        assert!(!view.apply(revision, Some(value.to_string().as_bytes())));
    }
    assert!(calls.borrow().is_empty());
    assert!(events.borrow().is_empty());
}
