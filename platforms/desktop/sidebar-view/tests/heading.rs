use aven_sidebar_view::{
    footer::{Platform, Space},
    heading::{Heading, HeadingView, Toggle},
};
use eidos::{batch, eidos_ui_event, eidos_ui_focus, eidos_ui_updates, Bytes, Commands, Ui};
use std::{cell::RefCell, rc::Rc};

fn data(platform: Platform) -> Heading {
    Heading {
        window: "AAAAAAAA-BBBB-CCCC-DDDD-000000000001".into(),
        presentation: "AAAAAAAA-BBBB-CCCC-DDDD-000000000002".into(),
        platform,
        space: Space {
            id: "AAAAAAAA-BBBB-CCCC-DDDD-000000000003".into(),
            label: "Work".into(),
            icon: "\u{F042}".into(),
        },
        collapsed: false,
        enabled: true,
    }
}

fn mount(h: &Heading) -> (Ui, HeadingView, Rc<RefCell<Vec<Toggle>>>) {
    let mut ui = Ui::new("Heading", "space.aven.component", 320., 28.);
    let events = Rc::new(RefCell::new(Vec::new()));
    let output = events.clone();
    let view = HeadingView::mount(&mut ui, move |event| output.borrow_mut().push(event));
    ui.on_snapshot(|_| Ok(()));
    assert!(view.apply(Some(h.clone())));
    (ui, view, events)
}

fn button(ui: &Ui, h: &Heading) -> u32 {
    ui.inspect()
        .iter()
        .find(|n| n.label == h.space.label)
        .unwrap()
        .id
}

fn click(ui: &mut Ui, id: u32) {
    // SAFETY: empty input dispatched synchronously on the live test root.
    unsafe {
        eidos_ui_event(ui, id, 0, Bytes::default(), 0);
    }
}

fn details(ui: &mut Ui, id: u32, value: &str, hint: &str) {
    let mut commands = Commands::default();
    // SAFETY: the root owns all command buffers until its next API call.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        let update = (0..commands.len)
            .map(|i| &*commands.data.add(i))
            .rfind(|c| c.op == 53 && c.id == id)
            .unwrap();
        assert_eq!(
            std::slice::from_raw_parts(update.text.data, update.text.len),
            value.as_bytes()
        );
        assert_eq!(
            std::slice::from_raw_parts(update.label.data, update.label.len),
            hint.as_bytes()
        );
    }
}

#[test]
fn retained_name_state_and_native_disclosure_feedback() {
    for (platform, collapse, expand) in [
        (Platform::Mac, "Collapse Pinned Tabs", "Expand Pinned Tabs"),
        (Platform::Windows, "Hide pinned tabs", "Show pinned tabs"),
    ] {
        let mut h = data(platform);
        let (mut ui, view, _) = mount(&h);
        let id = button(&ui, &h);
        details(&mut ui, id, "Expanded", collapse);
        assert!(ui.inspect().iter().any(|n| n.text == h.space.icon));
        // SAFETY: native hover and focus snapshots are live through each synchronous call.
        unsafe {
            assert_eq!(eidos_ui_event(&mut ui, id, 4, Bytes::default(), 1), 1);
            assert!(ui.inspect().iter().any(|n| n.text == "\u{F05D}"));
            let snapshot = [1u32.to_le_bytes(), id.to_le_bytes(), 0u32.to_le_bytes()].concat();
            assert_eq!(
                eidos_ui_focus(
                    &mut ui,
                    Bytes {
                        data: snapshot.as_ptr(),
                        len: snapshot.len()
                    }
                ),
                1
            );
            assert_eq!(eidos_ui_event(&mut ui, id, 4, Bytes::default(), 0), 1);
        }
        h.collapsed = true;
        h.space.label = "Research 日本語".into();
        assert!(view.apply(Some(h.clone())));
        assert_eq!(button(&ui, &h), id);
        assert!(ui.inspect().iter().any(|n| n.text == "\u{F063}"));
        assert!(ui.inspect().iter().any(|n| n.text == h.space.label));
        details(&mut ui, id, "Collapsed", expand);
    }
}

