use aven_sidebar_view::footer::{Action, Footer, FooterView, Intent, Platform, Space};
use eidos::{batch, eidos_ui_event, eidos_ui_updates, Bytes, Commands, Ui};
use std::{cell::RefCell, rc::Rc};

fn data() -> Footer {
    Footer {
        window: "w".into(),
        presentation: "p".into(),
        platform: Platform::Windows,
        right: false,
        spaces: ["A", "B"]
            .map(|id| Space {
                id: id.into(),
                label: format!("Space {id}"),
                icon: "\u{F042}".into(),
            })
            .to_vec(),
        selected: "A".into(),
        downloads_label: "Downloads".into(),
        new_tab_only: false,
    }
}
type Events = Rc<RefCell<Vec<Intent>>>;
// NonNull is neither Send nor Sync. Only the creating thread can use or
// release the app, including when a test assertion unwinds.
struct Root(std::ptr::NonNull<Ui>);

impl Drop for Root {
    fn drop(&mut self) {
        // SAFETY: mount transfers sole ownership of a successful create_app.
        unsafe { eidos::eidos_ui_destroy(self.0.as_ptr()) };
    }
}

impl Root {
    fn inspect(&self) -> Vec<eidos::NodeSnapshot> {
        // SAFETY: this root is live. Only owned snapshots leave this call.
        unsafe { self.0.as_ref() }.inspect()
    }

    fn updates(&mut self) -> &[eidos::Command] {
        let mut commands = Commands::default();
        // SAFETY: the live root owns the batch. The exclusive borrow prevents
        // another host call until this slice and its nested data are consumed.
        unsafe {
            assert_eq!(eidos_ui_updates(self.0.as_ptr(), &mut commands), 1);
            if commands.len == 0 {
                return &[];
            }
            std::slice::from_raw_parts(commands.data, commands.len)
        }
    }
}

fn mount(footer: Footer) -> (Root, FooterView, Events) {
    let events = Events::default();
    let output = events.clone();
    let mut mounted = None;
    let app = eidos::create_app(|| {
        let mut ui = Ui::new("Footer", "space.aven.component", 320., 44.);
        let view = FooterView::mount(&mut ui, move |event| output.borrow_mut().push(event));
        ui.on_snapshot(|_| Ok(()));
        assert!(view.apply(Some(footer)));
        mounted = Some(view);
        ui
    });
    let root = Root(std::ptr::NonNull::new(app).expect("footer construction failed"));
    (root, mounted.unwrap(), events)
}
fn button(ui: &Root, label: &str) -> u32 {
    ui.inspect().iter().find(|n| n.label == label).unwrap().id
}
fn click(ui: &mut Root, id: u32) {
    // SAFETY: synchronous empty input on this test's live root.
    unsafe {
        eidos_ui_event(
            ui.0.as_ptr(),
            id,
            0,
            Bytes {
                data: b"".as_ptr(),
                len: 0,
            },
            0,
        );
    }
}
fn selection(ui: &mut Root) -> Vec<(u32, bool)> {
    ui.updates()
        .iter()
        .filter(|c| c.op == 35)
        .map(|c| (c.id, c.checked != 0))
        .collect()
}

#[test]
fn windows_actions_and_retained_selection() {
    let mut footer = data();
    let (mut ui, view, events) = mount(footer.clone());
    let a = button(&ui, "Space A");
    let b = button(&ui, "Space B");
    assert!(selection(&mut ui).contains(&(a, true)));
    for label in ["Downloads", "Space B", "Create New"] {
        let id = button(&ui, label);
        click(&mut ui, id);
    }
    assert_eq!(
        *events.borrow(),
        [
            Action::Downloads,
            Action::SelectSpace("B".into()),
            Action::Create
        ]
        .map(|action| Intent {
            window: "w".into(),
            presentation: "p".into(),
            action
        })
    );
    footer.spaces.reverse();
    footer.spaces[0].label = "Space B, locked private Space".into();
    footer.selected = "B".into();
    assert!(view.apply(Some(footer)));
    assert_eq!(button(&ui, "Space B, locked private Space"), b);
    let changed = selection(&mut ui);
    assert!(changed.contains(&(a, false)) && changed.contains(&(b, true)));
}

#[test]
fn retired_controls_never_dispatch() {
    let mut footer = data();
    let (mut ui, view, events) = mount(footer.clone());
    let b = button(&ui, "Space B");
    footer.spaces.pop();
    batch(|| {
        assert!(view.apply(Some(footer.clone())));
        click(&mut ui, b);
    });
    let a = button(&ui, "Space A");
    batch(|| {
        view.apply(None);
        assert!(view.apply(Some(footer.clone())));
        click(&mut ui, a);
    });
    assert_ne!(a, button(&ui, "Space A"));
    let create = button(&ui, "Create New");
    footer.spaces.push(footer.spaces[0].clone());
    assert!(!view.apply(Some(footer)));
    click(&mut ui, create);
    assert!(events.borrow().is_empty());
    assert!(!ui.inspect().iter().any(|n| n.label == "Create New"));
}

