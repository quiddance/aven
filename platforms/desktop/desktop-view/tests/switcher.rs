#[path = "support/recent.rs"]
mod recent;
use aven_desktop_view::switcher::RecentTabs;
use eidos::{batch, Ui};
use recent::{click, rows};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};
const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
type Events = Rc<RefCell<Vec<String>>>;

fn mount() -> (Ui, RecentTabs, Events) {
    let mut ui = Ui::new("Recent Tabs", "space.aven.component", 440., 300.);
    let events = Events::default();
    let output = events.clone();
    let view = RecentTabs::mount(&mut ui, WINDOW, SESSION, move |e| {
        output
            .borrow_mut()
            .push(String::from_utf8(e.to_vec()).unwrap())
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, events)
}
fn frame(revision: u64, selected: usize) -> Value {
    let row = json!({"title":"Same","space":"General"});
    json!({"version":1,"window":WINDOW,"session":SESSION,"revision":revision,"layout":"list","selected":selected,"rows":[row,row]})
}
fn apply(view: &mut RecentTabs, f: Value) -> bool {
    view.apply(
        f["revision"].as_u64().unwrap(),
        Some(f.to_string().as_bytes()),
    )
}

#[test]
fn identical_rows_preserve_position_and_consume_the_revision() {
    let (mut ui, mut view, events) = mount();
    for (revision, selected, index) in [(1, 0, 1), (2, 1, 1), (3, 1, 0)] {
        assert!(apply(&mut view, frame(revision, selected)));
        let ids = rows(&mut ui, selected);
        assert!(events.borrow().is_empty());
        assert_eq!(click(&mut ui, ids[index]), 1);
        click(&mut ui, ids[index]);
        click(&mut ui, ids[1 - index]);
        assert_eq!(
            events.take(),
            [format!("1|{WINDOW}|{SESSION}|{revision}|pick|{index}")]
        );
    }
}

#[test]
fn queued_replaced_and_retired_events_cannot_redirect() {
    let (mut ui, mut view, events) = mount();
    assert!(apply(&mut view, frame(1, 0)));
    let old = rows(&mut ui, 0);
    batch(|| {
        assert!(apply(&mut view, frame(2, 1)));
        click(&mut ui, old[0]);
    });
    let current = rows(&mut ui, 1);
    click(&mut ui, old[1]);
    assert!(events.borrow().is_empty());
    assert_eq!(click(&mut ui, current[0]), 1);
    assert_eq!(events.take(), [format!("1|{WINDOW}|{SESSION}|2|pick|0")]);
    assert!(apply(&mut view, frame(3, 1)));
    let stale = rows(&mut ui, 1);
    assert!(!view.apply(4, None));
    click(&mut ui, stale[1]);
    assert!(apply(&mut view, frame(5, 0)));
    let retired = rows(&mut ui, 0);
    drop(view);
    click(&mut ui, retired[0]);
    assert!(events.borrow().is_empty());
    assert_eq!(Rc::strong_count(&events), 1);
}

#[test]
fn malformed_scope_and_replay_revoke_without_fallback() {
    let (mut ui, mut view, events) = mount();
    assert!(RecentTabs::mount(&mut ui, &WINDOW.to_lowercase(), SESSION, |_| {}).is_none());
    assert!(!apply(&mut view, frame(0, 0)));
    for (i, (key, value)) in [
        ("window", json!(SESSION)),
        ("session", json!(WINDOW)),
        ("layout", json!("gallery")),
        ("selected", json!(2)),
        ("rows", json!([])),
        ("version", json!(2)),
        ("rows", json!([["Same", "General"]])),
        ("rows", json!([{"title":"a","space":" "} ])),
        ("rows", json!([{"title":"a\n","space":"b"}])),
        ("rows", json!([{"title":"a","space":"b","id":1}])),
    ]
    .into_iter()
    .enumerate()
    {
        let n = i as u64 * 2 + 1;
        assert!(apply(&mut view, frame(n, 0)));
        let old = rows(&mut ui, 0);
        let mut invalid = frame(n + 1, 0);
        invalid[key] = value;
        assert!(!apply(&mut view, invalid));
        assert!(!apply(&mut view, frame(n + 1, 1)));
        click(&mut ui, old[1]);
        assert!(events.borrow().is_empty());
    }
    assert!(!view.apply(21, Some(frame(22, 0).to_string().as_bytes())));
    assert!(apply(&mut view, frame(22, 0)));
    let ids = rows(&mut ui, 0);
    assert!(!apply(&mut view, frame(22, 1)));
    click(&mut ui, ids[0]);
    assert!(events.borrow().is_empty());
}

#[test]
fn list_does_not_apply_mac_preference_count() {
    let (mut ui, mut view, events) = mount();
    let mut f = frame(1, 8);
    f["rows"] = json!(vec![json!({"title":"Same","space":"General"}); 9]);
    assert!(apply(&mut view, f));
    let last = ui
        .inspect()
        .into_iter()
        .find(|n| n.label == "Same, General, 9 of 9")
        .unwrap();
    assert_eq!(click(&mut ui, last.id), 1);
    assert_eq!(events.take(), [format!("1|{WINDOW}|{SESSION}|1|pick|8")]);
}
