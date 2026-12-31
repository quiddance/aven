use aven_settings_view::header::{Choice, TransientSearch};
use std::{cell::RefCell, rc::Rc};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000003";
const NEXT: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000004";
const DATA: &str = include_str!("fixtures/search-v1.jsonl");

type Events = Rc<RefCell<Vec<String>>>;

fn open(session: &str) -> (TransientSearch, Events) {
    let events = Events::default();
    let sink = events.clone();
    (
        TransientSearch::open(WINDOW, session, move |bytes| {
            sink.borrow_mut()
                .push(String::from_utf8(bytes.to_vec()).unwrap())
        })
        .unwrap(),
        events,
    )
}

fn frame(revision: u64) -> &'static str {
    DATA.lines().nth(revision as usize - 1).unwrap()
}

#[test]
fn explicit_open_distinguishes_blank_inert_and_selectable() {
    let (mut view, events) = open(SESSION);
    assert!(view.stamp().is_none());
    assert!(!view.back_available());
    assert!(view.apply(1, Some(frame(1).as_bytes())));
    assert!(!view.back(&view.stamp().unwrap()));
    let old = view.suggestions().unwrap();
    assert!(view.apply(2, Some(frame(2).as_bytes())));
    assert!(view.suggestions().is_none());
    assert!(view.back_available());
    let blank = view.stamp().unwrap();
    assert!(view.apply(3, Some(frame(3).as_bytes())));
    let empty = view.suggestions().unwrap();
    assert_eq!(empty.empty_message(), Some("No matching settings"));
    assert!(!view.choose(&empty, Choice::Enter));
    assert!(!view.choose(&empty, Choice::Pick(0)));
    assert!(!view.back(&blank));
    assert!(!view.dismiss(&blank));
    assert!(view.apply(4, Some(frame(4).as_bytes())));
    let live = view.suggestions().unwrap();
    assert!(!view.choose(&old, Choice::Pick(0)));
    assert!(!view.choose(&live, Choice::Pick(2)));
    assert!(view.choose(&live, Choice::Pick(1)));
    assert!(!view.choose(&live, Choice::Enter));
    assert!(!view.back_available());
    assert!(view.suggestions().is_none());
    assert!(view.apply(5, Some(frame(5).as_bytes())));
    let last = view.stamp().unwrap();
    assert!(view.back(&last));
    assert!(!view.back(&last));
    assert!(view.dismiss(&last));
    assert_eq!(
        *events.borrow(),
        [
            format!("1|{WINDOW}|{SESSION}|4|pick:1"),
            format!("1|{WINDOW}|{SESSION}|5|back")
        ]
    );
}

#[test]
fn reopened_controls_reject_the_previous_opening_even_at_same_revision() {
    let (mut old, events) = open(SESSION);
    assert!(old.apply(4, Some(frame(4).as_bytes())));
    let stamp = old.stamp().unwrap();
    let shown = old.suggestions().unwrap();
    assert!(old.dismiss(&stamp));
    assert!(!old.dismiss(&stamp));
    assert!(!old.choose(&shown, Choice::Enter));
    assert!(!old.apply(5, Some(frame(5).as_bytes())));
    assert!(events.borrow().is_empty());

    let (mut new, sink) = open(NEXT);
    assert!(new.apply(4, Some(frame(4).replace(SESSION, NEXT).as_bytes())));
    assert!(!new.choose(&shown, Choice::Enter));
    assert!(!new.back(&stamp));
    assert!(!new.dismiss(&stamp));
    assert!(new.choose(&new.suggestions().unwrap(), Choice::Enter));
    assert_eq!(*sink.borrow(), [format!("1|{WINDOW}|{NEXT}|4|enter")]);
}

#[test]
fn delivery_failure_revokes_the_list_and_back() {
    assert!(TransientSearch::open(WINDOW, "", |_| {}).is_none());
    for (revision, payload) in [
        (4, Some(frame(4))),
        (5, None),
        (5, Some("{")),
        (5, Some(frame(4))),
    ] {
        let (mut view, events) = open(SESSION);
        assert!(view.apply(4, Some(frame(4).as_bytes())));
        let stamp = view.stamp().unwrap();
        let list = view.suggestions().unwrap();
        assert!(!view.apply(revision, payload.map(str::as_bytes)));
        assert!(!view.back(&stamp));
        assert!(!view.choose(&list, Choice::Enter));
        assert!(view.stamp().is_none());
        assert!(events.borrow().is_empty());
    }
    let (mut other, _) = open(NEXT);
    assert!(!other.apply(1, Some(frame(1).as_bytes())));
}
