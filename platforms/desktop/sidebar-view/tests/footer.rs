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
fn mount(footer: Footer) -> (Ui, FooterView, Events) {
    let mut ui = Ui::new("Footer", "space.aven.component", 320., 44.);
    let events = Events::default();
    let output = events.clone();
    let view = FooterView::mount(&mut ui, move |event| output.borrow_mut().push(event));
    ui.on_snapshot(|_| Ok(()));
    assert!(view.apply(Some(footer)));
    (ui, view, events)
}
fn button(ui: &Ui, label: &str) -> u32 {
    ui.inspect().iter().find(|n| n.label == label).unwrap().id
}
fn click(ui: &mut Ui, id: u32) {
    // SAFETY: synchronous empty input on this test's live root.
    unsafe {
        eidos_ui_event(
            ui,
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
fn selection(ui: &mut Ui) -> Vec<(u32, bool)> {
    let mut commands = Commands::default();
    let mut changes = Vec::new();
    // SAFETY: read only this update batch before any other UI call.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        for i in 0..commands.len {
            let c = &*commands.data.add(i);
            if c.op == 35 {
                changes.push((c.id, c.checked != 0));
            }
        }
    }
    changes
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
            3
        );
        assert!(nodes.iter().any(|node| node.text == "\u{F16B}"));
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
