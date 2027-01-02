use aven_desktop_view::{DesktopView, FindScope, Intent, Snapshot};
use aven_find_ui::{FindIntent, FindSnapshot};
use aven_sidebar_view::Action;
use eidos::{eidos_ui_event, Bytes, Ui};
use std::{cell::RefCell, rc::Rc};

const DATA: &str = include_str!("../../sidebar-ui/tests/fixtures/sidebar-v1.json");
const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000000";
const SECOND: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000023";
const SPACE: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const TOKEN: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000042";

fn frame<'a>(window: &str, data: &'a str) -> Snapshot<'a> {
    Snapshot {
        space: SPACE,
        sidebar_token: TOKEN,
        sidebar: data.as_bytes(),
        commands: None,
        find: Some((
            FindScope {
                window: window.into(),
                space: SPACE.into(),
                document: 1,
                presentation: 1,
            },
            FindSnapshot {
                shown: true,
                select_all: false,
                count: "1 of 2".into(),
                spoken_count: "Match 1 of 2".into(),
                previous: true,
                next: true,
                close: true,
                help: Default::default(),
                accelerator: Default::default(),
                outer_width: Some(360.),
                replace_query: None,
            },
        )),
    }
}

fn mount(window: &str) -> (Ui, DesktopView, Rc<RefCell<Vec<Intent>>>) {
    let mut ui = Ui::new("Desktop", "space.aven.component", 900., 720.);
    let events = Rc::new(RefCell::new(Vec::new()));
    let output = events.clone();
    let view = DesktopView::mount(&mut ui, window.into(), move |intent| {
        output.borrow_mut().push(intent);
        true
    });
    ui.on_snapshot(|_| Ok(()));
    (ui, view, events)
}

fn node(ui: &Ui, label: &str) -> eidos::NodeSnapshot {
    ui.inspect().into_iter().find(|n| n.label == label).unwrap()
}

fn event(ui: &mut Ui, id: u32, kind: u32, text: &str) -> i32 {
    let payload = Bytes {
        data: text.as_ptr(),
        len: text.len(),
    };
    // SAFETY: the UI and UTF-8 payload remain live for this synchronous dispatch.
    unsafe { eidos_ui_event(ui, id, kind, payload, 0) }
}

#[test]
fn two_roots_keep_edits_selection_and_actions_separate() {
    let (mut a, mut first, events) = mount(WINDOW);
    let (mut b, mut second, other) = mount(SECOND);
    let data = DATA.replace(WINDOW, SECOND);
    assert!(first.apply(WINDOW, 1, Some(frame(WINDOW, DATA))));
    assert!(second.apply(SECOND, 1, Some(frame(SECOND, &data))));
    let query = node(&a, "Find in page").id;
    let pane = node(&a, "Split View, Left, In tab selection").id;
    let query_b = node(&b, "Find in page").id;
    assert_eq!(event(&mut a, query, 1, "東京"), 1);
    assert_eq!(event(&mut b, query_b, 1, "Other"), 1);
    let mut update = frame(WINDOW, DATA);
    update.sidebar_token = SECOND;
    update.find.as_mut().unwrap().1.count = "2 of 2".into();
    assert!(first.apply(WINDOW, 2, Some(update)));
    assert!(a.inspect().iter().any(|n| n.text == "2 of 2"));
    assert_eq!(node(&a, "Find in page").id, query);
    assert_eq!(node(&a, "Find in page").text, "東京");
    assert_eq!(node(&a, "Split View, Left, In tab selection").id, pane);
    assert_eq!(event(&mut a, pane, 0, ""), 1);
    let next = node(&a, "Find Next").id;
    assert_eq!(event(&mut a, next, 0, ""), 1);
    assert!(matches!(&events.borrow()[..], [
        Intent::Find(scope, FindIntent::Edit(q)), Intent::Sidebar(action), Intent::Find(next, FindIntent::Next)
    ] if scope.window == WINDOW && scope.space == SPACE && scope == next && q == "東京" && action.window == WINDOW
        && matches!(&action.action, Action::ActivatePane {tab,..} if tab.ends_with("008"))));
    assert!(first.apply(WINDOW, 3, None));
    assert_eq!(node(&b, "Find in page").text, "Other");
    assert!(
        matches!(&other.borrow()[..], [Intent::Find(scope, FindIntent::Edit(q))] if scope.window == SECOND && q == "Other")
    );
}

