use aven_command_view::{Action, CommandEditor, EditorEvent, EditorInput};
use eidos::{batch, eidos_ui_event, eidos_ui_updates, Bytes, Commands, Ui};
use std::{cell::RefCell, rc::Rc};
const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const OTHER: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const LABEL: &str = "Search or Enter URL";
type Events = Rc<RefCell<Vec<EditorEvent>>>;

fn mount() -> (Ui, CommandEditor, Events) {
    let mut ui = Ui::new("Commands", "space.aven.component", 640., 360.);
    let events = Events::default();
    let sink = events.clone();
    let view = CommandEditor::mount(&mut ui, SESSION, LABEL, "seed".into(), move |event| {
        sink.borrow_mut().push(event)
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, events)
}
fn frame(revision: u64) -> Vec<u8> {
    let data = include_str!("../../command-ui/tests/fixtures/command-v1.json");
    let mut frame = serde_json::from_str::<serde_json::Value>(data).unwrap()[0].take();
    frame["revision"] = revision.into();
    serde_json::to_vec(&frame).unwrap()
}
fn node(ui: &Ui, label: &str) -> u32 {
    ui.inspect().iter().find(|n| n.label == label).unwrap().id
}
fn send(ui: &mut Ui, id: u32, kind: u32, text: &str, phase: u8) {
    // SAFETY: test root and input remain valid during synchronous delivery.
    unsafe {
        eidos_ui_event(
            ui,
            id,
            kind,
            Bytes {
                data: text.as_ptr(),
                len: text.len(),
            },
            phase,
        );
    }
}
fn updates(ui: &mut Ui, id: u32) -> Vec<u32> {
    let mut cmds = Commands::default();
    // SAFETY: copy only scalar opcodes while this root's output is borrowed.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut cmds), 1);
        (0..cmds.len)
            .filter_map(|i| {
                let cmd = &*cmds.data.add(i);
                (cmd.id == id).then_some(cmd.op)
            })
            .collect()
    }
}

#[test]
fn refresh_retains_editor_and_forwards_modifiers_once() {
    let (mut ui, mut view, events) = mount();
    assert!(view.apply(0, 1, Some(&frame(1))));
    let id = node(&ui, LABEL);
    let ops = updates(&mut ui, id);
    assert!(ops.contains(&46) && ops.contains(&13));
    send(&mut ui, id, 1, "に", 1);
    send(&mut ui, id, 3, "", 15);
    assert!(events.borrow().is_empty());
    send(&mut ui, id, 1, "日本", 2);
    send(&mut ui, id, 3, "", 15);
    assert_eq!(events.borrow().len(), 1);
    let edit = events.borrow_mut().pop().unwrap();
    assert!(matches!(edit.input,EditorInput::Edit(text) if text=="日本"));
    assert_eq!((edit.revision, edit.generation), (1, 1));
    updates(&mut ui, id);
    assert!(view.apply(1, 2, Some(&frame(2))));
    assert!(view.apply(1, 3, Some(&frame(3))));
    assert_eq!(node(&ui, LABEL), id);
    assert!(!updates(&mut ui, id)
        .iter()
        .any(|op| matches!(op, 0 | 1 | 2 | 13)));
    send(&mut ui, id, 3, "", 15);
    send(&mut ui, id, 3, "", 0);
    assert_eq!(events.borrow().len(), 1);
    let event = events.borrow_mut().pop().unwrap();
    assert_eq!(&*event.session, SESSION);
    assert_eq!((event.revision, event.generation), (3, 1));
    assert!(matches!(event.input,EditorInput::Submit(m) if m.shift&&m.command&&m.alt&&m.control));
}

#[test]
fn edits_revoke_old_rows_and_stale_responses_do_not_rearm() {
    let (mut ui, mut view, events) = mount();
    assert!(view.apply(0, 1, Some(&frame(1))));
    let id = node(&ui, LABEL);
    let old = node(&ui, "New Document");
    batch(|| {
        send(&mut ui, id, 1, "a", 0);
        send(&mut ui, old, 0, "", 0);
        send(&mut ui, id, 1, "ab", 0);
    });
    assert!(!view.apply(1, 2, Some(&frame(2))));
    send(&mut ui, id, 3, "", 0);
    assert_eq!(events.borrow().len(), 2);
    assert!(view.apply(2, 3, Some(&frame(3))));
    let row = node(&ui, "New Document");
    assert_ne!(old, row);
    send(&mut ui, row, 0, "", 0);
    send(&mut ui, id, 3, "", 0);
    assert_eq!(events.borrow().len(), 3);
    assert!(matches!(
        events.borrow()[2].input,
        EditorInput::Select(Action::Result(_))
    ));
}

#[test]
fn retirement_and_foreign_frames_remove_the_editor_permanently() {
    for reject in [true, false] {
        let (mut ui, mut view, events) = mount();
        assert!(view.apply(0, 1, Some(&frame(1))));
        let id = node(&ui, LABEL);
        batch(|| {
            if reject {
                let foreign = String::from_utf8(frame(2)).unwrap().replace(SESSION, OTHER);
                assert!(!view.apply(0, 2, Some(foreign.as_bytes())));
            } else {
                view.retire();
            }
            send(&mut ui, id, 1, "stale", 0);
            send(&mut ui, id, 3, "", 0);
        });
        assert!(ui.inspect().iter().all(|n| n.label != LABEL));
        assert!(!view.apply(0, 3, Some(&frame(3))));
        assert!(events.borrow().is_empty());
    }
    let (_ui, mut view, _) = mount();
    view.retire();
    assert!(!view.apply(0, 1, Some(&frame(1))));
}

#[test]
fn invalid_first_delivery_prevents_mount() {
    let (_ui, mut view, _) = mount();
    assert!(!view.apply(1, 1, Some(&frame(1))));
    assert!(!view.apply(0, 2, Some(&frame(2))));
    for deny in [None, Some(&b"{}"[..])] {
        let (ui, mut view, events) = mount();
        assert!(!view.apply(0, 1, deny));
        assert!(!view.apply(0, 2, Some(&frame(2))));
        assert!(ui.inspect().iter().all(|n| n.label != LABEL));
        assert!(events.borrow().is_empty());
    }
}

#[test]
fn submit_cannot_be_replayed_by_delayed_edit() {
    let (mut ui, mut view, events) = mount();
    assert!(view.apply(0, 1, Some(&frame(1))));
    let id = node(&ui, LABEL);
    send(&mut ui, id, 3, "", 0);
    send(&mut ui, id, 1, "next", 0);
    send(&mut ui, id, 3, "", 0);
    assert_eq!(events.borrow().len(), 2);
    assert!(matches!(events.borrow()[1].input, EditorInput::Edit(_)));
    assert_eq!(events.borrow()[1].generation, 1);
    assert!(!view.apply(0, 2, Some(&frame(2))));
    send(&mut ui, id, 3, "", 0);
    assert_eq!(events.borrow().len(), 2);
    assert!(view.apply(1, 3, Some(&frame(3))));
    send(&mut ui, id, 3, "", 0);
    assert_eq!(events.borrow().len(), 3);
    assert_eq!(events.borrow()[2].revision, 3);
    view.retire();
    send(&mut ui, id, 1, "late", 0);
    assert_eq!(events.borrow().len(), 3);
}
