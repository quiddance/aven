use aven_desktop_view::ToastView;
use aven_toolbar_view::Host;
use eidos::{batch, eidos_ui_event, Bytes, Ui};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const TOKEN: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const DISMISS: &str = "Dismiss notification";
const MAC: &str = "Show opened tab";
const WIN: &str = "Switch to new tab";
type Log = Rc<RefCell<Vec<String>>>;

fn mount(host: Host, retry: bool) -> (Ui, ToastView, Log) {
    let mut ui = Ui::new("Toast", "space.aven.component", 440., 100.);
    let events = Log::default();
    let log = events.clone();
    let retry = std::cell::Cell::new(retry);
    let view = ToastView::mount(&mut ui, WINDOW, host, move |wire| {
        log.borrow_mut()
            .push(String::from_utf8(wire.to_vec()).unwrap());
        !retry.take()
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, events)
}

fn frame(n: u64, action: bool) -> Value {
    json!({"version":1,"window":WINDOW,"revision":n,"token":TOKEN,"message":"Opened 東京","icon":"\u{F042}","actionable":action})
}
fn apply(view: &mut ToastView, n: u64, f: Value) -> bool {
    view.apply(n, Some(f.to_string().as_bytes()))
}
fn button(ui: &Ui, label: &str) -> u32 {
    ui.inspect().iter().find(|n| n.label == label).unwrap().id
}
fn click(ui: &mut Ui, id: u32) {
    // SAFETY: synchronous empty click on the test's live root.
    unsafe {
        eidos_ui_event(ui, id, 0, Bytes::default(), 0);
    }
}

#[test]
fn passive_and_actionable_messages_use_one_successful_delivery() {
    for (host, label) in [(Host::Mac, MAC), (Host::Windows, WIN)] {
        let (mut ui, mut view, events) = mount(host, true);
        assert!(apply(&mut view, 1, frame(1, false)));
        assert!(ui.inspect().iter().any(|n| n.text == "Opened 東京"));
        assert!(ui.inspect().iter().any(|n| n.text == "\u{F042}"));
        assert!(!ui
            .inspect()
            .iter()
            .any(|n| n.label == MAC || n.label == WIN));
        let dismiss = button(&ui, DISMISS);
        for _ in 0..3 {
            click(&mut ui, dismiss);
        }
        assert_eq!(
            events.take(),
            vec![format!("1|{WINDOW}|1|{TOKEN}|dismiss"); 2]
        );
        assert!(apply(&mut view, 2, frame(2, true)));
        let open = button(&ui, label);
        let close = button(&ui, DISMISS);
        assert_ne!(dismiss, close);
        click(&mut ui, open);
        click(&mut ui, close);
        assert_eq!(events.take(), [format!("1|{WINDOW}|2|{TOKEN}|activate")]);
        assert!(apply(&mut view, 3, frame(3, true)));
        let open = button(&ui, label);
        let close = button(&ui, DISMISS);
        click(&mut ui, close);
        click(&mut ui, open);
        assert_eq!(events.take(), [format!("1|{WINDOW}|3|{TOKEN}|dismiss")]);
    }
}

#[test]
fn stale_foreign_and_retired_controls_cannot_redirect() {
    let (mut ui, mut view, events) = mount(Host::Mac, false);
    assert!(apply(&mut view, 2, frame(2, true)));
    let old = button(&ui, MAC);
    let mut other = frame(3, true);
    other["window"] = json!(TOKEN);
    assert!(!apply(&mut view, 3, other));
    assert!(!view.apply(2, None));
    assert!(!apply(&mut view, 3, frame(1, false)));
    assert_eq!(old, button(&ui, MAC));
    batch(|| {
        assert!(apply(&mut view, 3, frame(3, true)));
        click(&mut ui, old);
    });
    let next = button(&ui, MAC);
    assert_ne!(old, next);
    assert!(!view.apply(4, None));
    assert!(!apply(&mut view, 4, frame(4, true)));
    click(&mut ui, next);
    assert!(apply(&mut view, 5, frame(5, true)));
    let last = button(&ui, DISMISS);
    drop(view);
    click(&mut ui, last);
    assert!(events.borrow().is_empty());
    assert_eq!(Rc::strong_count(&events), 1);
}

#[test]
fn invalid_current_input_fails_closed() {
    for (field, value) in [
        ("version", json!(2)),
        ("window", json!(WINDOW.to_lowercase())),
        ("revision", json!(3)),
        ("token", json!(TOKEN.to_lowercase())),
        ("icon", json!("A")),
        ("icon", json!("\u{F042}\u{F042}")),
        ("icon", json!("\u{F900}")),
        ("message", json!("   ")),
        ("message", json!("Line\nbreak")),
        ("actionable", json!(1)),
        ("extra", Value::Null),
    ] {
        let (mut ui, mut view, events) = mount(Host::Windows, false);
        assert!(apply(&mut view, 1, frame(1, true)));
        let old = button(&ui, WIN);
        let mut bad = frame(2, true);
        bad[field] = value;
        assert!(!apply(&mut view, 2, bad));
        assert!(!ui.inspect().iter().any(|n| n.label == DISMISS));
        click(&mut ui, old);
        assert!(events.borrow().is_empty());
    }
    let (mut ui, mut view, _) = mount(Host::Mac, false);
    assert!(ToastView::mount(&mut ui, &WINDOW.to_lowercase(), Host::Mac, |_| true).is_none());
    let mut raw = frame(1, false).to_string();
    raw.extend(std::iter::repeat_n(' ', (1 << 20) - raw.len()));
    assert!(view.apply(1, Some(raw.as_bytes())));
    let too_large = raw.replace("\"revision\":1", "\"revision\":2") + " ";
    assert!(!view.apply(2, Some(too_large.as_bytes())));
    assert!(!ui.inspect().iter().any(|n| n.label == DISMISS));
    let array = json!([1, WINDOW, 3, TOKEN, "message", "\u{F042}", true]);
    assert!(!apply(&mut view, 3, array));
}