#[test]
fn lock_regrant_bad_data_and_drop_retire_both_surfaces() {
    let (mut ui, mut view, events) = mount(WINDOW);
    assert!(view.apply(WINDOW, 1, Some(frame(WINDOW, DATA))));
    let query = node(&ui, "Find in page").id;
    let tab = node(&ui, "Regular").id;
    assert_eq!(event(&mut ui, query, 1, "secret"), 1);
    events.borrow_mut().clear();
    assert!(!view.apply(SECOND, 9, None));
    assert_eq!(node(&ui, "Find in page").text, "secret");
    assert!(view.apply(WINDOW, 3, None));
    assert!(!view.apply(WINDOW, 2, Some(frame(WINDOW, DATA))));
    assert!(!view.apply(WINDOW, 3, Some(frame(WINDOW, DATA))));
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.text.is_empty() && n.label.is_empty()));
    assert!(view.apply(WINDOW, 4, Some(frame(WINDOW, DATA))));
    assert_ne!(query, node(&ui, "Find in page").id);
    assert_eq!(node(&ui, "Find in page").text, "");
    event(&mut ui, query, 1, "late");
    event(&mut ui, tab, 0, "");
    assert!(events.borrow().is_empty());
    assert_eq!(node(&ui, "Find in page").text, "");
    let mut bad = frame(WINDOW, DATA);
    bad.find.as_mut().unwrap().1.count = "bad\0text".into();
    assert!(!view.apply(WINDOW, 5, Some(bad)));
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.text.is_empty() && n.label.is_empty()));
    assert!(view.apply(WINDOW, 6, Some(frame(WINDOW, DATA))));
    assert!(!view.apply(WINDOW, 7, Some(frame(WINDOW, "{}"))));
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.text.is_empty() && n.label.is_empty()));
    assert!(view.apply(WINDOW, 8, Some(frame(WINDOW, DATA))));
    drop(view);
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.text.is_empty() && n.label.is_empty()));
}

#[test]
fn document_presentation_space_and_close_each_retire_the_field() {
    let (mut ui, mut view, _) = mount(WINDOW);
    assert!(view.apply(WINDOW, 1, Some(frame(WINDOW, DATA))));
    let changed = DATA.replace(SPACE, SECOND);
    for revision in 2..=4 {
        let old = node(&ui, "Find in page").id;
        assert_eq!(event(&mut ui, old, 1, "private"), 1);
        let mut new = frame(WINDOW, if revision == 4 { &changed } else { DATA });
        let scope = &mut new.find.as_mut().unwrap().0;
        scope.document = 2;
        if revision >= 3 {
            scope.presentation = 2;
        }
        if revision == 4 {
            new.space = SECOND;
            scope.space = SECOND.into();
        }
        assert!(view.apply(WINDOW, revision, Some(new)));
        let field = node(&ui, "Find in page");
        assert_ne!(field.id, old);
        assert_eq!(field.text, "");
    }
    let mut closed = frame(WINDOW, DATA);
    closed.find = None;
    assert!(view.apply(WINDOW, 5, Some(closed)));
    assert!(ui.inspect().iter().all(|n| n.label != "Find in page"));
    assert_ne!(node(&ui, "Regular").id, 0);
    assert!(!view.apply(WINDOW, 6, Some(frame(SECOND, DATA))));
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.text.is_empty() && n.label.is_empty()));
}

#[test]
fn deferred_mount_seeds_a_new_editor_without_reviving_old_edits() {
    let (mut ui, mut view, events) = mount(WINDOW);
    assert!(view.apply(WINDOW, 1, Some(frame(WINDOW, DATA))));
    let query = node(&ui, "Find in page").id;
    eidos::batch(|| {
        assert!(view.apply(WINDOW, 2, None));
        event(&mut ui, query, 1, "late");
        let mut initial = frame(WINDOW, DATA);
        initial.find.as_mut().unwrap().1.replace_query = Some("seed".into());
        assert!(view.apply(WINDOW, 3, Some(initial)));
        assert!(view.apply(WINDOW, 4, Some(frame(WINDOW, DATA))));
    });
    assert!(events.borrow().is_empty());
    assert_ne!(node(&ui, "Find in page").id, query);
    assert_eq!(node(&ui, "Find in page").text, "seed");
    let mut fresh = frame(WINDOW, DATA);
    fresh.find.as_mut().unwrap().1.replace_query = Some("new".into());
    assert!(view.apply(WINDOW, 5, Some(fresh)));
    assert!(!view.apply(WINDOW, 3, Some(frame(WINDOW, DATA))));
    assert_eq!(node(&ui, "Find in page").text, "new");
    let mut mixed = frame(WINDOW, DATA);
    mixed.find.as_mut().unwrap().0.space = SECOND.into();
    assert!(!view.apply(WINDOW, 6, Some(mixed)));
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.text.is_empty() && n.label.is_empty()));
}

