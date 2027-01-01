use aven_library_view::folios::*;
use eidos::{eidos_ui_event, eidos_ui_updates, Bytes, Commands, Ui};
use std::{cell::RefCell, rc::Rc};

const OPENING: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const FIRST: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const SECOND: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000003";
type Log = Rc<RefCell<Vec<(u64, FolioAction)>>>;

fn mount() -> (Ui, FolioList, Log) {
    let mut ui = Ui::new("Folios", "space.aven.component", 320., 480.);
    ui.on_snapshot(|_| Ok(()));
    let log = Log::default();
    let sink = log.clone();
    let list =
        FolioList::mount(&mut ui, OPENING, move |r, a| sink.borrow_mut().push((r, a))).unwrap();
    (ui, list, log)
}

fn frame(revision: u64) -> FolioFrame<'static> {
    FolioFrame {
        opening: OPENING,
        revision,
        filtered: false,
        can_create: true,
        rows: vec![
            FolioRow {
                id: FIRST.into(),
                title: "Orbit notes".into(),
                selected: true,
                enabled: true,
            },
            FolioRow {
                id: SECOND.into(),
                title: "Board draft".into(),
                selected: false,
                enabled: true,
            },
        ],
    }
}

fn id(ui: &Ui, title: &str) -> u32 {
    ui.inspect().iter().find(|n| n.label == title).unwrap().id
}

fn click(ui: &mut Ui, id: u32) -> bool {
    // SAFETY: synchronous activation of the owned UI with no borrowed payload.
    unsafe { eidos_ui_event(ui, id, 0, Bytes::default(), 0) == 1 }
}

#[test]
fn native_selection_and_actions_use_the_current_projection_once() {
    let (mut ui, mut list, log) = mount();
    assert!(list.apply(frame(1)));
    let first = id(&ui, "Orbit notes");
    let second = id(&ui, "Board draft");
    let create = id(&ui, "New Folio");
    let mut updates = Commands::default();
    // SAFETY: inspect the command buffer before the next mutation of this UI.
    unsafe {
        assert_eq!(eidos_ui_updates(&mut ui, &mut updates), 1);
        let commands = std::slice::from_raw_parts(updates.data, updates.len);
        for (id, value) in [(first, 1), (second, 0)] {
            assert!(commands
                .iter()
                .any(|c| c.op == 35 && c.id == id && c.checked == value));
        }
    }
    let mut other = frame(9);
    other.opening = FIRST;
    assert!(!list.apply(other));
    assert!(!list.apply(frame(1)));
    assert!(click(&mut ui, second));
    assert!(!click(&mut ui, create));
    assert_eq!(log.take(), [(1, FolioAction::Select(SECOND.into()))]);
    let mut next = frame(2);
    next.rows[1].enabled = false;
    assert!(list.apply(next));
    assert!(!click(&mut ui, first));
    let disabled = id(&ui, "Board draft");
    assert!(!click(&mut ui, disabled));
    let new = id(&ui, "New Folio");
    assert!(click(&mut ui, new));
    assert_eq!(log.take(), [(2, FolioAction::New)]);
}

#[test]
fn empty_and_no_matches_keep_creation_permission() {
    let (mut ui, mut list, _) = mount();
    for (revision, filtered) in [(1, false), (2, true)] {
        let mut f = frame(revision);
        f.rows.clear();
        f.filtered = filtered;
        f.can_create = filtered;
        assert!(list.apply(f));
        assert_eq!(
            ui.inspect().iter().any(|n| n.text == "No matching Folios"),
            filtered
        );
        let create = id(&ui, "New Folio");
        assert_eq!(click(&mut ui, create), filtered);
    }
}

#[test]
fn malformed_frames_hide_titles_and_access_loss_is_terminal() {
    let (mut ui, mut list, log) = mount();
    for i in 0..5 {
        assert!(list.apply(frame(i * 2 + 1)));
        let old = id(&ui, "Orbit notes");
        let mut invalid = frame(i * 2 + 2);
        match i {
            0 => invalid.rows[1].id = FIRST.into(),
            1 => invalid.rows[0].id.clear(),
            2 => invalid.rows[1].selected = true,
            3 => invalid.rows[1].title.clear(),
            _ => invalid.rows[1].title.push('\n'),
        }
        assert!(!list.apply(invalid));
        assert!(!list.apply(frame(i * 2 + 2)));
        assert!(!click(&mut ui, old));
        assert!(!ui.inspect().iter().any(|n| n.text == "Orbit notes"));
    }
    assert!(list.apply(frame(11)));
    let old = id(&ui, "Board draft");
    list.clear();
    assert!(!list.apply(frame(u64::MAX)));
    assert!(!click(&mut ui, old));
    assert!(!ui.inspect().iter().any(|n| n.label == "Board draft"));
    assert!(log.borrow().is_empty());
    let weak = Rc::downgrade(&log);
    drop(log);
    drop(list);
    assert!(weak.upgrade().is_none());
}

#[test]
fn selection_refresh_keeps_viewport_and_retires_old_targets() {
    fn viewport(ui: &Ui, mut id: u32) -> u32 {
        let nodes = ui.inspect();
        loop {
            let node = nodes.iter().find(|n| n.id == id).unwrap();
            if node.kind == 6 {
                return node.id;
            } // EIDOS_UI_SCROLL
            id = node
                .parent
                .expect("row must descend from a scroll viewport");
        }
    }
    let (mut ui, mut list, log) = mount();
    assert!(list.apply(frame(1)));
    let old = id(&ui, "Board draft");
    let scroll = viewport(&ui, old);
    assert!(click(&mut ui, old));
    let mut refreshed = frame(2);
    refreshed.rows[0].selected = false;
    refreshed.rows[1].selected = true;
    assert!(list.apply(refreshed));
    let current = id(&ui, "Board draft");
    assert_ne!(old, current);
    assert_eq!(viewport(&ui, current), scroll);
    assert!(!click(&mut ui, old));
    assert!(click(&mut ui, current));
    assert_eq!(log.borrow().len(), 2);
}
