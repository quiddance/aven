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

#[cfg(any(target_os = "macos", windows))]
mod keys {
    use super::*;
    use aven_command_view::EditorPlatform::{Mac, Windows};
    use std::cell::Cell;

    fn tab(ui: &mut Ui, id: u32) -> bool {
        let mut handled = 0;
        // SAFETY: the test owns both the live root and the result byte during the call.
        assert_eq!(
            unsafe { eidos::eidos_ui_plain_tab(ui, id, &mut handled) },
            1
        );
        handled == 1
    }

    #[test]
    fn dropping_an_opening_releases_its_owner_before_the_root() {
        let mut ui = Ui::new("Commands", "space.aven.component", 640., 360.);
        for shown in [false, true] {
            let owner = Rc::new(Cell::new(false));
            let weak = Rc::downgrade(&owner);
            let mut view = CommandEditor::mount_with_keys(
                &mut ui,
                SESSION,
                LABEL,
                String::new(),
                Mac,
                |_| {},
                move |_| owner.get(),
            )
            .unwrap();
            if shown {
                assert!(view.apply(0, 1, Some(&frame(1))));
            }
            drop(view);
            assert!(weak.upgrade().is_none());
            assert!(!ui.inspect().iter().any(|n| n.label == LABEL));
        }
    }

    #[test]
    fn owner_decides_plain_tab_only_on_current_committed_rows() {
        for platform in [Mac, Windows] {
            let mut ui = Ui::new("Commands", "space.aven.component", 640., 360.);
            let requests = Rc::new(RefCell::new(Vec::new()));
            let observed = requests.clone();
            let completion = Rc::new(Cell::new(true));
            let pending = completion.clone();
            let mut view = CommandEditor::mount_with_keys(
                &mut ui,
                SESSION,
                LABEL,
                String::new(),
                platform,
                |event| assert!(matches!(event.input, EditorInput::Edit(_))),
                move |request| {
                    observed.borrow_mut().push(request);
                    !pending.get()
                },
            )
            .unwrap();
            assert!(view.apply(0, 1, Some(&frame(1))));
            let id = node(&ui, LABEL);
            send(&mut ui, id, 1, "に", 1);
            assert!(!tab(&mut ui, id));
            send(&mut ui, id, 1, "日本", 2);
            assert!(!tab(&mut ui, id));
            assert!(requests.borrow().is_empty());
            assert!(view.apply(1, 2, Some(&frame(2))));
            assert!(!tab(&mut ui, id));
            assert!(ui.inspect().iter().any(|n| n.label == "New Document"));
            completion.set(false);
            assert!(tab(&mut ui, id));
            assert!(!tab(&mut ui, id));
            send(&mut ui, id, 3, "", 0);
            assert!(ui.inspect().iter().all(|n| n.label != "New Document"));
            assert_eq!(requests.borrow().len(), 2);
            for request in requests.borrow().iter() {
                assert_eq!(&*request.session, SESSION);
                assert_eq!((request.revision, request.generation), (2, 1));
            }
            assert!(view.apply(1, 3, Some(&frame(3))));
            batch(|| {
                view.retire();
                assert!(!tab(&mut ui, id));
            });
            assert_eq!(requests.borrow().len(), 2);
        }
    }

    #[test]
    fn windows_requests_once_and_mac_keeps_ordinary_return() {
        for platform in [None, Some(Mac), Some(Windows)] {
            let mut ui = Ui::new("Commands", "space.aven.component", 640., 360.);
            let delivered = Rc::new(Cell::new(false));
            let output = delivered.clone();
            let emit = move |event: EditorEvent| {
                assert!(matches!(event.input,EditorInput::Submit(m) if m.alt));
                output.set(true);
            };
            let mut view = match platform {
                None => CommandEditor::mount(&mut ui, SESSION, LABEL, String::new(), emit),
                Some(p) => CommandEditor::mount_with_keys(
                    &mut ui,
                    SESSION,
                    LABEL,
                    String::new(),
                    p,
                    emit,
                    |_| false,
                ),
            }
            .unwrap();
            assert!(view.apply(0, 1, Some(&frame(1))));
            let id = node(&ui, LABEL);
            let mut cmds = Commands::default();
            let mut mode = None;
            let mut bound = false;
            // SAFETY: read the owned UI's command batch before dispatching further input.
            unsafe {
                assert_eq!(eidos_ui_updates(&mut ui, &mut cmds), 1);
                for i in 0..cmds.len {
                    let c = &*cmds.data.add(i);
                    if c.id == id && c.op == 31 {
                        mode = Some(c.index);
                    }
                    if c.id == id && c.op == 62 {
                        bound = true;
                    }
                }
            }
            assert_eq!(mode, Some(if platform == Some(Windows) { 3 } else { 1 }));
            assert_eq!(bound, platform.is_some());
            assert!(!tab(&mut ui, id));
            send(&mut ui, id, 3, "", 4);
            assert!(delivered.get());
        }
    }
}