const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000081";

fn opened(session: &str) -> Snapshot<'static> {
    let mut snapshot = frame(WINDOW, DATA);
    snapshot.commands = Some(aven_desktop_view::CommandScope {
        window: WINDOW.into(),
        space: SPACE.into(),
        session: session.into(),
    });
    snapshot
}

fn commands(session: &str, revision: u64) -> Vec<u8> {
    let mut frames: Vec<serde_json::Value> = serde_json::from_str(include_str!(
        "../../command-ui/tests/fixtures/command-v1.json"
    ))
    .unwrap();
    frames[0]["session"] = session.into();
    frames[0]["revision"] = revision.into();
    serde_json::to_vec(&frames[0]).unwrap()
}

#[test]
fn simultaneous_actions_and_independent_refreshes_retain_their_owners() {
    let (mut ui, mut view, events) = mount(WINDOW);
    assert!(view.apply(WINDOW, 1, Some(opened(SESSION))));
    let route = view.command_route().unwrap();
    assert!(view.apply_commands(&route, 1, Some(&commands(SESSION, 1))));
    let query = node(&ui, "Find in page").id;
    let tab = node(&ui, "Regular").id;
    let row = node(&ui, "New Document").id;
    let site = node(&ui, "東京, https://example.test/news, Frequent site").id;
    assert_eq!(event(&mut ui, query, 1, "日本語"), 1);
    for id in [tab, row, site] {
        assert_eq!(event(&mut ui, id, 0, ""), 1);
    }
    let received = events.borrow();
    let [Intent::Find(_, FindIntent::Edit(_)), Intent::Sidebar(_), Intent::Command(result), Intent::Command(frequent)] =
        &received[..]
    else {
        panic!("expected all three components")
    };
    let mut expected = include_str!("fixtures/command-selection-v1.jsonl").lines();
    for action in [result, frequent] {
        assert_eq!(
            view.command_selection(action).unwrap(),
            expected.next().unwrap().as_bytes()
        );
    }
    assert!(expected.next().is_none());
    assert_eq!(result.scope().window, WINDOW);
    assert_eq!(result.scope().space, SPACE);
    assert_eq!(result.intent().session.as_ref(), SESSION);
    assert!(matches!(
        result.intent().action,
        aven_command_view::Action::Result(_)
    ));
    assert!(matches!(
        frequent.intent().action,
        aven_command_view::Action::Frequent(_)
    ));
    let mut update = opened(SESSION);
    update.find.as_mut().unwrap().1.count = "2 of 2".into();
    update.sidebar_token = SECOND;
    assert!(view.apply(WINDOW, 2, Some(update)));
    assert!(view.is_current_command(result) && view.is_current_command(frequent));
    assert!(view.apply_commands(&route, 2, Some(&commands(SESSION, 2))));
    assert!(!view.is_current_command(result) && !view.is_current_command(frequent));
    assert!(view.command_selection(result).is_none());
    assert!(view.command_selection(frequent).is_none());
    assert_eq!(node(&ui, "New Document").id, row);
    assert!(!view.apply_commands(&route, 1, Some(&commands(SESSION, 1))));
    assert!(ui.inspect().iter().all(|n| n.label != "New Document"));
    assert_eq!(node(&ui, "Find in page").id, query);
    assert_eq!(node(&ui, "Find in page").text, "日本語");
    assert_eq!(node(&ui, "Regular").id, tab);
}

