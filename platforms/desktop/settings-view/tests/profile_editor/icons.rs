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

fn assert_grid(ui: &mut Ui, style: &str, selected: Option<u32>) -> u32 {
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
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        assert!(!commands.data.is_null() && commands.len > 0);
        let updates = std::slice::from_raw_parts(commands.data, commands.len);
        let name = updates
            .iter()
            .find(|c| c.op == 83 && c.id == viewport)
            .unwrap();
        assert!(!name.text.data.is_null());
        assert_eq!(
            std::slice::from_raw_parts(name.text.data, name.text.len),
            b"Icons"
        );
        for tile in nodes.iter().filter(|n| n.parent == Some(grid)) {
            assert!(updates
                .iter()
                .any(|c| c.id == tile.id && c.op == 0 && c.kind == 15 && c.index == 9));
            assert!(updates.iter().any(|c| c.id == tile.id
                && c.op == 81
                && (c.checked != 0) == (selected == Some(tile.id))));
        }
        let reveals = updates
            .iter()
            .filter(|c| c.op == 64)
            .map(|c| (c.id, c.index, c.checked))
            .collect::<Vec<_>>();
        assert_eq!(
            reveals,
            selected
                .map(|id| (id, viewport, 1))
                .into_iter()
                .collect::<Vec<_>>()
        );
        let mut grids = updates.iter().filter(|c| c.op == 76);
        if style == "windows" {
            let nav = grids.next().unwrap();
            assert_eq!((nav.id, nav.index), (grid, 6));
        }
        assert!(grids.next().is_none());
    }
    let tiles: Vec<_> = nodes.iter().filter(|n| n.parent == Some(grid)).collect();
    assert_eq!(tiles.len(), 84);
    assert!(tiles.iter().all(|n| n.kind == 15 && !n.label.is_empty()));
    viewport
}

#[test]
fn preset_viewport_keeps_its_height_and_mac_caption_gap_in_a_short_editor() {
    unsafe extern "C" fn measure(
        _: *mut std::ffi::c_void,
        _: u32,
        _: f32,
        _: f32,
    ) -> eidos::UiSize {
        eidos::UiSize {
            width: 60.,
            height: 18.,
        }
    }

    for style in ["mac", "windows"] {
        let (mut ui, mut view, _, _) = editor(|_| true);
        assert!(view.apply(1, Some(page(1, style, "Work", 32).to_string().as_bytes())));
        let person = id(&ui, "Person");
        let viewport = assert_grid(&mut ui, style, Some(person));
        let nodes = ui.inspect();
        let parent = nodes.iter().find(|n| n.id == viewport).unwrap().parent;
        let caption = nodes
            .iter()
            .find(|n| n.text == "Icon" && n.parent == parent);
        let mut layout = eidos::Frames::default();
        // SAFETY: Read the layout before another call on this owned synthetic editor.
        unsafe {
            assert_eq!(
                eidos::eidos_ui_layout(
                    &mut ui,
                    460.,
                    300.,
                    Some(measure),
                    std::ptr::null_mut(),
                    &mut layout
                ),
                1
            );
            assert!(layout.len > 0 && !layout.data.is_null());
            let frames = std::slice::from_raw_parts(layout.data, layout.len);
            let frame = |id| frames.iter().find(|f| f.id == id).unwrap();
            let scroll = frame(viewport);
            if style == "mac" {
                let label = frame(caption.unwrap().id);
                assert_eq!(label.height, 18.);
                assert_eq!(scroll.y - label.y - label.height, 10.);
                assert_eq!(scroll.height, 194.);
            } else {
                assert!(caption.is_none());
                assert_eq!(scroll.height, 190.);
            }
        }
    }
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
                    .any(|c| c.op == 81 && c.id == home && c.checked != 0));
                assert!(changes
                    .iter()
                    .any(|c| c.op == 81 && c.id == person && c.checked == 0));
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
        // The consumed opening retains disabled tiles while waiting for a retry.
        assert!(!primary_enabled(&mut ui, home));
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
        json!({"selected":-3}),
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