fn status_frame(revision: u64, empty: bool, status: serde_json::Value) -> Vec<u8> {
    let mut data: serde_json::Value = serde_json::from_slice(&frame(revision)).unwrap();
    if empty {
        data["list"] = serde_json::json!([]);
    }
    data["status"] = status;
    serde_json::to_vec(&data).unwrap()
}

#[test]
fn status_refresh_preserves_input_and_live_results_on_both_hosts() {
    use aven_command_view::EditorPlatform::{Mac, Windows};
    use serde_json::json;
    const START: &str = "Enter a web address or search.";
    const HISTORY: &str = "Browsing history is temporarily unavailable.";
    const COMMANDS: &str = "No matching commands.";
    const PROVIDER: &str = "Enter a search for 東京.";
    const NONE: &str = "No matches.";
    let shown = |ui: &Ui, text: &str| ui.inspect().iter().any(|n| n.text == text);
    for platform in [Mac, Windows] {
        let mut ui = Ui::new("Commands", "space.aven.component", 640., 360.);
        let mut view = CommandEditor::mount_with_keys(
            &mut ui,
            SESSION,
            LABEL,
            String::new(),
            platform,
            |_| panic!("hint emitted an event"),
            |_| false,
        )
        .unwrap();
        ui.on_snapshot(|_| Ok(()));
        assert!(view.apply(0, 1, Some(&frame(1))));
        let input = node(&ui, LABEL);
        let result = node(&ui, "New Document");
        let warning = status_frame(2, false, json!({"historyUnavailable":true}));
        assert!(view.apply(0, 2, Some(&warning)));
        assert!(shown(&ui, HISTORY));
        assert_eq!(node(&ui, "New Document"), result);
        assert!(view.apply(0, 3, Some(&frame(3))));
        assert!(!shown(&ui, HISTORY));
        assert_eq!(node(&ui, "New Document"), result);
        let mac = platform == Mac;
        for (i, (status, expected, history)) in [
            (
                json!({"historyUnavailable":false,"empty":"start"}),
                START,
                false,
            ),
            (
                json!({"historyUnavailable":false,"empty":"query"}),
                if mac { START } else { NONE },
                false,
            ),
            (
                json!({"historyUnavailable":false,"empty":"commands"}),
                if mac { COMMANDS } else { NONE },
                false,
            ),
            (
                json!({"historyUnavailable":true,"empty":"start"}),
                START,
                true,
            ),
            (
                json!({"historyUnavailable":false,"empty":"provider","provider":"東京"}),
                PROVIDER,
                false,
            ),
        ]
        .into_iter()
        .enumerate()
        {
            let revision = i as u64 + 4;
            assert!(view.apply(0, revision, Some(&status_frame(revision, true, status))));
            assert_eq!(node(&ui, LABEL), input);
            assert_eq!(shown(&ui, HISTORY), history);
            for hint in [START, NONE, COMMANDS, PROVIDER] {
                assert_eq!(shown(&ui, hint), hint == expected);
            }
            let text = ui
                .inspect()
                .into_iter()
                .find(|n| n.text == expected)
                .unwrap();
            send(&mut ui, text.id, 0, "", 0);
        }
        view.retire();
        assert!(!shown(&ui, HISTORY) && !shown(&ui, PROVIDER));
        assert!(!ui.inspect().iter().any(|n| n.label == LABEL));
    }
}

