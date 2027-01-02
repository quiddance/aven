//! Synchronous, headless peer for the disposable Swift sidebar owner.
#[path = "../tests/support/tab_menu.rs"]
pub mod tab_menu;

use aven_sidebar_view::{
    footer::{Platform, Space},
    heading::{Heading, HeadingView},
    SidebarView,
};
use eidos::{eidos_ui_event, eidos_ui_focus, Bytes, Ui};
use std::io::{self, BufRead, Read, Write};

fn line() -> String {
    let mut line = String::new();
    io::stdin()
        .lock()
        .take((1 << 20) + 1)
        .read_line(&mut line)
        .unwrap();
    assert_eq!(line.pop(), Some('\n'));
    line
}

fn node(ui: &Ui, label: &str) -> u32 {
    let mut matches = ui.inspect().into_iter().filter(|n| n.label == label);
    let id = matches.next().unwrap().id;
    assert!(matches.next().is_none());
    id
}

fn click(ui: &mut Ui, id: u32) -> i32 {
    let empty = Bytes {
        data: b"".as_ptr(),
        len: 0,
    };
    // SAFETY: the live UI and empty payload outlive this synchronous synthetic click.
    unsafe { eidos_ui_event(ui, id, 0, empty, 0) }
}

fn send(data: &[u8]) {
    let mut out = io::stdout().lock();
    out.write_all(data).unwrap();
    out.write_all(b"\n").unwrap();
    out.flush().unwrap();
}

fn rename(ui: &mut Ui, field: u32, retry: bool) {
    let snapshot = [1u32.to_le_bytes(), field.to_le_bytes(), 0u32.to_le_bytes()].concat();
    let focus = Bytes {
        data: snapshot.as_ptr(),
        len: snapshot.len(),
    };
    let draft = "  Reading 東京  ";
    let edit = Bytes {
        data: draft.as_ptr(),
        len: draft.len(),
    };
    // SAFETY: The field, focus snapshot and edit bytes remain live for synchronous dispatch.
    unsafe {
        assert_eq!(eidos_ui_focus(ui, focus), 1);
        if !retry {
            assert_eq!(eidos_ui_event(ui, field, 1, edit, 0), 1);
        }
        assert_eq!(eidos_ui_event(ui, field, 3, Bytes::default(), 0), 1);
    }
}

