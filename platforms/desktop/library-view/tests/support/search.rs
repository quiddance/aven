use super::*;
use aven_library_view::{ArchiveSearch, RailLayout, SearchFrame, SearchIssue};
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
                matches!(text.as_str(), "東京" | "東")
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

const TOO_LONG: &str = "Search Archived Tabs is too long.";

fn issue(view: &mut ArchiveSearch, revision: u64, rows: Value, restoring: bool) -> bool {
    let body = json!({"version":1, "session":SECOND, "revision":revision,
        "rows":rows, "restoring":restoring});
    view.apply_with_issue(
        SearchFrame {
            opening: OPEN,
            generation: 1,
            session: SECOND,
            revision,
            body: Some(&serde_json::to_vec(&body).unwrap()),
        },
        "No Matches",
        |_| panic!("status must never format a row"),
        Some(SearchIssue::QueryTooLong),
    )
}

#[test]
fn owner_issue_preserves_query_until_typing_or_clear_and_ignores_stale_frames() {
    for clear in [false, true] {
        let label = "Search Archived Tabs";
        let (mut ui, mut view, events) = search(label, false);
        assert!(deliver(&mut view, 0, SESSION, 1));
        let field = node(&ui, label);
        let old = node(&ui, FIRST);
        edit(&mut ui, field, "東京", 0);
        assert!(issue(&mut view, 1, json!([]), false));
        assert!(!deliver(&mut view, 0, SESSION, 2));
        assert!(!deliver(&mut view, 1, SECOND, 1));
        click(&mut ui, old);
        assert!(events.restores.borrow().is_empty());
        let nodes = ui.inspect();
        assert!(nodes.iter().any(|n| n.id == field && n.text == "東京"));
        assert!(nodes
            .iter()
            .all(|n| n.text != "No Matches" && !n.label.starts_with("Restore ")));
        let status = nodes.iter().find(|n| n.text == TOO_LONG).unwrap().id;
        let live = updates(&mut ui, |cmd| {
            assert_ne!(cmd.op, 13);
            (cmd.op == 66).then_some(cmd.id)
        });
        if cfg!(target_os = "windows") {
            assert_eq!(live, [status]);
        }
        if clear {
            let button = nodes.iter().find(|n| n.text == "Clear Search").unwrap().id;
            click(&mut ui, button);
            assert_eq!(focus_requests(&mut ui), [field]);
        } else {
            edit(&mut ui, field, "東", 0);
            assert!(focus_requests(&mut ui).is_empty());
        }
        assert_eq!(events.edits.take(), [(1, false), (2, clear)]);
        assert!(ui.inspect().iter().all(|n| n.text != TOO_LONG));
        assert!(deliver(&mut view, 2, THIRD, 1));
        assert!(!issue(&mut view, 2, json!([]), false));
        assert_eq!(node(&ui, label), field);
        assert!(ui.inspect().iter().all(|n| n.text != TOO_LONG));
        let current = node(&ui, FIRST);
        click(&mut ui, current);
        assert_eq!(events.restores.borrow()[0].0, 2);
    }
}

#[test]
fn owner_issue_rejects_rows_and_restoring_even_after_a_valid_status() {
    for (rows, restoring) in [
        (fixture()["frame"]["rows"].take(), false),
        (json!([]), true),
    ] {
        let (mut ui, mut view, _) = search("Search", false);
        assert!(deliver(&mut view, 0, SESSION, 1));
        let field = node(&ui, "Search");
        edit(&mut ui, field, "東京", 0);
        assert!(issue(&mut view, 1, json!([]), false));
        assert!(!issue(&mut view, 2, rows, restoring));
        assert!(ui
            .inspect()
            .iter()
            .all(|n| n.id != field && n.text != TOO_LONG && n.label != FIRST));
        assert!(!deliver(&mut view, 1, SECOND, 3));
    }
}

#[test]
fn seeded_header_commits_once_and_rejects_stale_clear() {
    use aven_library_view::LibraryField;
    let mut ui = Ui::new("Library", "space.aven.component", 480., 600.);
    let events = Rc::new(RefCell::new(Vec::new()));
    let output = events.clone();
    let field = LibraryField::mount(
        &mut ui,
        OPEN,
        "Downloads",
        "seed",
        true,
        move |r, text, clear| {
            assert_eq!(text, if clear { "" } else { "東京" });
            output.borrow_mut().push((r, clear));
            true
        },
    )
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    let input = node(&ui, "Downloads");
    assert_eq!(focus_requests(&mut ui), [input]);
    assert!(ui
        .inspect()
        .iter()
        .any(|n| n.id == input && n.text == "seed"));
    let clear = node(&ui, "Clear Search");
    assert!(ui.inspect().iter().all(|n| n.text != "Clear Search"));
    edit(&mut ui, input, "東", 1);
    assert!(events.borrow().is_empty());
    edit(&mut ui, input, "東京", 2);
    click(&mut ui, clear);
    assert_eq!(focus_requests(&mut ui), [input]);
    assert!(ui
        .inspect()
        .iter()
        .any(|n| n.id == input && n.text.is_empty()));
    edit(&mut ui, input, "東京", 0);
    let next = node(&ui, "Clear Search");
    assert_ne!(clear, next);
    click(&mut ui, clear);
    batch(|| {
        field.retire();
        click(&mut ui, next);
        edit(&mut ui, input, "東京", 0);
    });
    assert_eq!(field.generation(), None);
    assert_eq!(events.take(), [(1, false), (2, true), (3, false)]);
}