#[test]
fn edits_and_invalid_current_frames_remove_status_without_stale_revival() {
    use serde_json::json;
    let (mut ui, mut view, events) = mount();
    let warning = status_frame(1, true, json!({"historyUnavailable":true,"empty":"start"}));
    assert!(view.apply(0, 1, Some(&warning)));
    let id = node(&ui, LABEL);
    let has_hint = |ui: &Ui| {
        ui.inspect().iter().any(|n| {
            matches!(
                n.text.as_str(),
                "Browsing history is temporarily unavailable." | "Enter a web address or search."
            )
        })
    };
    assert!(has_hint(&ui));
    send(&mut ui, id, 1, "edit", 0);
    assert_eq!(events.borrow().len(), 1);
    assert!(!view.apply(0, 1, Some(&warning)));
    assert!(!has_hint(&ui));
    assert!(view.apply(
        1,
        2,
        Some(&status_frame(2, false, json!({"historyUnavailable":true})))
    ));
    assert!(has_hint(&ui));
    assert!(!view.apply(
        1,
        3,
        Some(&status_frame(
            3,
            false,
            json!({"historyUnavailable":true,"empty":"start"})
        ))
    ));
    assert!(!has_hint(&ui));
    assert!(!ui
        .inspect()
        .iter()
        .any(|n| n.label == LABEL || n.label == "New Document"));
}

#[test]
fn split_guidance_tracks_the_current_editor_without_new_actions() {
    use aven_command_view::EditorPlatform::{Mac, Windows};
    use serde_json::json;
    let shown = |ui: &Ui, text: &str| ui.inspect().iter().any(|n| n.text == text);
    for (platform, hint, name) in [
        (Mac, "⌥↩ Add to Split", "Option Return: Add to Split View"),
        (
            Windows,
            "Alt+Enter  Add to Split",
            "Alt Enter: Add to Split View",
        ),
    ] {
        let mut ui = Ui::new("Commands", "space.aven.component", 640., 360.);
        let mut view = CommandEditor::mount_with_keys(
            &mut ui,
            SESSION,
            LABEL,
            String::new(),
            platform,
            |event| assert!(matches!(event.input, EditorInput::Edit(_))),
            |_| false,
        )
        .unwrap();
        ui.on_snapshot(|_| Ok(()));
        let split = |revision, kind: &str| {
            let mut data: serde_json::Value = serde_json::from_slice(&frame(revision)).unwrap();
            data["list"][0]["title"] = json!("Destination");
            data["list"][0]["hint"] = json!("Destination");
            data["status"] = json!({"historyUnavailable":true,"split":kind});
            serde_json::to_vec(&data).unwrap()
        };
        assert!(view.apply(0, 1, Some(&split(1, "ready"))));
        let input = node(&ui, LABEL);
        let result = node(&ui, "Destination");
        assert!(shown(&ui, hint));
        let id = ui.inspect().iter().find(|n| n.text == hint).unwrap().id;
        let mut commands = Commands::default();
        let mut names = Vec::new();
        // SAFETY: copy the standalone text labels before mutating this UI again.
        unsafe {
            assert_eq!(eidos_ui_updates(&mut ui, &mut commands), 1);
            for i in 0..commands.len {
                let cmd = &*commands.data.add(i);
                if cmd.id == id && cmd.op == 47 {
                    assert!(cmd.text.len > 0);
                    names.push(std::slice::from_raw_parts(cmd.text.data, cmd.text.len).to_vec());
                }
            }
        }
        assert_eq!(names, [name.as_bytes()]);
        let full = "Split View is full (4 pages). Remove a pane to add another.";
        let missing = "Open a page before creating a split.";
        assert!(view.apply(0, 2, Some(&split(2, "full"))));
        assert!(shown(&ui, full) && !shown(&ui, hint));
        assert!(!ui.inspect().iter().any(|n| n.id == id || n.label == name));
        assert!(view.apply(0, 3, Some(&split(3, "noPage"))));
        assert!(shown(&ui, missing) && !shown(&ui, full));
        assert!(shown(&ui, "Browsing history is temporarily unavailable."));
        assert_eq!(node(&ui, LABEL), input);
        assert_eq!(node(&ui, "Destination"), result);
        send(&mut ui, input, 1, "edit", 0);
        assert!(!view.apply(0, 4, Some(&split(4, "full"))));
        assert!(!shown(&ui, missing) && !shown(&ui, full));
        assert!(view.apply(1, 5, Some(&frame(5))));
        assert_eq!(node(&ui, LABEL), input);
        assert!(!shown(&ui, hint));
        assert!(!view.apply(1, 6, Some(&split(6, "other"))));
        assert!(!ui.inspect().iter().any(|n| n.label == LABEL));
    }
}
