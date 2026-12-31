use aven_nav_view::NavigationView;
use eidos::{batch, eidos_ui_event, Bytes, Ui};
use std::{cell::RefCell, rc::Rc};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const DATA: &str = include_str!("fixtures/navigation-v1.jsonl");

type Events = Rc<RefCell<Vec<String>>>;

fn mount() -> (Ui, NavigationView, Events) {
    let mut ui = Ui::new("Navigation", "space.aven.component", 300., 60.);
    let events = Events::default();
    let output = events.clone();
    let view = NavigationView::mount(&mut ui, WINDOW, move |bytes| {
        output
            .borrow_mut()
            .push(String::from_utf8(bytes.to_vec()).unwrap())
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, events)
}

fn frame(index: usize) -> &'static [u8] {
    DATA.lines().nth(index).unwrap().as_bytes()
}

fn node(ui: &Ui, label: &str) -> u32 {
    ui.inspect().iter().find(|n| n.text == label).unwrap().id
}

fn click(ui: &mut Ui, id: u32) -> i32 {
    // SAFETY: synchronous empty click on a synthetic tree owned by this thread.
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
        )
    }
}

#[test]
fn each_button_emits_exactly_one_scoped_event() {
    for (index, label, disabled, command) in [
        (0, "Back", "Forward", "back"),
        (0, "Reload", "Forward", "reload"),
        (1, "Forward", "Back", "forward"),
        (1, "Stop", "Back", "stop"),
    ] {
        let (mut ui, mut view, events) = mount();
        assert!(view.apply(1, 1, Some(frame(index))));
        let denied = node(&ui, disabled);
        assert_eq!(click(&mut ui, denied), 0);
        let id = node(&ui, label);
        assert_eq!(click(&mut ui, id), 1);
        assert_eq!(click(&mut ui, id), 0);
        assert_eq!(
            *events.borrow(),
            [format!(
                "1|{WINDOW}|AAAAAAAA-BBBB-CCCC-DDDD-{:012}|{command}",
                11 + index
            )]
        );
        assert!(!view.apply(2, 1, Some(frame(index))));
    }
}

#[test]
fn availability_changes_independently_of_mode() {
    let (mut ui, mut view, events) = mount();
    assert!(view.apply(1, 1, Some(frame(1))));
    let stop = node(&ui, "Stop");
    let forward = node(&ui, "Forward");
    assert!(view.apply(2, 1, Some(frame(2))));
    assert_eq!(stop, node(&ui, "Stop"));
    assert_eq!(forward, node(&ui, "Forward"));
    assert_eq!(click(&mut ui, stop), 0);
    assert_eq!(click(&mut ui, forward), 0);
    assert!(view.apply(3, 1, Some(frame(3))));
    let reload = node(&ui, "Reload");
    assert_ne!(reload, stop);
    assert_eq!(click(&mut ui, reload), 0);
    assert!(events.borrow().is_empty());
}

#[test]
fn retired_buttons_cannot_click_through_batched_replacements() {
    let (mut ui, mut view, events) = mount();
    assert!(view.apply(1, 1, Some(frame(0))));
    let back = node(&ui, "Back");
    let reload = node(&ui, "Reload");
    let updated = DATA.lines().next().unwrap().replace("000011", "000015");
    batch(|| {
        assert!(view.apply(2, 1, Some(frame(1))));
        let _ = click(&mut ui, reload);
        assert!(view.apply(3, 1, Some(updated.as_bytes())));
    });
    assert_eq!(back, node(&ui, "Back"));
    assert_ne!(reload, node(&ui, "Reload"));
    assert_eq!(click(&mut ui, reload), 0);
    let next = updated.replace("000015", "000016");
    assert!(view.apply(4, 2, Some(next.as_bytes())));
    assert_ne!(back, node(&ui, "Back"));
    assert_eq!(click(&mut ui, back), 0);
    let live = node(&ui, "Back");
    drop(view);
    assert_eq!(click(&mut ui, live), 0);
    assert!(events.borrow().is_empty());
}

#[test]
fn stale_or_invalid_input_revokes_all_controls() {
    let line = DATA.lines().nth(1).unwrap();
    let positional =
        format!(r#" [1,"{WINDOW}","AAAAAAAA-BBBB-CCCC-DDDD-000000000012",false,true,true,true]"#);
    let foreign = line.replace(WINDOW, "AAAAAAAA-BBBB-CCCC-DDDD-000000000099");
    let extra = line.replacen('{', r#"{"url":"hidden","#, 1);
    let duplicate = line.replacen('{', r#"{"version":1,"#, 1);
    for (revision, page, bytes) in [
        (2, 2, None),
        (1, 2, Some(frame(1))),
        (2, 1, Some(frame(1))),
        (2, 2, Some(positional.as_bytes())),
        (2, 2, Some(foreign.as_bytes())),
        (2, 2, Some(extra.as_bytes())),
        (2, 2, Some(duplicate.as_bytes())),
    ] {
        let (mut ui, mut view, events) = mount();
        assert!(view.apply(1, 2, Some(frame(0))));
        let old = node(&ui, "Back");
        assert!(!view.apply(revision, page, bytes));
        assert!(ui
            .inspect()
            .iter()
            .all(|n| n.label.is_empty() && n.text.is_empty()));
        assert_eq!(click(&mut ui, old), 0);
        assert!(events.borrow().is_empty());
    }
}

#[test]
fn refreshed_back_uses_the_new_token_and_recovers_after_consumption() {
    let (mut ui, mut view, events) = mount();
    assert!(view.apply(1, 1, Some(frame(1))));
    let back = node(&ui, "Back");
    assert_eq!(click(&mut ui, back), 0);
    for revision in [2, 3] {
        let token = format!("AAAAAAAA-BBBB-CCCC-DDDD-{revision:012}");
        let line = DATA
            .lines()
            .next()
            .unwrap()
            .replace("AAAAAAAA-BBBB-CCCC-DDDD-000000000011", &token);
        assert!(view.apply(revision, 1, Some(line.as_bytes())));
        assert_eq!(node(&ui, "Back"), back);
        assert_eq!(click(&mut ui, back), 1);
        assert_eq!(
            events.borrow_mut().pop(),
            Some(format!("1|{WINDOW}|{token}|back"))
        );
        assert_eq!(click(&mut ui, back), 0);
    }
}