#[test]
fn close_reopen_replacement_and_window_loss_retire_command_routes() {
    let (mut ui, mut view, events) = mount(WINDOW);
    assert!(view.apply(WINDOW, 1, Some(opened(SESSION))));
    let old = view.command_route().unwrap();
    let bytes = commands(SESSION, 1);
    assert!(view.apply_commands(&old, 1, Some(&bytes)));
    let row = node(&ui, "New Document").id;
    assert_eq!(event(&mut ui, row, 0, ""), 1);
    let Some(Intent::Command(click)) = events.borrow_mut().pop() else {
        panic!("missing click")
    };
    assert!(view.is_current_command(&click));
    assert!(view.apply(WINDOW, 2, Some(frame(WINDOW, DATA))));
    assert!(view.command_route().is_none());
    assert!(!view.is_current_command(&click));
    assert!(view.apply(WINDOW, 3, Some(opened(SESSION))));
    let next = view.command_route().unwrap();
    assert!(next != old);
    assert!(view.apply_commands(&next, 1, Some(&bytes)));
    assert!(!view.is_current_command(&click));
    assert!(view.command_selection(&click).is_none());
    assert!(!view.apply_commands(&old, 2, None));
    assert_ne!(node(&ui, "New Document").id, row);
    assert_eq!(event(&mut ui, row, 0, ""), 0);
    assert!(view.apply(WINDOW, 4, Some(opened(SECOND))));
    assert!(!view.apply_commands(&next, 2, Some(&commands(SESSION, 2))));
    let last = view.command_route().unwrap();
    assert!(view.apply_commands(&last, 1, Some(&commands(SECOND, 1))));
    let current = node(&ui, "New Document").id;
    eidos::batch(|| {
        assert!(view.apply(WINDOW, 5, None));
        let _ = event(&mut ui, current, 0, "");
        assert!(!view.apply_commands(&last, 2, Some(&commands(SECOND, 2))));
    });
    assert!(events.borrow().is_empty());
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.label.is_empty() && n.text.is_empty()));
}

#[test]
fn foreign_or_deferred_mount_cannot_redeliver_a_command() {
    let (mut ui, mut view, events) = mount(WINDOW);
    assert!(view.apply(WINDOW, 1, Some(opened(SESSION))));
    let route = view.command_route().unwrap();
    let (mut other_ui, mut other, _) = mount(WINDOW);
    assert!(other.apply(WINDOW, 1, Some(opened(SESSION))));
    let bytes = commands(SESSION, 1);
    assert!(!other.apply_commands(&route, 1, Some(&bytes)));
    assert!(other_ui.inspect().iter().all(|n| n.label != "New Document"));
    assert!(view.apply_commands(&route, 1, Some(&bytes)));
    let old = node(&ui, "New Document").id;
    eidos::batch(|| {
        assert!(view.apply_commands(&route, 2, Some(&commands(SESSION, 2))));
        let _ = event(&mut ui, old, 0, "");
        assert!(view.apply(WINDOW, 2, Some(opened(SECOND))));
        let next = view.command_route().unwrap();
        assert!(view.apply_commands(&next, 1, Some(&commands(SECOND, 1))));
        let _ = event(&mut ui, old, 0, "");
    });
    assert!(view.command_route().unwrap() != route);
    assert!(events.borrow().is_empty());
    assert_ne!(node(&ui, "New Document").id, old);
    let mut bad = opened(SESSION);
    bad.commands.as_mut().unwrap().space = SECOND.into();
    assert!(!view.apply(WINDOW, 3, Some(bad)));
    let other_route = other.command_route().unwrap();
    assert!(other.apply_commands(&other_route, 1, Some(&bytes)));
    let active = node(&other_ui, "New Document").id;
    drop(other);
    assert_eq!(event(&mut other_ui, active, 0, ""), 0);
}

