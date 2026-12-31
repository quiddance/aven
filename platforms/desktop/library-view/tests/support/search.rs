use super::*;
use aven_library_view::{ArchiveSearch, SearchFrame};
const OPEN: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000031";
const OTHER: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000032";

const SECOND: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000021";
const THIRD: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000022";

#[derive(Default)]
struct Events {
    edits: RefCell<Vec<(u64, bool)>>,
    restores: RefCell<Vec<(u64, Vec<u8>)>>,
}

fn search(label: &str, focus: bool) -> (Ui, ArchiveSearch, Rc<Events>) {
    let mut ui = Ui::new("Library", "space.aven.component", 480., 600.);
    let events = Rc::new(Events::default());
    let edits = events.clone();
    let restores = events.clone();
    let view = ArchiveSearch::mount(
        &mut ui,
        OPEN,
        label,
        focus,
        move |generation, text, clear| {
            assert!(if clear {
                text.is_empty()
            } else {
                text == "東京"
            });
            edits.edits.borrow_mut().push((generation, clear));
            true
        },
        move |generation, intent| {
            restores
                .restores
                .borrow_mut()
                .push((generation, intent.wire()))
        },
    )
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, events)
}

fn deliver(view: &mut ArchiveSearch, generation: u64, session: &str, revision: u64) -> bool {
    deliver_for(view, OPEN, generation, session, revision)
}

fn deliver_for(
    view: &mut ArchiveSearch,
    opening: &str,
    generation: u64,
    session: &str,
    revision: u64,
) -> bool {
    let mut frame = fixture()["frame"].take();
    frame["session"] = json!(session);
    frame["revision"] = json!(revision);
    view.apply(
        SearchFrame {
            opening,
            generation,
            session,
            revision,
            body: Some(&serde_json::to_vec(&frame).unwrap()),
        },
        "No Matches",
        |_| "recent".into(),
    )
}

fn edit(ui: &mut Ui, id: u32, text: &str, phase: u8) {
    // SAFETY: the synthetic UI and input live through dispatch.
    unsafe {
        eidos_ui_event(
            ui,
            id,
            1,
            Bytes {
                data: text.as_ptr(),
                len: text.len(),
            },
            phase,
        );
    }
}

fn focus_requests(ui: &mut Ui) -> Vec<u32> {
    updates(ui, |cmd| {
        assert_ne!(cmd.op, 30);
        (cmd.op == 13).then_some(cmd.id)
    })
}

#[test]
fn retains_editor_revokes_rows_and_clears_with_focus() {
    for (label, focus) in [
        ("Search Archived Tabs…", false),
        ("Search Archived Tabs", true),
    ] {
        let (mut ui, mut view, events) = search(label, focus);
        assert!(deliver(&mut view, 0, SESSION, 1));
        let field = node(&ui, label);
        let old = node(&ui, FIRST);
        assert_eq!(
            focus_requests(&mut ui),
            focus.then_some(field).into_iter().collect::<Vec<_>>()
        );
        assert!(ui.inspect().iter().all(|n| n.text != "Clear Search"));
        edit(&mut ui, field, "東", 1);
        assert!(events.edits.borrow().is_empty());
        assert_eq!(node(&ui, FIRST), old);
        batch(|| {
            edit(&mut ui, field, "東京", 2);
            click(&mut ui, old);
            assert!(!deliver(&mut view, 0, SESSION, 2));
        });
        assert!(events.restores.borrow().is_empty());
        assert!(ui.inspect().iter().all(|n| n.label != FIRST));
        assert!(deliver(&mut view, 1, SECOND, 1));
        assert!(deliver(&mut view, 1, SECOND, 2));
        assert!(!deliver(&mut view, 1, SECOND, 1));
        assert!(!deliver(&mut view, 0, SESSION, 3));
        assert_eq!(node(&ui, label), field);
        assert!(focus_requests(&mut ui).is_empty());
        let current = node(&ui, FIRST);
        assert_ne!(current, old);
        click(&mut ui, current);
        click(&mut ui, current);
        assert_eq!(
            events.restores.take(),
            [(
                1,
                format!("1|{SECOND}|2|AAAAAAAA-BBBB-CCCC-DDDD-000000000004").into_bytes()
            )]
        );
        let clear = ui
            .inspect()
            .iter()
            .find(|n| n.text == "Clear Search")
            .unwrap()
            .id;
        click(&mut ui, clear);
        click(&mut ui, clear);
        assert_eq!(events.edits.take(), [(1, false), (2, true)]);
        assert_eq!(focus_requests(&mut ui), [field]);
        assert!(ui
            .inspect()
            .iter()
            .all(|n| n.text != "Clear Search" && n.label != FIRST));
        assert!(deliver(&mut view, 2, THIRD, 1));
        assert_eq!(node(&ui, label), field);
        assert!(ui
            .inspect()
            .iter()
            .any(|n| n.id == field && n.text.is_empty()));
    }
}

