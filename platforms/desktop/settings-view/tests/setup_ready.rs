#[path = "support/layout.rs"]
mod layout;
#[path = "support/owned.rs"]
mod owned;

use aven_settings_view::setup::SetupReady;
use eidos::{batch, eidos_ui_event, signal, Bytes, Signal, Ui};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const SHARE: &str = "Share diagnostics with Aven";
const START: &str = "Start Browsing";

struct Fixture {
    view: SetupReady,
    events: Rc<RefCell<Vec<String>>>,
    width: Signal<f32>,
}

fn exercise(run: impl FnOnce(&mut Ui, Fixture)) {
    owned::with_app(
        || {
            let mut ui = Ui::new("Setup", "space.aven.synthetic", 840., 540.);
            let events = Rc::new(RefCell::new(Vec::new()));
            let out = events.clone();
            let width = signal(840.);
            let view = SetupReady::mount(&mut ui, WINDOW, SESSION, width.clone(), move |wire| {
                out.borrow_mut()
                    .push(String::from_utf8(wire.to_vec()).unwrap());
            })
            .unwrap();
            ui.on_snapshot(|_| Ok(()));
            (
                ui,
                Fixture {
                    view,
                    events,
                    width,
                },
            )
        },
        run,
    )
}

fn frame(style: &str, n: u64) -> Value {
    json!({"version":1,"window":WINDOW,"session":SESSION,"revision":n,"style":style})
}

fn control(ui: &Ui, label: &str) -> u32 {
    ui.inspect()
        .iter()
        .find(|node| node.label == label)
        .unwrap()
        .id
}

fn activate(ui: &mut Ui, id: u32, edit: Option<bool>) {
    // SAFETY: with_app keeps the app live on the owning thread.
    unsafe {
        eidos_ui_event(
            ui,
            id,
            if edit.is_some() { 2 } else { 0 },
            Bytes::default(),
            edit.unwrap_or(false) as u8,
        );
    }
}

#[test]
fn malformed_mount_ids_leave_no_nodes() {
    owned::with_app(
        || {
            let mut ui = Ui::new("Setup", "space.aven.synthetic", 840., 540.);
            let before = ui.inspect().len();
            for (window, session) in [("bad", SESSION), (WINDOW, "bad")] {
                assert!(
                    SetupReady::mount(&mut ui, window, session, signal(840.), |_| {}).is_none()
                );
                assert_eq!(ui.inspect().len(), before);
            }
            ui.on_snapshot(|_| Ok(()));
            (ui, before)
        },
        |ui, before| assert_eq!(ui.inspect().len(), before),
    );
}

#[test]
fn choices_and_footer_survive_resize_and_retire_together() {
    for (style, tour) in [("mac", "Explore Aven"), ("windows", "Take a Tour")] {
        exercise(|ui, mut f| {
            for (n, label, verb) in [(1, tour, "tour"), (2, START, "finish"), (3, "Back", "back")] {
                if n == 3 && style == "windows" {
                    break;
                }
                assert!(f
                    .view
                    .apply(n, Some(frame(style, n).to_string().as_bytes())));
                let mac = style == "mac";
                let nodes = ui.inspect();
                assert!(nodes.iter().any(|node| node.text
                    == if mac {
                        "Make yourself\nat home."
                    } else {
                        "You’re ready"
                    }));
                assert_eq!(nodes.iter().any(|node| node.label == "Back"), mac);
                assert!(!nodes
                    .iter()
                    .any(|node| matches!(node.label.as_str(), "Skip Setup" | SHARE)));
                let first = if mac { "Back" } else { tour };
                let ids = [control(ui, first), control(ui, START)];
                let mut bounds = std::collections::HashMap::new();
                for width in [479., 480., 481., 460.] {
                    f.width.set(width);
                    layout::layout(ui, width, 400., &mut bounds);
                    assert_eq!([control(ui, first), control(ui, START)], ids);
                    let [other, start] = ids.map(|id| bounds[&id]);
                    assert_eq!(other.y < start.y, !mac && width < 480.);
                    assert!(start.height > 0. && start.y + start.height <= 400.);
                }
                let target = control(ui, label);
                batch(|| {
                    activate(ui, target, None);
                    for id in ids {
                        activate(ui, id, None);
                    }
                });
                assert_eq!(
                    f.events.take(),
                    [format!("1|{WINDOW}|{SESSION}|{n}|setupReady|{verb}")]
                );
            }
        });
    }
}