fn main() {
    let window = line();
    let menu_window = window.clone();
    let space = line();
    let mut ui = Ui::new("Sidebar", "space.aven.component", 320., 720.);
    let (view, heading) = SidebarView::mount_with_heading_slot(
        &mut ui,
        |intent| send(&intent.wire()),
        Some(Box::new(send)),
        |ui| HeadingView::mount(ui, |toggle| send(&toggle.wire())),
    );
    let view = view.with_rename(
        |session, revision, draft| {
            send(format!("{session}|{revision}|{draft}").as_bytes());
            true
        },
        send,
    );
    ui.on_snapshot(|_| Ok(()));
    let apply = || {
        let token = line();
        let frame = line();
        view.apply(&window, &space, Some((&token, frame.as_bytes())))
    };
    assert!(apply());
    let pin = node(&ui, "Loaded");
    for label in [
        "Regular",
        "Split View, Left",
        "Folder Notes, Collapsed",
        "New Tab",
        "Loaded",
    ] {
        let id = node(&ui, label);
        assert_eq!(click(&mut ui, id), 1);
    }
    assert!(apply());
    assert_eq!(click(&mut ui, pin), 0);
    assert!(ui.inspect().iter().all(|n| n.label != "Loaded"));
    let new_tab = node(&ui, "New Tab");
    assert_eq!(click(&mut ui, new_tab), 1);
    assert!(line().is_empty());
    assert!(!view.apply(&window, &space, None));
    assert_eq!(click(&mut ui, new_tab), 0);
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.label.is_empty() && n.text.is_empty()));
    let window = line();
    let mut previous = None;
    for platform in [Platform::Mac, Platform::Windows] {
        for collapsed in [false, true] {
            let header = Heading {
                window: window.clone(),
                presentation: line(),
                platform,
                space: Space {
                    id: space.clone(),
                    label: "Example".into(),
                    icon: "\u{F04D}".into(),
                },
                collapsed,
                enabled: true,
            };
            let bytes = line();
            assert!(view.apply_with_heading(
                &heading,
                &window,
                &space,
                Some((header, bytes.as_bytes()))
            ));
            if let Some(stale) = previous {
                assert_eq!(click(&mut ui, stale), 0);
            }
            assert_eq!(
                ui.inspect()
                    .iter()
                    .any(|n| n.label == "Folder Notes, Collapsed"),
                !collapsed
            );
            let disclosure = node(&ui, "Example");
            assert_eq!(click(&mut ui, disclosure), 1);
            previous = Some(disclosure);
        }
    }
    assert!(line().is_empty());
    assert!(!view.apply_with_heading(&heading, &window, &space, None));
    assert_eq!(click(&mut ui, previous.unwrap()), 0);
    assert_eq!(click(&mut ui, new_tab), 0);
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.label.is_empty() && n.text.is_empty()));
    send(b"cleared");
    // Duplicate, New Window, other Space, New Space, then Rename on each host.
    for (index, action) in [4, 5, 7, 8, 2, 1, 2, 6, 7, 8].into_iter().enumerate() {
        let token = line();
        let rows = line();
        let menu = line();
        assert!(!menu.contains("example.test") && !menu.contains("Regular"));
        assert!(view.apply_with_tab_menu(
            &menu_window,
            &space,
            Some((&token, rows.as_bytes(), menu.as_bytes()))
        ));
        let row = node(&ui, "Regular");
        let opened = tab_menu::open(&mut ui, row);
        let neighbor = node(&ui, "New Tab");
        tab_menu::invoke(&mut ui, &opened, action);
        if index == 4 || index == 9 {
            let mut retained = None;
            for retry in [false, true] {
                if retry && index == 4 {
                    break;
                }
                let frame = line();
                assert!(view.apply_with_rename(
                    &menu_window,
                    &space,
                    Some((&token, rows.as_bytes(), frame.as_bytes()))
                ));
                let field = node(&ui, "Rename Regular");
                assert_eq!(*retained.get_or_insert(field), field);
                assert_eq!(node(&ui, "New Tab"), neighbor);
                rename(&mut ui, field, retry);
            }
        }
    }
    for _ in 0..2 {
        let mut neighbor = None;
        for disabled in [true, false] {
            let token = line();
            let rows = line();
            let grant = line();
            assert!(!grant.contains("Regular") && !grant.contains("example.test"));
            assert!(view.apply_with_clear(
                &menu_window,
                &space,
                Some((&token, rows.as_bytes(), grant.as_bytes()))
            ));
            let new_tab = node(&ui, "New Tab");
            assert_eq!(*neighbor.get_or_insert(new_tab), new_tab);
            let clear = node(&ui, "Clear Tabs in Example");
            if disabled {
                assert_eq!(click(&mut ui, clear), 0);
                send(b"disabled");
            } else {
                assert_eq!(click(&mut ui, clear), 1);
            }
        }
    }

    for platform in [Platform::Mac, Platform::Windows] {
        let window = line();
        let space = line();
        let token = line();
        assert!(view.apply(&window, &space, Some((&token, line().as_bytes()))));
        let tile = node(&ui, "Essential Mail");
        let mut image = None;
        for revision in 1..=3 {
            assert!(view.apply_counts(platform, &token, revision, Some(line().as_bytes())));
            if revision == 1 {
                let frame = line();
                let metadata: serde_json::Value = serde_json::from_str(&frame).unwrap();
                let bytes: Vec<u8> = serde_json::from_str(&line()).unwrap();
                assert_eq!(metadata["kind"], "favicon");
                assert_eq!(
                    metadata["help"],
                    if platform == Platform::Mac {
                        "Mail"
                    } else {
                        ""
                    }
                );
                assert!(view.apply_essential_icon(
                    platform,
                    &token,
                    metadata["tab"].as_str().unwrap(),
                    1,
                    Some((frame.as_bytes(), &bytes))
                ));
            }
            let images: Vec<_> = ui
                .inspect()
                .into_iter()
                .filter(|n| n.kind == 9)
                .map(|n| n.id)
                .collect();
            assert_eq!(images.len(), 1);
            assert_eq!(*image.get_or_insert(images[0]), images[0]);
            assert_eq!(node(&ui, "Essential Mail"), tile);
            let nodes = ui.inspect();
            let badges: Vec<_> = nodes.iter().filter(|n| n.text == "2").collect();
            assert_eq!(badges.len(), usize::from(revision < 3));
            if let Some(label) = badges.first() {
                assert_eq!(label.kind, 2);
                assert_eq!(click(&mut ui, label.id), 0);
            }
        }
        assert_eq!(click(&mut ui, tile), 1);
    }

    for platform in [Platform::Mac, Platform::Windows] {
        let window = line();
        let space = line();
        let token = line();
        assert!(view.apply(&window, &space, Some((&token, line().as_bytes()))));
        let pin = node(&ui, "Pinned");
        let regular = node(&ui, "Regular, Active");
        for (role, kind) in [("pin", "favicon"), ("regular", "globe")] {
            let frame = line();
            let metadata: serde_json::Value = serde_json::from_str(&frame).unwrap();
            let bytes: Vec<u8> = serde_json::from_str(&line()).unwrap();
            assert_eq!(metadata["role"], role);
            assert_eq!(metadata["kind"], kind);
            assert!(view.apply_row_icon(
                platform,
                &token,
                metadata["tab"].as_str().unwrap(),
                1,
                Some((frame.as_bytes(), &bytes))
            ));
        }
        assert_eq!(ui.inspect().iter().filter(|n| n.kind == 9).count(), 1);
        assert_eq!(node(&ui, "Pinned"), pin);
        assert_eq!(node(&ui, "Regular, Active"), regular);
        assert_eq!(click(&mut ui, pin), 1);
    }

    for platform in [Platform::Mac, Platform::Windows] {
        let window = line();
        let space = line();
        let token = line();
        assert!(view.apply(&window, &space, Some((&token, line().as_bytes()))));
        let button = node(&ui, "New Tab");
        let (tooltip, accelerator) = match platform {
            Platform::Mac => ("New Tab (⌘T)", ""),
            Platform::Windows => ("New Tab (Ctrl+T)", "Ctrl+T"),
        };
        for revision in 1..=2 {
            let frame = line();
            let help: serde_json::Value = serde_json::from_str(&frame).unwrap();
            assert_eq!(help["help"], tooltip);
            assert_eq!(help["accelerator"], accelerator);
            assert!(view.apply_new_tab_help(platform, &token, revision, Some(frame.as_bytes())));
            assert_eq!(node(&ui, "New Tab"), button);
        }
        assert_eq!(click(&mut ui, button), 1);
    }

    for style in ["mac", "windows"] {
        let window = line();
        let space = line();
        let presentation = line();
        let rows = line();
        let menu = line();
        let frame: serde_json::Value = serde_json::from_str(&menu).unwrap();
        assert_eq!(frame["style"], style);
        assert_eq!(frame["destinations"], serde_json::json!(["Same", "Same"]));
        assert!(view.apply_with_folder_menu(
            &window,
            &space,
            Some((&presentation, rows.as_bytes(), menu.as_bytes()))
        ));
        let target = node(&ui, "Folder Parent › Source, Expanded");
        let opened = tab_menu::open(&mut ui, target);
        // Three commands, Top Level, then the two equal destination labels.
        tab_menu::invoke(&mut ui, &opened, 6);
    }
}