#[test]
fn missing_future_malformed_and_reused_sessions_fail_closed() {
    for case in 0..6 {
        let (mut ui, mut view, events) = search("Search", true);
        assert!(deliver(&mut view, 0, SESSION, 1));
        let field = node(&ui, "Search");
        edit(&mut ui, field, "東京", 0);
        let accepted = match case {
            0 => deliver(&mut view, 1, SESSION, 1),
            1 => deliver(&mut view, 1, SECOND, 2),
            2 => deliver(&mut view, 2, SECOND, 1),
            3 => view.apply(
                SearchFrame {
                    opening: OPEN,
                    generation: 1,
                    session: SECOND,
                    revision: 1,
                    body: Some(b"{}"),
                },
                "None",
                |_| String::new(),
            ),
            4 => {
                assert!(deliver(&mut view, 1, SECOND, 1));
                view.apply(
                    SearchFrame {
                        opening: OPEN,
                        generation: 0,
                        session: SESSION,
                        revision: 2,
                        body: None,
                    },
                    "None",
                    |_| String::new(),
                )
            }
            _ => {
                assert!(deliver(&mut view, 1, SECOND, 1));
                deliver(&mut view, 1, THIRD, 2)
            }
        };
        assert!(!accepted);
        assert!(!deliver(&mut view, 1, SECOND, 1));
        assert!(ui
            .inspect()
            .iter()
            .all(|n| n.label != "Search" && n.label != FIRST));
        edit(&mut ui, field, "late", 0);
        assert_eq!(events.edits.take(), [(1, false)]);
    }
}

#[test]
fn refused_edit_and_reentrant_denial_retire_before_clear_effects() {
    for (attempt_clear, deny_during_admission) in [(false, false), (true, false), (true, true)] {
        let mut ui = Ui::new("Library", "space.aven.component", 480., 600.);
        let holder = Rc::new(RefCell::new(None::<ArchiveSearch>));
        let owner = Rc::downgrade(&holder);
        let view = ArchiveSearch::mount(
            &mut ui,
            OPEN,
            "Search",
            false,
            move |generation, text, clear| {
                if !clear {
                    assert_eq!(generation, 1);
                    return attempt_clear;
                }
                assert_eq!(generation, 2);
                assert!(text.is_empty());
                let owner = owner.upgrade().unwrap();
                let mut current = owner.borrow_mut();
                let search = current.as_mut().unwrap();
                assert!(!deliver(search, 2, THIRD, 1));
                if deny_during_admission {
                    assert!(!search.apply(
                        SearchFrame {
                            opening: OPEN,
                            generation: 1,
                            session: SECOND,
                            revision: 2,
                            body: None
                        },
                        "None",
                        |_| String::new()
                    ));
                }
                deny_during_admission
            },
            |_, _| panic!("unexpected restore"),
        )
        .unwrap();
        ui.on_snapshot(|_| Ok(()));
        holder.replace(Some(view));
        let apply = |generation, session| {
            deliver(
                holder.borrow_mut().as_mut().unwrap(),
                generation,
                session,
                1,
            )
        };
        assert!(apply(0, SESSION));
        let id = node(&ui, "Search");
        edit(&mut ui, id, "東京", 0);
        if attempt_clear {
            assert!(apply(1, SECOND));
            let clear = ui
                .inspect()
                .iter()
                .find(|n| n.text == "Clear Search")
                .unwrap()
                .id;
            assert!(focus_requests(&mut ui).is_empty());
            click(&mut ui, clear);
            assert!(
                updates(&mut ui, |cmd| (cmd.id == id && matches!(cmd.op, 2 | 13))
                    .then_some(cmd.op))
                .is_empty()
            );
        }
        assert!(!apply(2, THIRD));
        assert!(ui
            .inspect()
            .iter()
            .all(|n| n.label != "Search" && n.label != FIRST));
    }
}

#[test]
fn concurrent_openings_ignore_foreign_first_results_and_denials() {
    let mut left = Ui::new("Library", "space.aven.component", 480., 600.);
    let mut right = Ui::new("Library", "space.aven.component", 480., 600.);
    let mount = |ui: &mut Ui, opening: &str| {
        ArchiveSearch::mount(
            ui,
            opening,
            "Search",
            false,
            |_, _, _| true,
            |_, _| panic!("unexpected restore"),
        )
    };
    assert!(mount(&mut left, "invalid").is_none());
    let mut a = mount(&mut left, OPEN).unwrap();
    let mut b = mount(&mut right, OTHER).unwrap();
    left.on_snapshot(|_| Ok(()));
    right.on_snapshot(|_| Ok(()));
    for (generation, session) in [(0, SESSION), (1, SECOND)] {
        for (ui, view, own, peer) in [
            (&mut left, &mut a, OPEN, OTHER),
            (&mut right, &mut b, OTHER, OPEN),
        ] {
            if generation == 1 {
                let field = node(ui, "Search");
                edit(ui, field, "東京", 0);
            }
            assert!(!deliver_for(view, peer, generation, session, 1));
            assert!(ui.inspect().iter().all(|n| n.label != FIRST));
            assert!(deliver_for(view, own, generation, session, 1));
            let row = node(ui, FIRST);
            assert!(!view.apply(
                SearchFrame {
                    opening: peer,
                    generation,
                    session,
                    revision: 2,
                    body: None
                },
                "None",
                |_| String::new()
            ));
            assert_eq!(node(ui, FIRST), row);
        }
    }
}
