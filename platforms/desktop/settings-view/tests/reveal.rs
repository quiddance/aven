#[path = "support/menus.rs"]
mod menus;
#[path = "support/startup.rs"]
mod startup;
use aven_settings_view::{startup::Startup, switcher::Switcher};
use eidos::{batch, eidos_ui_updates, style, Commands, Ui};
use serde_json::json;
use std::{cell::Cell, rc::Rc};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";

fn mount() -> (Ui, Startup, Switcher, Rc<Cell<usize>>) {
    let mut ui = Ui::new("General", "space.aven.component", 480., 240.);
    let mut groups = None;
    let edits = Rc::new(Cell::new(0));
    ui.scroll(style! {height:120}, |ui| {
        let first = edits.clone();
        let second = edits.clone();
        groups = Some((
            Startup::mount(ui, WINDOW, SESSION, move |_| first.set(first.get() + 1)).unwrap(),
            Switcher::mount(ui, WINDOW, SESSION, move |_| second.set(second.get() + 1)).unwrap(),
        ));
    });
    ui.on_snapshot(|_| Ok(()));
    let (startup, switcher) = groups.unwrap();
    (ui, startup, switcher, edits)
}
fn startup_frame(revision: u64, enabled: bool) -> Vec<u8> {
    serde_json::to_vec(
        &json!({"version":1,"window":WINDOW,"session":SESSION,"revision":revision,
        "restore":true,"warn":true,"canRestore":enabled,"canWarn":enabled}),
    )
    .unwrap()
}
fn menu_frame(revision: u64) -> Vec<u8> {
    serde_json::to_vec(
        &json!({"version":1,"window":WINDOW,"session":SESSION,"revision":revision,
        "layout":"list","count":5,"scope":"allSpaces"}),
    )
    .unwrap()
}
fn target(ui: &Ui, title: &str) -> (u32, u32) {
    let nodes = ui.inspect();
    let heading = nodes.iter().find(|n| n.text == title).unwrap().id;
    let scroll = nodes.iter().find(|n| n.kind == 6).unwrap().id;
    (heading, scroll)
}
fn requests(ui: &mut Ui) -> Vec<(u32, u32)> {
    let mut updates = Commands::default();
    let mut scrolls = vec![];
    // SAFETY: copy only scalar fields before calling into the owned UI again.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut updates), 1);
        for i in 0..updates.len {
            let cmd = &*updates.data.add(i);
            assert_ne!(cmd.op, 13, "unexpected focus request");
            if cmd.op == 64 {
                scrolls.push((cmd.id, cmd.index));
            }
        }
    }
    scrolls
}

#[test]
fn grouped_headings_reveal_once_without_rebuilding_or_consuming_edits() {
    let (mut ui, mut startup, mut switcher, edits) = mount();
    assert!(startup.apply(1, Some(&startup_frame(1, true))));
    let switches = startup::switches(&mut ui, [true, true], [true, true]);
    assert!(switcher.apply(1, Some(&menu_frame(1))));
    let menus = menus::menus(&mut ui, [0, 1, 1]);
    let mut verify = |title: &str, request: &dyn Fn(u64) -> bool| {
        let expected = target(&ui, title);
        assert!(!request(2));
        assert!(request(1));
        assert!(!request(1));
        assert_eq!(requests(&mut ui), [expected]);
        assert_eq!(target(&ui, title), expected);
        assert!(requests(&mut ui).is_empty());
    };
    verify("Startup", &|n| startup.reveal(n));
    verify("Tab switcher", &|n| switcher.reveal(n));
    assert_eq!(edits.get(), 0);
    assert!(startup::toggle(&mut ui, switches[0], false));
    assert!(menus::pick(&mut ui, menus[0], 1));
    assert_eq!(edits.get(), 2);
}
#[test]
fn stale_and_not_yet_mounted_requests_do_not_consume_the_next_heading() {
    let (mut ui, mut startup, mut switcher, _) = mount();
    assert!(startup.apply(1, Some(&startup_frame(1, true))));
    assert!(switcher.apply(1, Some(&menu_frame(1))));
    batch(|| {
        assert!(startup.apply(2, Some(&startup_frame(2, true))));
        assert!(switcher.apply(2, Some(&menu_frame(2))));
        for n in [1, 2] {
            assert!(!startup.reveal(n));
            assert!(!switcher.reveal(n));
        }
    });
    assert!(requests(&mut ui).is_empty());
    assert!(startup.reveal(2));
    assert!(switcher.reveal(2));
    // Eidos coalesces requests sharing the same ordinary scroll owner.
    let expected = target(&ui, "Tab switcher");
    assert_eq!(requests(&mut ui), [expected]);
}

#[test]
fn changes_revoke_even_inside_an_outer_batch() {
    let (mut ui, mut startup, mut switcher, edits) = mount();
    assert!(startup.apply(1, Some(&startup_frame(1, true))));
    let switches = startup::switches(&mut ui, [true, true], [true, true]);
    assert!(switcher.apply(1, Some(&menu_frame(1))));
    let menus = menus::menus(&mut ui, [0, 1, 1]);
    batch(|| {
        assert!(startup::toggle(&mut ui, switches[0], false));
        assert!(menus::pick(&mut ui, menus[1], 2));
        assert!(!startup.reveal(1));
        assert!(!switcher.reveal(1));
    });
    assert_eq!(edits.get(), 2);
    assert!(!startup.reveal(1));
    assert!(!switcher.reveal(1));
    assert!(requests(&mut ui).is_empty());
}

#[test]
fn visible_disabled_heading_is_reachable_but_removed_targets_expire() {
    let (mut ui, mut startup, mut switcher, edits) = mount();
    assert!(startup.apply(1, Some(&startup_frame(1, false))));
    let controls = startup::switches(&mut ui, [true, true], [false, false]);
    assert!(!startup::toggle(&mut ui, controls[1], false));
    assert!(startup.reveal(1));
    let expected = target(&ui, "Startup");
    assert_eq!(requests(&mut ui), [expected]);
    assert_eq!(edits.get(), 0);
    assert!(switcher.apply(1, Some(&menu_frame(1))));
    assert!(switcher.reveal(1));
    assert!(!switcher.apply(2, Some(b"{}")));
    assert!(!switcher.reveal(1));
    assert!(!switcher.reveal(2));
    assert!(startup.apply(2, Some(&startup_frame(2, true))));
    assert!(!startup.apply(3, None));
    assert!(!startup.reveal(2));
    assert!(requests(&mut ui).is_empty());
    assert!(switcher.apply(3, Some(&menu_frame(3))));
    assert!(switcher.reveal(3));
    drop(switcher);
    assert!(requests(&mut ui).is_empty());
    assert!(startup.apply(4, Some(&startup_frame(4, true))));
    drop(ui);
    assert!(!startup.reveal(4));
}