#[test]
fn host_snapshot_constructs_both_subtrees_before_return_and_releases_callbacks() {
    let mut ui = Ui::new("Desktop", "space.aven.component", 900., 720.);
    let events = Rc::new(RefCell::new(Vec::new()));
    let output = events.clone();
    let view = Rc::new(RefCell::new(DesktopView::mount(
        &mut ui,
        WINDOW.into(),
        move |intent| {
            output.borrow_mut().push(intent);
            true
        },
    )));
    let weak = Rc::downgrade(&view);
    // The desktop frame is typed owner state. Only actual v1 command bytes cross the ABI.
    let pending = Rc::new(RefCell::new(None::<(u64, Snapshot<'static>, u64)>));
    let input = pending.clone();
    ui.on_snapshot(move |bytes| {
        let owner = weak.upgrade().ok_or("retired")?;
        let mut desktop = owner.borrow_mut();
        let (revision, frame, command_revision) = input.take().ok_or("missing frame")?;
        if !desktop.apply(WINDOW, revision, Some(frame)) {
            return Err("invalid frame".into());
        }
        let route = desktop.command_route().ok_or("missing opening")?;
        if !desktop.apply_commands(&route, command_revision, Some(bytes)) {
            return Err("invalid commands".into());
        }
        Ok(())
    });
    let deliver = |ui: &mut Ui, revision, frame: Snapshot<'static>, command_revision| {
        let bytes = commands(&frame.commands.as_ref().unwrap().session, command_revision);
        pending.replace(Some((revision, frame, command_revision)));
        // SAFETY: the owned UI and synthetic input remain live during synchronous delivery.
        unsafe {
            eidos::eidos_ui_snapshot(
                ui,
                Bytes {
                    data: bytes.as_ptr(),
                    len: bytes.len(),
                },
            )
        }
    };
    let mut initial = opened(SESSION);
    initial.find.as_mut().unwrap().1.replace_query = Some("seed".into());
    assert_eq!(deliver(&mut ui, 1, initial, 1), 1);
    let field = node(&ui, "Find in page");
    assert_eq!(field.text, "seed");
    let row = node(&ui, "New Document").id;
    let site = node(&ui, "東京, https://example.test/news, Frequent site").id;
    let tab = node(&ui, "Regular").id;
    assert_eq!(event(&mut ui, row, 0, ""), 1);
    let Some(Intent::Command(click)) = events.borrow_mut().pop() else {
        panic!("missing command")
    };
    assert!(view.borrow().is_current_command(&click));
    let mut update = opened(SESSION);
    update.find.as_mut().unwrap().1.count = "2 of 2".into();
    assert_eq!(deliver(&mut ui, 2, update, 2), 1);
    assert_eq!(node(&ui, "Find in page").id, field.id);
    assert_eq!(node(&ui, "Find in page").text, "seed");
    assert!(ui.inspect().iter().any(|n| n.text == "2 of 2"));
    assert_eq!(node(&ui, "New Document").id, row);
    assert!(!view.borrow().is_current_command(&click));
    let mut replacement = opened(SECOND);
    replacement.find.as_mut().unwrap().0.document = 2;
    assert_eq!(deliver(&mut ui, 3, replacement, 1), 1);
    let new_field = node(&ui, "Find in page");
    assert_ne!(new_field.id, field.id);
    assert_eq!(new_field.text, "");
    let new_row = node(&ui, "New Document").id;
    assert_ne!(new_row, row);
    for id in [row, site] {
        assert_eq!(event(&mut ui, id, 0, ""), 0);
    }
    assert_eq!(event(&mut ui, field.id, 1, "late"), 0);
    drop(view);
    assert_eq!(Rc::strong_count(&events), 1);
    for id in [new_row, tab] {
        assert_eq!(event(&mut ui, id, 0, ""), 0);
    }
    assert_eq!(event(&mut ui, new_field.id, 1, "late"), 0);
    assert!(events.borrow().is_empty());
}

#[test]
fn invalid_seed_revokes_even_an_unconstructed_mount() {
    let (ui, mut view, events) = mount(WINDOW);
    eidos::batch(|| {
        assert!(view.apply(WINDOW, 1, Some(opened(SESSION))));
        let route = view.command_route().unwrap();
        assert!(view.apply_commands(&route, 1, Some(&commands(SESSION, 1))));
        let mut bad = opened(SESSION);
        bad.find.as_mut().unwrap().1.outer_width = Some(f32::NAN);
        assert!(!view.apply(WINDOW, 2, Some(bad)));
        assert!(!view.apply_commands(&route, 2, Some(&commands(SESSION, 2))));
        assert!(!view.apply(WINDOW, 3, Some(opened("invalid"))));
    });
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.label.is_empty() && n.text.is_empty()));
    assert!(events.borrow().is_empty());
}