#[test]
fn right_mac_footer_without_spaces() {
    let (mut ui, _view, events) = mount(Footer {
        platform: Platform::Mac,
        right: true,
        spaces: vec![],
        downloads_label: "View Library".into(),
        new_tab_only: true,
        ..data()
    });
    let new = button(&ui, "New Tab");
    let library = button(&ui, "View Library");
    assert!(new < library);
    click(&mut ui, new);
    click(&mut ui, library);
    assert_eq!(events.borrow()[0].action, Action::NewTab);
    assert_eq!(events.borrow()[1].action, Action::LibraryDownloads);
}

#[test]
fn changing_window_retires_the_previous_target_even_during_a_batch() {
    let (mut ui, view, events) = mount(data());
    let old = button(&ui, "Space A");
    batch(|| {
        assert!(view.apply(Some(Footer {
            window: "other".into(),
            presentation: "next".into(),
            ..data()
        })));
        click(&mut ui, old);
    });
    let replacement = button(&ui, "Space A");
    assert_ne!(replacement, old);
    click(&mut ui, replacement);
    drop(view);
    click(&mut ui, replacement);
    assert_eq!(
        *events.borrow(),
        [Intent {
            window: "other".into(),
            presentation: "next".into(),
            action: Action::SelectSpace("A".into())
        }]
    );
}

#[test]
fn identical_catalog_artwork_on_both_hosts() {
    for platform in [Platform::Mac, Platform::Windows] {
        let (ui, _view, _events) = mount(Footer { platform, ..data() });
        let nodes = ui.inspect();
        assert_eq!(
            nodes.iter().filter(|node| node.text == "\u{F042}").count(),
            if cfg!(windows) && platform == Platform::Windows {
                2
            } else {
                3
            }
        );
        assert!(nodes.iter().any(|node| node.text == "\u{F16B}"));
    }
}

#[cfg(windows)]
#[test]
fn windows_downloads_uses_one_decorative_catalog_font_icon() {
    let (mut ui, _view, _events) = mount(data());
    let parent = button(&ui, "Downloads");
    let nodes = ui.inspect();
    let mut children = nodes.iter().filter(|n| n.parent == Some(parent));
    let icon = children.next().unwrap();
    assert!(children.next().is_none());
    assert!(icon.label.is_empty());
    assert_eq!(icon.text, "note");

    let batch = ui.updates();
    // SAFETY: both expected strings are nonempty and the borrowed batch
    // remains live throughout the byte comparisons.
    unsafe {
        let mut bindings = batch.iter().filter(|command| command.op == 105);
        let books = bindings.next().unwrap();
        assert!(bindings.next().is_none());
        assert_eq!((books.id, books.index), (icon.id, 19000));
        for (bytes, expected) in [
            (&books.text, "ms-appx:///AvenIcons.ttf#Aven Interface Icons"),
            (&books.label, "\u{F042}"),
        ] {
            assert_eq!(bytes.len, expected.len());
            assert_eq!(
                std::slice::from_raw_parts(bytes.data, bytes.len),
                expected.as_bytes()
            );
        }
    }
}

#[test]
fn dropping_footer_releases_callback_owner_while_ui_is_alive() {
    let (ui, view, events) = mount(data());
    let owner = Rc::downgrade(&events);
    drop(events);
    assert!(owner.upgrade().is_some());
    drop(view);
    assert!(owner.upgrade().is_none());
    drop(ui);
}

fn appearance(ui: &mut Root) -> std::collections::HashMap<u32, eidos::Appearance> {
    ui.updates()
        .iter()
        .filter(|c| c.op == 5)
        .map(|c| {
            // Never retain the borrowed font-family buffer across updates.
            (
                c.id,
                eidos::Appearance {
                    font_family: Bytes::default(),
                    ..c.appearance
                },
            )
        })
        .collect()
}

fn environment(ui: &mut Root, scheme: u32, contrast: u32) {
    let raw: Vec<_> = [2, scheme, 1, contrast, 0xfada22ff, 0x102030ff]
        .into_iter()
        .flat_map(u32::to_le_bytes)
        .collect();
    // SAFETY: the synthetic environment is borrowed for this call only.
    unsafe {
        assert_eq!(
            eidos::eidos_ui_environment(
                ui.0.as_ptr(),
                Bytes {
                    data: raw.as_ptr(),
                    len: raw.len()
                }
            ),
            1
        );
    }
}