fn space_editor(available: impl Fn(&str) -> bool + 'static) -> (Ui, ProfileEditor, Log, Log) {
    let mut ui = Ui::new("New Space", "space.aven.component", 460., 620.);
    let calls = Log::default();
    let events = Log::default();
    let check = calls.clone();
    let output = events.clone();
    let view = ProfileEditor::mount_new_space_with_icons(
        &mut ui,
        SESSION,
        available,
        move |revision, name, profile, inline, icon| {
            let mut log = check.borrow_mut();
            log.push(format!("{revision}:{name}:{profile}:{inline}:{icon}"));
            (profile != 2 || !inline.is_empty()).then_some(log.len() as u64)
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

#[test]
fn space_disclosure_keeps_one_draft_and_retires_hidden_tiles() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, calls, events) = space_editor(|_| true);
        let mut draft = space_frame(1, style, "Atlas", false);
        draft["icons"] = json!({"selected":0});
        assert!(view.apply(1, Some(draft.to_string().as_bytes())));
        let toggle = id(&ui, "Choose Space icon");
        let profile = id(&ui, "Profile");
        let name = id(&ui, "Name");
        assert!(!ui.inspect().iter().any(|n| n.label == "Home"));
        assert_eq!(
            ui.inspect().iter().any(|n| n.text == "Circle"),
            style == "mac"
        );
        event(&mut ui, toggle, 0, "", 0);
        let circle = id(&ui, "Circle");
        let home = id(&ui, "Home");
        assert_grid(&mut ui, style, Some(circle));
        eidos::batch(|| {
            assert!(menus::pick(&mut ui, profile, 2));
            event(&mut ui, home, 0, "", 0);
        });
        let inline = id(&ui, "Profile name");
        event(&mut ui, inline, 1, "Studio", 0);
        assert_eq!(
            calls.take(),
            ["1:Atlas:0::0", "1:Atlas:2::1", "1:Atlas:2:Studio:1"]
        );
        assert_eq!(id(&ui, "Home"), home);
        eidos::batch(|| {
            event(&mut ui, toggle, 0, "", 0);
            event(&mut ui, circle, 0, "", 0);
            event(&mut ui, toggle, 0, "", 0);
            event(&mut ui, circle, 0, "", 0);
        });
        assert_ne!(id(&ui, "Circle"), circle);
        event(&mut ui, toggle, 0, "", 0);
        assert!(!ui.inspect().iter().any(|n| n.label == "Home"));
        assert_eq!(
            ui.inspect().iter().any(|n| n.text == "Home"),
            style == "mac"
        );
        assert_eq!(id(&ui, "Profile name"), inline);
        assert_eq!(id(&ui, "Name"), name);
        assert!(calls.borrow().is_empty());
        event(&mut ui, inline, 3, "", 0);
        assert_eq!(events.take(), [format!("1|{SESSION}|1|save|3")]);

        let mut retry = space_frame(2, style, "Atlas", true);
        retry["profiles"]["selected"] = json!(2);
        retry["profiles"]["newName"] = json!("Studio");
        retry["icons"] = json!({"selected":1});
        assert!(view.apply(2, Some(retry.to_string().as_bytes())));
        event(&mut ui, toggle, 0, "", 0);
        assert!(!ui.inspect().iter().any(|n| n.label == "Home"));
        let fresh = id(&ui, "Choose Space icon");
        event(&mut ui, fresh, 0, "", 0);
        let new_home = id(&ui, "Home");
        assert_ne!(new_home, home);
        event(&mut ui, circle, 0, "", 0);
        assert_eq!(calls.take(), ["2:Atlas:2:Studio:1"]);
        let save = id(&ui, "Create");
        event(&mut ui, save, 0, "", 0);
        assert_eq!(events.take(), [format!("1|{SESSION}|2|save|1")]);
    }
}

