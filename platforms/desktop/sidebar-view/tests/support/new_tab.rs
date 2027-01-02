use super::*;
use aven_sidebar_view::footer::Platform;
use eidos::{eidos_ui_updates, Commands};
use std::collections::HashMap;

fn frame(platform: Platform, revision: u64, key: &str) -> Value {
    let mac = platform == Platform::Mac;
    let help = if key.is_empty() {
        "New Tab".into()
    } else {
        format!("New Tab ({key})")
    };
    json!({"version":1,"window":W,"space":S,"presentation":TOKEN,"revision":revision,
        "style":if mac {"mac"} else {"windows"},"help":help,"accelerator":if mac {""} else {key}})
}

fn apply(view: &SidebarView, platform: Platform, revision: u64, key: &str) -> bool {
    view.apply_new_tab_help(
        platform,
        TOKEN,
        revision,
        Some(frame(platform, revision, key).to_string().as_bytes()),
    )
}

fn updates(ui: &mut Ui, button: u32) -> HashMap<u32, String> {
    let mut result = HashMap::new();
    let mut commands = Commands::default();
    // SAFETY: copy help and accelerator from this live UI before the next mutation.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        for i in 0..commands.len {
            let cmd = &*commands.data.add(i);
            if cmd.id == button && matches!(cmd.op, 33 | 51) {
                let bytes = if cmd.text.len == 0 {
                    &[]
                } else {
                    std::slice::from_raw_parts(cmd.text.data, cmd.text.len)
                };
                result.insert(cmd.op, std::str::from_utf8(bytes).unwrap().to_owned());
            }
        }
    }
    result
}

#[test]
fn new_tab_has_one_target_with_a_leading_plus_before_regular_tabs() {
    for p in [Platform::Mac, Platform::Windows] {
        let (mut ui, view, events) = mount();
        let button = node(&ui, "New Tab");
        let nodes = ui.inspect();
        let plus = nodes.iter().find(|n| n.text == "\u{F16B}").unwrap();
        let label = nodes
            .iter()
            .find(|n| n.text == "New Tab" && n.parent == Some(button))
            .unwrap();
        assert_eq!(plus.parent, Some(button));
        assert_eq!(nodes.iter().filter(|n| n.label == "New Tab").count(), 1);
        assert!(apply(&view, p, 1, ""));
        let mut frames = HashMap::new();
        super::essentials::layout(&mut ui, 300., &mut frames);
        let row = frames[&button];
        assert_eq!((row.width, row.height), (300., 36.));
        let previous = frames[&node(&ui, "📂 \"Notes\", In tab selection")];
        assert!(row.y >= previous.y + previous.height);
        assert!(frames[&node(&ui, "Regular")].y >= row.y + row.height);
        let icon = frames[&plus.id];
        assert_eq!(icon.x - row.x, if p == Platform::Mac { 12. } else { 10. });
        assert_eq!(
            frames[&label.id].x - icon.x,
            if p == Platform::Mac { 21. } else { 27. }
        );
        assert_eq!(click(&mut ui, plus.id), 0);
        assert_eq!(click(&mut ui, label.id), 0);
        assert_eq!(click(&mut ui, button), 1);
        assert_eq!(events.borrow().len(), 1);
        assert_eq!(
            events.borrow()[0].wire(),
            format!("1|{W}|{S}|{TOKEN}|new").as_bytes()
        );
    }
}

#[test]
fn new_tab_refreshes_help_and_accelerator_without_changing_action_or_name() {
    for (p, first, next) in [
        (Platform::Mac, "⌘T", "⇧⌘N"),
        (Platform::Windows, "Ctrl+T", "Ctrl+Shift+N"),
    ] {
        let (mut ui, view, _) = mount();
        let button = node(&ui, "New Tab");
        assert_eq!(updates(&mut ui, button)[&33], "New Tab");
        for (revision, key) in [(1, first), (2, next), (3, "")] {
            assert!(apply(&view, p, revision, key));
            assert_eq!(node(&ui, "New Tab"), button);
            let delivered = updates(&mut ui, button);
            let expected = frame(p, revision, key);
            assert_eq!(delivered[&33], expected["help"]);
            if p == Platform::Windows {
                assert_eq!(delivered[&51], key);
            } else {
                assert!(!delivered.contains_key(&51));
            }
            assert!(!apply(&view, p, revision, first));
            assert!(updates(&mut ui, button).is_empty());
        }
    }
}