#[test]
fn one_toggle_per_live_presentation_even_during_a_batch() {
    let mut h = data(Platform::Mac);
    let (mut ui, view, events) = mount(&h);
    let id = button(&ui, &h);
    batch(|| {
        click(&mut ui, id);
        click(&mut ui, id);
    });
    assert!(view.apply(Some(h.clone())));
    click(&mut ui, id);
    assert_eq!(
        *events.borrow(),
        [Toggle {
            window: h.window.clone(),
            presentation: h.presentation.clone(),
            space: h.space.id.clone(),
            collapsed: false
        }]
    );
    h.presentation = h.window.clone();
    batch(|| {
        assert!(view.apply(Some(h.clone())));
        click(&mut ui, id);
    });
    let fresh = button(&ui, &h);
    assert_ne!(id, fresh);
    click(&mut ui, fresh);
    assert_eq!(events.borrow().len(), 2);
    assert_eq!(events.borrow()[1].presentation, h.presentation);
}

#[test]
fn inconsistent_heading_revokes_both_heading_and_rows() {
    let bytes = include_bytes!("../../sidebar-ui/tests/fixtures/sidebar-v1.json");
    let window = "AAAAAAAA-BBBB-CCCC-DDDD-000000000000";
    let space = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
    let mut header = data(Platform::Windows);
    header.window = window.into();
    header.space.id = space.into();
    header.collapsed = false;
    let mut ui = Ui::new("Sidebar", "space.aven.component", 320., 640.);
    let view = HeadingView::mount(&mut ui, |_| panic!("obsolete heading"));
    let rows = aven_sidebar_view::SidebarView::mount(&mut ui, |_| panic!("obsolete row"));
    ui.on_snapshot(|_| Ok(()));
    assert!(rows.apply_with_heading(&view, window, space, Some((header.clone(), bytes))));
    let stale = button(&ui, &header);
    let row = ui
        .inspect()
        .into_iter()
        .find(|n| n.label == "Pinned")
        .unwrap()
        .id;
    header.collapsed = true;
    assert!(!rows.apply_with_heading(&view, window, space, Some((header, bytes))));
    click(&mut ui, stale);
    click(&mut ui, row);
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.label.is_empty() && n.text.is_empty()));
}

#[test]
fn invalidation_and_disabled_states_fail_closed() {
    let mut h = data(Platform::Windows);
    let (mut ui, view, events) = mount(&h);
    let id = button(&ui, &h);
    h.enabled = false;
    batch(|| {
        assert!(view.apply(Some(h.clone())));
        click(&mut ui, id);
    });
    click(&mut ui, id);
    h.enabled = true;
    batch(|| {
        assert!(!view.apply(None));
        assert!(view.apply(Some(h.clone())));
        click(&mut ui, id);
    });
    assert_ne!(button(&ui, &h), id);
    for invalid in [
        |h: &mut Heading| h.window.make_ascii_lowercase(),
        |h: &mut Heading| h.space.id.clear(),
        |h: &mut Heading| h.presentation.clear(),
        |h: &mut Heading| h.space.label.push('\0'),
        |h: &mut Heading| h.space.icon.clear(),
    ] {
        let old = button(&ui, &h);
        let mut malformed = h.clone();
        invalid(&mut malformed);
        assert!(!view.apply(Some(malformed)));
        assert!(!ui.inspect().iter().any(|n| n.text == h.space.label));
        click(&mut ui, old);
        assert!(view.apply(Some(h.clone())));
    }
    let last = button(&ui, &h);
    drop(view);
    click(&mut ui, last);
    assert!(events.borrow().is_empty());
    assert_eq!(Rc::strong_count(&events), 1);
}