#[test]
fn space_requires_both_objects_a_known_preset_and_all_mac_artwork() {
    let (ui, mut view, calls, events) = space_editor(|key| key != "chevron.up");
    let mut draft = space_frame(1, "mac", "Atlas", false);
    draft["icons"] = json!({"selected":0});
    let (_legacy_ui, mut legacy, _, _) = mount_editor(Editor::Space);
    assert!(!legacy.apply(1, Some(draft.to_string().as_bytes())));
    assert!(!view.apply(1, Some(draft.to_string().as_bytes())));
    assert!(!view.apply(
        2,
        Some(
            space_frame(2, "windows", "Atlas", false)
                .to_string()
                .as_bytes()
        )
    ));
    draft["style"] = json!("windows");
    draft["revision"] = json!(3);
    draft["icons"]["selected"] = json!(-1);
    assert!(!view.apply(3, Some(draft.to_string().as_bytes())));
    draft["revision"] = json!(4);
    draft["icons"]["selected"] = json!(0);
    draft.as_object_mut().unwrap().remove("profiles");
    assert!(!view.apply(4, Some(draft.to_string().as_bytes())));
    assert!(calls.borrow().is_empty() && events.borrow().is_empty());
    assert!(!ui.inspect().iter().any(|n| n.label == "Choose Space icon"));
}

#[test]
fn windows_profile_reset_clears_selection_and_retries_without_revealing_a_tile() {
    let (mut ui, mut view, calls, events) = editor(|_| true);
    assert!(!view.apply(1, Some(page(1, "mac", "Work", -2).to_string().as_bytes())));
    assert!(view.apply(2, Some(page(2, "mac", "Work", 1).to_string().as_bytes())));
    assert!(!ui.inspect().iter().any(|n| n.text == "Use Default"));
    assert!(view.apply(
        3,
        Some(page(3, "windows", "Work", 1).to_string().as_bytes())
    ));
    let reset = id(&ui, "Use Default");
    let name = id(&ui, "Profile name");
    event(&mut ui, name, 14, "", 1);
    event(&mut ui, reset, 0, "", 0);
    event(&mut ui, name, 3, "", 0);
    assert!(events.borrow().is_empty());
    event(&mut ui, name, 14, "", 0);
    event(&mut ui, name, 3, "", 0);
    assert_eq!(calls.take(), ["2:Work:1", "3:Work:1", "3:Work:-2"]);
    assert_eq!(events.take(), [format!("1|{SESSION}|3|save|3")]);
    // SAFETY: Drain the old selection before checking the retry's updates.
    unsafe {
        assert_eq!(eidos_ui_updates(&mut ui, &mut Commands::default()), 1);
    }
    assert!(view.apply(
        4,
        Some(page(4, "windows", "Work", -2).to_string().as_bytes())
    ));
    assert_grid(&mut ui, "windows", None);
    let home = id(&ui, "Home");
    let cancel = id(&ui, "Cancel");
    let fresh = id(&ui, "Use Default");
    event(&mut ui, home, 0, "", 0);
    event(&mut ui, reset, 0, "", 0);
    event(&mut ui, cancel, 0, "", 0);
    event(&mut ui, fresh, 0, "", 0);
    assert_eq!(calls.take(), ["4:Work:-2", "4:Work:1"]);
    assert_eq!(events.take(), [format!("1|{SESSION}|4|cancel")]);
}

#[test]
fn windows_space_reset_is_scoped_to_the_current_disclosure_and_selects_circle() {
    let (mut ui, mut view, calls, events) = space_editor(|_| true);
    let mut draft = space_frame(1, "windows", "Atlas", false);
    draft["icons"] = json!({"selected":-2});
    assert!(!view.apply(1, Some(draft.to_string().as_bytes())));
    draft["revision"] = json!(2);
    draft["icons"]["selected"] = json!(1);
    assert!(view.apply(2, Some(draft.to_string().as_bytes())));
    let toggle = id(&ui, "Choose Space icon");
    event(&mut ui, toggle, 0, "", 0);
    let reset = id(&ui, "Use Default");
    eidos::batch(|| {
        event(&mut ui, toggle, 0, "", 0);
        event(&mut ui, toggle, 0, "", 0);
        event(&mut ui, reset, 0, "", 0);
    });
    assert_eq!(calls.borrow().len(), 1);
    let fresh = id(&ui, "Use Default");
    let create = id(&ui, "Create");
    eidos::batch(|| {
        event(&mut ui, fresh, 0, "", 0);
        event(&mut ui, create, 0, "", 0);
    });
    assert_eq!(calls.take(), ["2:Atlas:0::1", "2:Atlas:0::0"]);
    assert_eq!(events.take(), [format!("1|{SESSION}|2|save|2")]);
}