#[test]
fn diagnostics_draft_and_finish_compete_once_and_correct_a_losing_edit() {
    exercise(|ui, mut f| {
        let mut prior = None;
        for (n, initial, finish) in [(1, true, false), (2, true, true), (3, false, false)] {
            let mut body = frame("mac", n);
            body["reporting"] = json!(initial);
            body["failure"] = json!("Couldn’t save setup.");
            batch(|| {
                assert!(f.view.apply(n, Some(body.to_string().as_bytes())));
                if let Some((switch, start)) = prior {
                    activate(ui, switch, Some(false));
                    activate(ui, start, None);
                }
            });
            assert!(f.events.borrow().is_empty());
            for caption in [
                "Make yourself at home.",
                "Change anytime in Settings → Privacy.",
                "Shared if enabled",
                "Never shared",
                "Couldn’t save setup.",
            ] {
                assert!(ui.inspect().iter().any(|node| node.text == caption));
            }
            let switch = control(ui, SHARE);
            let start = control(ui, START);
            prior = Some((switch, start));
            let mut updates = eidos::Commands::default();
            // SAFETY: drain initial values before dispatch on the live owner.
            unsafe {
                assert_eq!(eidos::eidos_ui_updates(ui, &mut updates), 1);
            }
            batch(|| {
                if finish {
                    activate(ui, start, None);
                }
                activate(ui, switch, Some(!initial));
                activate(ui, start, None);
            });
            let suffix = if finish {
                "setupReady|finish"
            } else if initial {
                "setupReporting|0"
            } else {
                "setupReporting|1"
            };
            assert_eq!(
                f.events.take(),
                [format!("1|{WINDOW}|{SESSION}|{n}|{suffix}")]
            );
            let mut mark = None;
            // SAFETY: inspect only this owner's current updates before another call.
            unsafe {
                assert_eq!(eidos::eidos_ui_updates(ui, &mut updates), 1);
                for i in 0..updates.len {
                    let c = &*updates.data.add(i);
                    if c.op == 3 && c.id == switch {
                        mark = Some(c.checked != 0);
                    }
                }
            }
            assert_eq!(mark, Some(if finish { initial } else { !initial }));
        }
    });
}

#[test]
fn only_scoped_ready_frames_arm_controls() {
    for (style, key, value) in [
        ("windows", "failure", json!("Couldn’t save setup.")),
        ("windows", "reporting", json!(false)),
        ("mac", "failure", json!("raw error")),
        ("mac", "failure", Value::Null),
        ("mac", "reporting", Value::Null),
        ("mac", "reporting", json!(1)),
        ("mac", "style", json!("windows")),
        ("mac", "session", json!(WINDOW)),
        ("mac", "revision", json!(1)),
        ("mac", "unexpected", json!(true)),
    ] {
        exercise(|ui, mut f| {
            let valid = frame(style, 1).to_string();
            assert!(f.view.apply(1, Some(valid.as_bytes())));
            let old = control(ui, START);
            let mut invalid = frame(style, 2);
            invalid[key] = value;
            assert!(!f.view.apply(2, Some(invalid.to_string().as_bytes())));
            assert!(!f.view.apply(1, Some(valid.as_bytes())));
            activate(ui, old, None);
            assert!(!ui.inspect().iter().any(|n| n.label == START));
            assert!(f
                .view
                .apply(3, Some(frame(style, 3).to_string().as_bytes())));
            let restored = control(ui, START);
            assert!(!f.view.apply(4, None));
            activate(ui, restored, None);
            assert!(f.events.take().is_empty());
        });
    }
}
