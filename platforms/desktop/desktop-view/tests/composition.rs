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
fn deferred_mount_fails_closed_and_old_edits_cannot_cross_revocation() {
    let (mut ui, mut view, events) = mount(WINDOW);
    assert!(view.apply(WINDOW, 1, Some(frame(WINDOW, DATA))));
    let query = node(&ui, "Find in page").id;
    eidos::batch(|| {
        assert!(view.apply(WINDOW, 2, None));
        event(&mut ui, query, 1, "late");
        assert!(!view.apply(WINDOW, 3, Some(frame(WINDOW, DATA))));
    });
    assert!(events.borrow().is_empty());
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.text.is_empty() && n.label.is_empty()));
    let mut fresh = frame(WINDOW, DATA);
    fresh.find.as_mut().unwrap().1.replace_query = Some("new".into());
    assert!(view.apply(WINDOW, 4, Some(fresh)));
    assert!(!view.apply(WINDOW, 3, Some(frame(WINDOW, DATA))));
    assert_eq!(node(&ui, "Find in page").text, "new");
    let mut mixed = frame(WINDOW, DATA);
    mixed.find.as_mut().unwrap().0.space = SECOND.into();
    assert!(!view.apply(WINDOW, 5, Some(mixed)));
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.text.is_empty() && n.label.is_empty()));
}