#[test]
fn header_refusal_and_reopening_isolate_controls() {
    use aven_library_view::LibraryField;
    let mut ui = Ui::new("Library", "space.aven.component", 480., 600.);
    assert!(LibraryField::mount(&mut ui, "bad", "Search", "", true, |_, _, _| true).is_none());
    let old = LibraryField::mount(&mut ui, OPEN, "Search", "old", false, |_, _, _| false).unwrap();
    ui.on_snapshot(|_| Ok(()));
    let input = node(&ui, "Search");
    let clear = node(&ui, "Clear Search");
    click(&mut ui, clear);
    assert_eq!(old.generation(), None);
    assert!(focus_requests(&mut ui).is_empty());
    let new = LibraryField::mount(&mut ui, OTHER, "Search", "", false, |_, _, _| {
        panic!("foreign event")
    })
    .unwrap();
    assert_ne!(input, node(&ui, "Search"));
    click(&mut ui, clear);
    edit(&mut ui, input, "old", 0);
    assert_eq!(new.generation(), Some(0));
}

#[test]
fn composed_archive_header_revokes_rows_on_clear() {
    let mut ui = Ui::new("Library", "space.aven.component", 480., 600.);
    let mut view = ArchiveSearch::mount_header(
        &mut ui,
        OPEN,
        "Search",
        RailLayout::Windows,
        false,
        |_, _, _| true,
        |_, _| panic!("stale restore"),
    )
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    assert!(deliver(&mut view, 0, SESSION, 1));
    let input = node(&ui, "Search");
    edit(&mut ui, input, "東京", 0);
    assert!(deliver(&mut view, 1, SECOND, 1));
    let clear = node(&ui, "Clear Search");
    let row = node(&ui, FIRST);
    batch(|| {
        click(&mut ui, clear);
        click(&mut ui, row);
    });
    assert!(deliver(&mut view, 2, THIRD, 1));
    assert_eq!(node(&ui, "Search"), input);
}

fn empty_header(
    view: &mut ArchiveSearch,
    generation: u64,
    session: &str,
    revision: u64,
    restoring: bool,
    copy: &str,
) -> bool {
    let body = json!({
        "version": 1, "session": session, "revision": revision,
        "restoring": restoring, "rows": []
    });
    view.apply(
        SearchFrame {
            opening: OPEN,
            generation,
            session,
            revision,
            body: Some(&serde_json::to_vec(&body).unwrap()),
        },
        copy,
        |_| panic!("empty archive formatted a row"),
    )
}

#[test]
fn archive_messages_follow_the_admitted_query_without_replacing_the_editor() {
    for layout in [RailLayout::Mac, RailLayout::MacCompact, RailLayout::Windows] {
        let mac = layout != RailLayout::Windows;
        let mut ui = Ui::new("Library", "space.aven.component", 480., 600.);
        let mut view = ArchiveSearch::mount_header(
            &mut ui,
            OPEN,
            "Search",
            layout,
            false,
            |_, _, _| true,
            |_, _| panic!("stale restore"),
        )
        .unwrap();
        ui.on_snapshot(|_| Ok(()));
        let icon = if mac {
            "required:archivebox"
        } else {
            "\u{E7B8}"
        };
        let title = "No Archived Tabs";
        let detail = if mac {
            "Closed tabs appear here. Click one to restore it."
        } else {
            "Closed tabs appear here. Select one to restore it."
        };
        let verify = |ui: &Ui, expected: &[&str]| {
            let nodes = ui.inspect();
            for text in [
                title,
                detail,
                "No Matches",
                "Try another search.",
                TOO_LONG,
                "Loading…",
                icon,
            ] {
                if mac && text == icon && !cfg!(target_vendor = "apple") {
                    continue;
                }
                assert_eq!(
                    nodes.iter().filter(|n| n.text == text).count(),
                    usize::from(expected.contains(&text)),
                    "{layout:?} {text}"
                );
            }
        };
        assert!(empty_header(&mut view, 0, SESSION, 1, false, title));
        verify(&ui, &[title, detail, icon]);
        let editor = node(&ui, "Search");
        assert!(deliver(&mut view, 0, SESSION, 2));
        verify(&ui, &[]);
        let old = node(&ui, FIRST);
        edit(&mut ui, editor, "東京", 0);
        click(&mut ui, old);
        verify(&ui, &[]);
        assert!(!empty_header(&mut view, 0, SESSION, 3, false, title));
        verify(&ui, &[]);
        assert!(empty_header(&mut view, 1, SECOND, 1, false, "No Matches"));
        if mac {
            verify(&ui, &[title, detail, icon]);
        } else {
            verify(&ui, &["No Matches", "Try another search.", icon]);
        }
        assert!(issue(&mut view, 2, json!([]), false));
        verify(&ui, &[TOO_LONG]);
        assert!(!empty_header(&mut view, 1, SECOND, 1, false, "No Matches"));
        verify(&ui, &[TOO_LONG]);
        assert!(empty_header(&mut view, 1, SECOND, 3, true, title));
        verify(&ui, &[]);
        assert!(empty_header(&mut view, 1, SECOND, 4, false, "Loading…"));
        verify(&ui, &["Loading…"]);
        assert_eq!(node(&ui, "Search"), editor);
        let clear = node(&ui, "Clear Search");
        click(&mut ui, clear);
        verify(&ui, &[]);
        assert!(empty_header(&mut view, 2, THIRD, 1, false, title));
        verify(&ui, &[title, detail, icon]);
        assert_eq!(node(&ui, "Search"), editor);
        assert!(!view.apply(
            SearchFrame {
                opening: OPEN,
                generation: 2,
                session: THIRD,
                revision: 2,
                body: None,
            },
            title,
            |_| unreachable!(),
        ));
        assert!(!empty_header(&mut view, 2, THIRD, 3, false, title));
        verify(&ui, &[]);
        assert!(ui.inspect().iter().all(|n| n.id != editor));
    }
}
