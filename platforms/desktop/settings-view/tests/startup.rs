#[path = "support/startup.rs"]
mod startup;
use aven_settings_view::startup::Startup;
use eidos::{batch, Ui};
use serde_json::{json, Value};
use startup::{switches, toggle};
use std::{cell::RefCell, rc::Rc};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
type Events = Rc<RefCell<Vec<String>>>;

fn mount() -> (Ui, Startup, Events) {
    let mut ui = Ui::new("Settings", "space.aven.component", 480., 300.);
    let events = Events::default();
    let output = events.clone();
    let view = Startup::mount(&mut ui, WINDOW, SESSION, move |e| {
        output
            .borrow_mut()
            .push(String::from_utf8(e.to_vec()).unwrap())
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, events)
}
fn frame(revision: u64) -> Value {
    json!({"version":1,"window":WINDOW,"session":SESSION,"revision":revision,"restore":true,"warn":true,"canRestore":true,"canWarn":true})
}
fn apply(view: &mut Startup, f: Value) -> bool {
    view.apply(
        f["revision"].as_u64().unwrap(),
        Some(f.to_string().as_bytes()),
    )
}
#[test]
fn owner_values_do_not_echo_and_each_change_consumes_both_controls() {
    let (mut ui, mut view, events) = mount();
    for (rev, index, field, prior) in [
        (1, 0, "restore", true),
        (2, 1, "warn", true),
        (3, 0, "restore", false),
        (4, 1, "warn", false),
    ] {
        let mut f = frame(rev);
        f[field] = json!(prior);
        assert!(apply(&mut view, f));
        let mut values = [true, true];
        values[index] = prior;
        let ids = switches(&mut ui, values, [true, true]);
        assert!(toggle(&mut ui, ids[index], prior));
        assert!(events.borrow().is_empty());
        assert!(toggle(&mut ui, ids[index], !prior));
        assert!(!toggle(&mut ui, ids[index], prior));
        assert!(!toggle(&mut ui, ids[1 - index], false));
        assert_eq!(
            events.take(),
            [format!(
                "1|{WINDOW}|{SESSION}|{rev}|{field}|{}",
                u8::from(!prior)
            )]
        );
    }
}
#[test]
fn unavailable_fields_do_not_consume_the_other_change() {
    let (mut ui, mut view, events) = mount();
    for (n, disabled, expected) in [(1, 0, "warn"), (2, 1, "restore")] {
        let mut f = frame(n);
        let mut enabled = [true, true];
        enabled[disabled] = false;
        f[["canRestore", "canWarn"][disabled]] = json!(false);
        assert!(apply(&mut view, f));
        let ids = switches(&mut ui, [true, true], enabled);
        assert!(!toggle(&mut ui, ids[disabled], false));
        assert!(toggle(&mut ui, ids[1 - disabled], false));
        assert_eq!(
            events.take(),
            [format!("1|{WINDOW}|{SESSION}|{n}|{expected}|0")]
        );
    }
}
#[test]
fn malformed_wrong_scope_and_replay_fail_closed() {
    let (mut ui, mut view, events) = mount();
    assert!(Startup::mount(&mut ui, WINDOW, &SESSION.to_lowercase(), |_| {}).is_none());
    assert!(!apply(&mut view, frame(0)));
    for (i, (key, value)) in [
        ("window", json!(SESSION)),
        ("session", json!(WINDOW)),
        ("version", json!(2)),
        ("restore", json!(1)),
        ("warn", json!("true")),
        ("canRestore", Value::Null),
        ("other", json!(false)),
    ]
    .into_iter()
    .enumerate()
    {
        let n = i as u64 * 2 + 1;
        assert!(apply(&mut view, frame(n)));
        let ids = switches(&mut ui, [true, true], [true, true]);
        let mut f = frame(n + 1);
        f[key] = value;
        assert!(!apply(&mut view, f));
        assert!(!apply(&mut view, frame(n + 1)));
        assert!(!toggle(&mut ui, ids[0], false));
    }
    assert!(!view.apply(15, Some(frame(16).to_string().as_bytes())));
    assert!(!view.apply(
        16,
        Some(
            json!([1, WINDOW, SESSION, 16, true, true, true, true])
                .to_string()
                .as_bytes()
        )
    ));
    assert!(events.borrow().is_empty());
}
#[test]
fn batched_replacement_clear_and_drop_retire_the_callback() {
    let (mut ui, mut view, events) = mount();
    assert!(apply(&mut view, frame(1)));
    let old = switches(&mut ui, [true, true], [true, true]);
    batch(|| {
        assert!(apply(&mut view, frame(2)));
        toggle(&mut ui, old[0], false);
    });
    let active = switches(&mut ui, [true, true], [true, true]);
    assert!(!toggle(&mut ui, old[1], false));
    assert!(!view.apply(3, None));
    assert!(!toggle(&mut ui, active[0], false));
    assert!(apply(&mut view, frame(4)));
    let final_ids = switches(&mut ui, [true, true], [true, true]);
    drop(view);
    assert!(!toggle(&mut ui, final_ids[1], false));
    assert!(events.borrow().is_empty());
    assert_eq!(Rc::strong_count(&events), 1);
}
