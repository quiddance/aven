//! Native factory and wire-level integration checks for the presented surface.
use aven_find_ui::HEIGHT;
use eidos::Ui;

#[no_mangle]
pub extern "C" fn aven_find_presented_create() -> *mut Ui {
    eidos::create_app(|| {
        let mut ui = Ui::new("Find", "space.aven.findprobe", 360., HEIGHT.into());
        super::mount(&mut ui, true);
        ui
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    const WINDOWS: bool = cfg!(target_os = "windows");
    use eidos::{eidos_ui_destroy, eidos_ui_snapshot, eidos_ui_updates, Bytes, Commands};

    #[test]
    fn feedback_only_targets_the_three_presented_buttons_when_requested() {
        for presented in [true, false] {
            let mut ui = Ui::new("Find", "space.aven.findprobe", 360., HEIGHT.into());
            super::super::mount(&mut ui, presented);
            let nodes = ui.inspect();
            let mut batch = Commands::default();
            // Read the borrowed commands before any subsequent UI calls.
            let commands = unsafe {
                assert_eq!(eidos_ui_updates(&mut ui, &mut batch), 1);
                assert!(batch.len > 0);
                std::slice::from_raw_parts(batch.data, batch.len)
            };
            let mut names = commands
                .iter()
                .filter(|c| c.op == 50)
                .map(|c| {
                    assert_eq!(c.checked, if WINDOWS { 1 } else { 2 });
                    nodes.iter().find(|n| n.id == c.id).unwrap().label.as_str()
                })
                .collect::<Vec<_>>();
            names.sort_unstable();
            if presented && cfg!(feature = "button-feedback") {
                assert_eq!(names, ["Close Find", "Find Next", "Find Previous"]);
            } else {
                assert!(names.is_empty());
            }
        }
    }

    #[cfg(all(target_os = "macos", feature = "apple-templates"))]
    #[test]
    fn templates_keep_named_buttons_and_native_label_colors() {
        let mut ui = Ui::new("Find", "space.aven.findprobe", 360., 40.);
        super::super::mount(&mut ui, true);
        let nodes = ui.inspect();
        let mut batch = Commands::default();
        // Inspect borrowed appearance commands before any further UI calls.
        let commands = unsafe {
            assert_eq!(eidos_ui_updates(&mut ui, &mut batch), 1);
            assert!(batch.len > 0);
            std::slice::from_raw_parts(batch.data, batch.len)
        };
        for (label, image) in [
            ("Find in page", None),
            ("Find Previous", Some("back:previous")),
            ("Find Next", Some("forward:next")),
            ("Close Find", Some("close:close")),
        ] {
            let node = nodes.iter().find(|n| n.label == label).unwrap();
            let mask = commands
                .iter()
                .rev()
                .find(|c| c.op == 5 && c.id == node.id)
                .unwrap()
                .appearance
                .mask;
            assert_ne!(mask & (1 << 29), 0, "{label}");
            assert_eq!(mask & (1 << 28) != 0, image.is_some(), "{label}");
            if let Some(expected) = image {
                let icon = nodes.iter().find(|n| n.parent == Some(node.id)).unwrap();
                assert_eq!(icon.text, expected);
                assert!(icon.label.is_empty());
            }
        }
    }

    #[test]
    fn only_the_mac_template_query_inherits_selection_foreground() {
        let mut ui = Ui::new("Find", "space.aven.findprobe", 360., HEIGHT.into());
        super::super::mount(&mut ui, true);
        let mut batch = Commands::default();
        // Read the borrowed appearance commands before calling the UI again.
        let commands = unsafe {
            assert_eq!(eidos_ui_updates(&mut ui, &mut batch), 1);
            assert!(batch.len > 0);
            std::slice::from_raw_parts(batch.data, batch.len)
        };
        let query = commands.iter().find(|c| c.op == 46).unwrap().id;
        let enabled = cfg!(all(target_os = "macos", feature = "apple-templates"));
        let mut inherited = None;
        let mut selects = None;
        for command in commands.iter().filter(|c| c.op == 5) {
            let inherits = command.appearance.mask & (1 << 30) != 0;
            let on_submit = command.appearance.mask & (1 << 31) != 0;
            if command.id == query {
                selects = Some(on_submit);
                inherited = Some(inherits);
            } else {
                assert!(!inherits);
                assert!(!on_submit);
            }
        }
        assert_eq!(inherited, Some(enabled));
        assert_eq!(
            selects,
            Some(enabled && cfg!(feature = "apple-submit-selection"))
        );
    }

    #[test]
    fn magnifier_is_decorative_and_separate_from_the_spoken_count() {
        let root = aven_find_presented_create();
        assert!(!root.is_null());
        // The factory result and borrowed batch stay on this thread until teardown.
        unsafe {
            let mut batch = Commands::default();
            assert_eq!(eidos_ui_updates(root, &mut batch), 1);
            assert!(batch.len > 0);
            let commands = std::slice::from_raw_parts(batch.data, batch.len);
            let id = |name: &[u8]| {
                commands
                    .iter()
                    .find(|c| {
                        c.op == 45
                            && c.text.len == name.len()
                            && std::slice::from_raw_parts(c.text.data, c.text.len) == name
                    })
                    .unwrap()
                    .id
            };
            let icon = id(b"find.magnifier");
            let appearance = |node| {
                commands
                    .iter()
                    .rev()
                    .find(|c| c.op == 5 && c.id == node)
                    .unwrap()
                    .appearance
            };
            if cfg!(all(target_os = "macos", feature = "apple-templates")) {
                let nodes = (*root).inspect();
                let image = nodes.iter().find(|n| n.id == icon).unwrap();
                assert_eq!(image.kind, 16);
                assert_eq!(image.text, "search:magnifier");
                assert!(image.label.is_empty());
                assert_ne!(appearance(icon).mask & (1 << 29), 0);
                assert!(!commands.iter().any(|c| c.op == 48));
            } else {
                assert_eq!(
                    commands
                        .iter()
                        .filter(|c| c.op == 48)
                        .map(|c| c.id)
                        .collect::<Vec<_>>(),
                    [icon]
                );
                assert!((*root)
                    .inspect()
                    .iter()
                    .any(|n| n.id == icon && n.text == "\u{E721}"));
                assert_eq!(appearance(icon).font_size, if WINDOWS { 14. } else { 16. });
            }
            if !WINDOWS {
                assert_eq!(appearance(icon).opacity, 0.8);
            }
            assert_eq!(appearance(id(b"find.count")).mask & (1 << 24) != 0, WINDOWS);
            assert_eq!(appearance(id(b"find.query")).mask & (1 << 25) != 0, WINDOWS);
            eidos_ui_destroy(root);
        }
    }

    #[cfg(target_os = "macos")]
    #[test]
    fn trailing_controls_stay_in_place_as_the_count_grows_and_clears() {
        // Exercise Eidos layout with deterministic intrinsic widths, independent of AppKit fonts.
        unsafe extern "C" fn measure(
            ctx: *mut std::ffi::c_void,
            id: u32,
            _: f32,
            _: f32,
        ) -> eidos::UiSize {
            let (count, width) = *ctx.cast::<(u32, f32)>();
            eidos::UiSize {
                width: if id == count { width } else { 32. },
                height: 16.,
            }
        }

        let root = aven_find_presented_create();
        assert!(!root.is_null());
        // The root, measurement context and JSON live through each synchronous call.
        // Read borrowed command and frame batches before mutating the root again.
        unsafe {
            let mut batch = Commands::default();
            assert_eq!(eidos_ui_updates(root, &mut batch), 1);
            let commands = std::slice::from_raw_parts(batch.data, batch.len);
            let count = commands.iter().find(|c| c.op == 47).unwrap().id;
            let nodes = (*root).inspect();
            let buttons = ["Close Find", "Find Next", "Find Previous"]
                .map(|name| nodes.iter().find(|n| n.label == name).unwrap().id);
            let mut layout = std::collections::BTreeMap::new();
            for width in [360., 276.] {
                for (text, intrinsic) in [
                    ("1 of 2", 36.),
                    ("123,456,789 of 987,654,321", 180.),
                    ("", 0.),
                ] {
                    let json =
                        format!(r#"{{"count":"{text}","previous":true,"next":true,"close":true}}"#);
                    assert_eq!(
                        eidos_ui_snapshot(
                            root,
                            Bytes {
                                data: json.as_ptr(),
                                len: json.len()
                            }
                        ),
                        1
                    );
                    let mut context: (u32, f32) = (count, intrinsic);
                    let mut frames = eidos::Frames::default();
                    for _ in 0..2 {
                        assert_eq!(eidos_ui_updates(root, &mut batch), 1);
                        assert_eq!(
                            eidos::eidos_ui_layout(
                                root,
                                width,
                                HEIGHT.into(),
                                Some(measure),
                                std::ptr::from_mut(&mut context).cast(),
                                &mut frames
                            ),
                            1
                        );
                        if frames.len != 0 {
                            break;
                        }
                    }
                    assert!(frames.len > 0);
                    // Layout returns only changed frames.
                    for f in std::slice::from_raw_parts(frames.data, frames.len) {
                        layout.insert(f.id, *f);
                    }
                    let frame = |id| layout[&id];
                    if !text.is_empty() {
                        assert_eq!(frame(count).width, intrinsic);
                    }
                    for (id, inset) in buttons.into_iter().zip([12., 45., 78.]) {
                        let button = frame(id);
                        assert_eq!(button.x + button.width, width - inset, "{width} {text}");
                    }
                }
            }
            eidos_ui_destroy(root);
        }
    }

    #[test]
    fn content_buttons_keep_their_native_target_size() {
        let root = aven_find_presented_create();
        assert!(!root.is_null());
        // Use the actual Eidos layout engine without native text measurement.
        // Drain viewport-driven changes before reading the borrowed frame batch.
        unsafe {
            let mut frames = eidos::Frames::default();
            for _ in 0..2 {
                assert_eq!(eidos_ui_updates(root, &mut Commands::default()), 1);
                assert_eq!(
                    eidos::eidos_ui_layout(
                        root,
                        360.,
                        HEIGHT.into(),
                        None,
                        std::ptr::null_mut(),
                        &mut frames
                    ),
                    1
                );
                if frames.len != 0 {
                    break;
                }
            }
            assert!(frames.len > 0);
            let layout = std::slice::from_raw_parts(frames.data, frames.len);
            #[cfg(all(target_os = "macos", feature = "apple-templates"))]
            for node in (*root).inspect().iter().filter(|n| n.kind == 16) {
                let frame = layout.iter().find(|f| f.id == node.id).unwrap();
                assert_eq!((frame.width, frame.height), (16., 16.), "{}", node.text);
            }
            for label in ["Find Previous", "Find Next", "Close Find"] {
                let node = (*root)
                    .inspect()
                    .into_iter()
                    .find(|n| n.label == label)
                    .unwrap();
                let target = layout.iter().find(|f| f.id == node.id).unwrap();
                assert_eq!((target.width, target.height), (24., 24.), "{label}");
            }
            eidos_ui_destroy(root);
        }
    }

    #[test]
    fn host_names_the_count_independently_and_can_clear_the_name() {
        let root = aven_find_presented_create();
        assert!(!root.is_null());
        // This factory result stays on its creating thread. Read borrowed
        // commands before the next call and destroy the root exactly once.
        unsafe {
            let mut batch = Commands::default();
            assert_eq!(eidos_ui_updates(root, &mut batch), 1);
            let initial = std::slice::from_raw_parts(batch.data, batch.len);
            let field = initial.iter().find(|c| c.op == 46).unwrap();
            assert_eq!(field.index, if WINDOWS { 0x40008 } else { 0 });
            let count = initial.iter().find(|c| c.op == 47).unwrap().id;
            for (extra, status, expected) in [
                (r#","spoken_count":"Match 1 of 3""#, 1, Some("Match 1 of 3")),
                (r#","spoken_count":"bad\u0000name""#, 0, None),
                ("", 1, Some("")),
            ] {
                let json = format!(
                    r#"{{"count":"1 of 3","previous":true,"next":true,"close":true{extra}}}"#
                );
                let bytes = Bytes {
                    data: json.as_ptr(),
                    len: json.len(),
                };
                assert_eq!(eidos_ui_snapshot(root, bytes), status);
                assert_eq!(eidos_ui_updates(root, &mut batch), 1);
                let mut observed = None;
                for index in 0..batch.len {
                    let cmd = &*batch.data.add(index);
                    assert_ne!(cmd.op, 30);
                    if cmd.op == 47 {
                        assert_eq!(cmd.id, count);
                        assert!(observed.is_none());
                        observed = Some(if cmd.text.len == 0 {
                            &[][..]
                        } else {
                            std::slice::from_raw_parts(cmd.text.data, cmd.text.len)
                        });
                    }
                }
                assert_eq!(observed, expected.map(str::as_bytes));
                assert!((*root)
                    .inspect()
                    .iter()
                    .any(|n| n.id == count && n.text == "1 of 3"));
            }
            eidos_ui_destroy(root);
        }
    }

    #[test]
    fn presented_editor_requests_content_bounds_only_on_mac() {
        let root = aven_find_presented_create();
        assert!(!root.is_null());
        // EIDOS_PLAIN_INPUT carries the content-bounds flag in checked.
        // Read the borrowed commands on the owning thread before teardown.
        unsafe {
            let mut batch = Commands::default();
            assert_eq!(eidos_ui_updates(root, &mut batch), 1);
            assert!(batch.len > 0);
            let commands = std::slice::from_raw_parts(batch.data, batch.len);
            let field = commands.iter().find(|c| c.op == 46).unwrap();
            assert_eq!(field.checked, u8::from(!WINDOWS));
            eidos_ui_destroy(root);
        }
    }

    #[test]
    fn invalid_panel_width_preserves_the_editor_and_generation() {
        let root = aven_find_presented_create();
        assert!(!root.is_null());
        // Keep each payload alive through its call. Drain before the next
        // snapshot so a rejected update cannot hide a partial UI change.
        unsafe {
            let apply = |data: &str, expected| {
                let payload = Bytes {
                    data: data.as_ptr(),
                    len: data.len(),
                };
                assert_eq!(eidos_ui_snapshot(root, payload), expected);
                let mut batch = Commands::default();
                assert_eq!(eidos_ui_updates(root, &mut batch), 1);
                if expected == 0 {
                    assert_eq!(batch.len, 0);
                }
            };
            apply(
                r#"{"generation":1,"outer_width":250,"count":"1 of 2","previous":true,"next":true,"close":true,"replace_query":"first"}"#,
                1,
            );
            for width in ["0", "-1", "1e100"] {
                apply(
                    &format!(
                        r#"{{"generation":2,"outer_width":{width},"count":"","previous":false,"next":false,"close":false,"shown":false,"replace_query":"other"}}"#
                    ),
                    0,
                );
                assert!((*root)
                    .inspect()
                    .iter()
                    .any(|n| n.label == "Find in page" && n.text == "first"));
            }
            apply(
                r#"{"generation":1,"outer_width":249,"count":"2 of 2","previous":true,"next":true,"close":true}"#,
                1,
            );
            eidos_ui_destroy(root);
        }
    }
}