#[test]
fn help_and_queued_new_tab_clicks_cannot_cross_replacement_or_retirement() {
    let p = Platform::Windows;
    let (mut ui, view, events) = mount();
    let button = node(&ui, "New Tab");
    assert!(apply(&view, p, 1, "Ctrl+T"));
    updates(&mut ui, button);
    let mut foreign = frame(p, 2, "");
    foreign["space"] = json!(id(44));
    assert!(!view.apply_new_tab_help(p, TOKEN, 2, Some(foreign.to_string().as_bytes())));
    assert!(updates(&mut ui, button).is_empty());
    assert!(!view.apply_new_tab_help(p, TOKEN, 2, Some(b"{}")));
    let fallback = updates(&mut ui, button);
    assert_eq!(fallback[&33], "New Tab");
    assert_eq!(fallback[&51], "");
    assert!(!apply(&view, p, 2, "Ctrl+T"));
    assert!(apply(&view, p, 3, "Ctrl+T"));
    updates(&mut ui, button);
    let fresh = id(45);
    batch(|| {
        assert!(view.apply(W, S, Some((&fresh, DATA))));
        click(&mut ui, button);
    });
    assert!(events.borrow().is_empty());
    assert!(!apply(&view, p, 4, "Ctrl+T"));
    assert_eq!(updates(&mut ui, button)[&33], "New Tab");
    assert_eq!(node(&ui, "New Tab"), button);
    assert_eq!(click(&mut ui, button), 1);
    assert_eq!(
        events.borrow()[0].wire(),
        format!("1|{W}|{S}|{fresh}|new").as_bytes()
    );
    assert!(!view.apply(W, S, None));
    assert_eq!(click(&mut ui, button), 0);
}

// A failed owner delivery must not leave an obsolete shortcut visible.
#[test]
fn malformed_mac_hint_restores_plain_help_and_consumes_revision() {
    let p = Platform::Mac;
    for bad in ["Other (⌘T)", "New Tab ()", "New Tab (  )", "New Tab (⌘T"] {
        let (mut ui, view, _) = mount();
        let button = node(&ui, "New Tab");
        updates(&mut ui, button);
        assert!(apply(&view, p, 1, "⌘T"));
        assert_eq!(updates(&mut ui, button)[&33], "New Tab (⌘T)");
        let mut malformed = frame(p, 2, "");
        malformed["help"] = json!(bad);
        assert!(!view.apply_new_tab_help(p, TOKEN, 2, Some(malformed.to_string().as_bytes())));
        assert_eq!(updates(&mut ui, button)[&33], "New Tab");
        assert!(!apply(&view, p, 2, "⌘T"));
    }
}

fn appearance(ui: &mut Ui) -> HashMap<u32, (u32, u32, f32)> {
    let mut result = HashMap::new();
    let mut batch = Commands::default();
    // SAFETY: copy only scalar properties before the next interaction.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut batch), 1);
        for i in 0..batch.len {
            let cmd = &*batch.data.add(i);
            if cmd.op == 5 {
                let a = cmd.appearance;
                result.insert(cmd.id, (a.mask, a.foreground_rgba, a.border_width));
            }
        }
    }
    result
}

#[test]
fn windows_new_tab_removes_native_border_and_tracks_secondary_ink() {
    const BORDER_WIDTH: u32 = 1 << 4;
    const FOREGROUND: u32 = 1 << 1;
    const SECONDARY: u32 = 1 << 22;
    for platform in [Platform::Mac, Platform::Windows] {
        let mut ui = Ui::new("Sidebar", "space.aven.newtab", 300., 36.);
        aven_sidebar_view::mount_new_tab(&mut ui, platform, || {});
        let row = node(&ui, "New Tab");
        let children: Vec<_> = ui
            .inspect()
            .into_iter()
            .filter(|n| n.parent == Some(row))
            .map(|n| n.id)
            .collect();
        assert_eq!(children.len(), 2);
        let initial = appearance(&mut ui);
        let (mask, _, width) = initial[&row];
        if platform == Platform::Mac {
            assert_eq!(mask & BORDER_WIDTH, 0);
            for id in children {
                assert_eq!(initial[&id].0 & (SECONDARY | FOREGROUND), SECONDARY);
            }
            continue;
        }
        assert_eq!(mask & BORDER_WIDTH, BORDER_WIDTH);
        assert_eq!(width, 0.);
        for id in &children {
            assert_eq!(initial[id].0 & (SECONDARY | FOREGROUND), FOREGROUND);
            assert_eq!(initial[id].1, 0x1a202bb8);
        }
        for (contrast, foreground, expected) in [
            (0, 0x001122ff, 0xf5f7fab8),
            (1, 0xfada22ff, 0xfada22ff),
            (1, 0x362371ff, 0x362371ff),
            (0, 0x362371ff, 0xf5f7fab8),
        ] {
            let bytes: Vec<_> = [2, 2, 1, contrast, foreground, 0x102030ff]
                .into_iter()
                .flat_map(u32::to_le_bytes)
                .collect();
            // SAFETY: the synthetic environment is borrowed synchronously by the live UI.
            unsafe {
                assert_eq!(
                    eidos::eidos_ui_environment(
                        &mut ui,
                        Bytes {
                            data: bytes.as_ptr(),
                            len: bytes.len()
                        }
                    ),
                    1
                );
            }
            let changed = appearance(&mut ui);
            assert_eq!(node(&ui, "New Tab"), row);
            for id in &children {
                assert_eq!(changed[id].1, expected);
            }
        }
    }
}