#[test]
fn idle_footer_tracks_the_selected_space_and_native_palette_in_place() {
    const SECONDARY: u32 = 1 << 22;
    const BORDER_WIDTH: u32 = 1 << 4;
    for platform in [Platform::Mac, Platform::Windows] {
        let mac = platform == Platform::Mac;
        let mut footer = Footer { platform, ..data() };
        footer.spaces[0].icon = "\u{F04D}".into();
        footer.spaces[1].icon = "\u{F10A}".into();
        let (mut ui, view, _) = mount(footer.clone());
        let ids = |ui: &Root| {
            ["Downloads", "Space A", "Space B", "Create New"].map(|label| button(ui, label))
        };
        let controls = ids(&ui);
        let glyphs = controls.map(|id| {
            ui.inspect()
                .into_iter()
                .find(|n| n.parent == Some(id))
                .unwrap()
                .id
        });
        let [_, a, b, _] = controls;
        let [books, work, home, plus] = glyphs;
        let first = appearance(&mut ui);
        assert_eq!(first[&books].font_size, if mac { 20. } else { 19. });
        assert_eq!(first[&plus].font_size, 15.);
        assert_eq!(first[&work].font_size, 13.);
        assert_eq!(first[&home].font_size, 13.);
        assert_eq!(
            first[&a].background_rgba,
            if mac { 0x0000001a } else { 0x1a202b1c }
        );
        assert_eq!(first[&b].background_rgba, 0);
        for id in controls {
            assert_eq!(
                first[&id].mask & BORDER_WIDTH,
                if mac { 0 } else { BORDER_WIDTH }
            );
            assert_eq!(first[&id].border_width, 0.);
        }
        if mac {
            assert_eq!(
                glyphs.map(|id| first[&id].mask & SECONDARY != 0),
                [true, false, true, false]
            );
        } else {
            assert!(glyphs
                .iter()
                .all(|id| first[id].foreground_rgba == 0x1a202bb8));
        }
        footer.selected = "B".into();
        assert!(view.apply(Some(footer)));
        let changed = appearance(&mut ui);
        assert_eq!(changed[&a].background_rgba, 0);
        assert_eq!(changed[&b].background_rgba, first[&a].background_rgba);
        if mac {
            assert_ne!(changed[&work].mask & SECONDARY, 0);
            assert_eq!(changed[&home].mask & SECONDARY, 0);
        }
        for (scheme, contrast, mac_fill, windows_fill, ink) in [
            (2, 0, 0xffffff1a, 0xf5f7fa1c, 0xf5f7fab8),
            (1, 1, 0x0000001a, 0xfada2259, 0xfada22ff),
            (2, 0, 0xffffff1a, 0xf5f7fa1c, 0xf5f7fab8),
        ] {
            environment(&mut ui, scheme, contrast);
            let update = appearance(&mut ui);
            assert_eq!(ids(&ui), controls);
            assert_eq!(
                update[&b].background_rgba,
                if mac { mac_fill } else { windows_fill }
            );
            if !mac {
                assert!(glyphs.iter().all(|id| update[id].foreground_rgba == ink));
            }
        }
    }
}

fn feedback(ui: &mut Root) -> std::collections::HashMap<u32, (u8, u32, u32, i32)> {
    ui.updates()
        .iter()
        .filter(|c| c.op == 50)
        .map(|c| (c.id, (c.checked, c.kind, c.index, c.parent)))
        .collect()
}

#[test]
fn footer_feedback_follows_selection_and_palette_without_rebinding() {
    for platform in [Platform::Mac, Platform::Windows] {
        let mut footer = Footer { platform, ..data() };
        let (mut ui, view, events) = mount(footer.clone());
        let ids = |ui: &Root| {
            ["Downloads", "Space A", "Space B", "Create New"].map(|label| button(ui, label))
        };
        let controls = ids(&ui);
        let [_, a, b, _] = controls;
        let first = feedback(&mut ui);
        let mac = platform == Platform::Mac;
        for id in controls {
            let expected = if !mac {
                (1, 0x1a202b1f, 0x1a202b24, 140)
            } else if id == a {
                (2, 44, 58, 140)
            } else {
                (2, 20, 36, 140)
            };
            assert_eq!(first[&id], expected);
        }
        footer.selected = "B".into();
        assert!(view.apply(Some(footer)));
        let update = feedback(&mut ui);
        if mac {
            assert_eq!(update[&a], first[&b]);
            assert_eq!(update[&b], first[&a]);
        } else {
            assert!(update.is_empty());
        }
        for (scheme, contrast, rgb) in [
            (2, 0, 0xf5f7fa00u32),
            (1, 1, 0xfada2200),
            (1, 0, 0x1a202b00),
        ] {
            environment(&mut ui, scheme, contrast);
            let update = feedback(&mut ui);
            if mac {
                // AppKit resolves its own adaptive label color.
                assert!(update.is_empty());
            } else {
                for id in controls {
                    assert_eq!(update[&id], (1, rgb | 31, rgb | 36, 140));
                }
            }
        }
        assert_eq!(ids(&ui), controls);
        assert!(events.borrow().is_empty());
        click(&mut ui, a);
        assert_eq!(events.borrow().len(), 1);
        assert_eq!(events.borrow()[0].action, Action::SelectSpace("A".into()));
    }
}
