#[path = "support/layout.rs"]
mod layout;
#[path = "support/owned.rs"]
mod owned;
#[path = "support/reveal.rs"]
mod reveal;

use aven_settings_view::setup::SetupTour;
use eidos::{batch, eidos_ui_event, signal, Bytes, Signal, Ui};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";

struct Fixture {
    tour: SetupTour,
    width: Signal<f32>,
    events: Rc<RefCell<Vec<String>>>,
}

fn exercise(run: impl FnOnce(&mut Ui, Fixture)) {
    owned::with_app(
        || {
            let mut ui = Ui::new("Setup", "space.aven.synthetic", 840., 540.);
            let width = signal(840.);
            let events = Rc::new(RefCell::new(Vec::new()));
            let out = events.clone();
            let tour = SetupTour::mount(&mut ui, WINDOW, SESSION, width.clone(), move |wire| {
                out.borrow_mut()
                    .push(String::from_utf8(wire.to_vec()).unwrap());
            })
            .unwrap();
            ui.on_snapshot(|_| Ok(()));
            (
                ui,
                Fixture {
                    tour,
                    width,
                    events,
                },
            )
        },
        run,
    )
}

fn frame(n: u64, style: &str, lesson: &str, replay: bool) -> Value {
    json!({"version":1,"window":WINDOW,"session":SESSION,"revision":n,"style":style,"lesson":lesson,"replay":replay})
}

fn click(ui: &mut Ui, id: u32) {
    // SAFETY: the owner keeps its live app on the current thread throughout.
    unsafe {
        eidos_ui_event(ui, id, 0, Bytes::default(), 0);
    }
}

fn button(ui: &Ui, label: &str) -> u32 {
    ui.inspect()
        .iter()
        .find(|n| n.kind == 15 && n.label == label)
        .unwrap()
        .id
}

#[test]
fn lessons_and_actions_match_first_run_and_replay() {
    for (style, replay) in [("mac", false), ("windows", false), ("windows", true)] {
        exercise(|ui, mut f| {
            let mut n = 0;
            let mut previous = None;
            for (index, (lesson, title, mac_example, win_example)) in [
                ("spaces", "Spaces and profiles", "Project brief", "Personal"),
                (
                    "pins",
                    "Essentials and pins",
                    "Trail map",
                    "Pinned · Project notes",
                ),
                (
                    "commandBar",
                    "Command bar",
                    "Search for trail",
                    "Switch to Project notes",
                ),
                ("splits", "Split view", "References", "Reference"),
                ("glance", "Glance", "Field Notes", "Your browser"),
            ]
            .into_iter()
            .enumerate()
            {
                let mac = style == "mac";
                let mut actions = Vec::new();
                if mac {
                    actions.push(("Skip Setup", "skip"));
                }
                if !replay || index > 0 {
                    actions.push(("Back", "back"));
                }
                if !mac && index == 4 {
                    actions.push((if replay { "Done" } else { "Start Browsing" }, "finish"));
                } else {
                    if !mac {
                        actions.push((if replay { "Close Tour" } else { "Skip Tour" }, "skip"));
                    }
                    actions.push(("Continue", "next"));
                }
                for &(label, verb) in &actions {
                    n += 1;
                    batch(|| {
                        assert!(f.tour.apply(
                            n,
                            Some(frame(n, style, lesson, replay).to_string().as_bytes())
                        ));
                        if let Some(id) = previous {
                            click(ui, id);
                        }
                    });
                    assert!(f.events.borrow().is_empty());
                    let nodes = ui.inspect();
                    for text in [title, if mac { mac_example } else { win_example }] {
                        assert!(nodes.iter().any(|node| node.text == text));
                    }
                    if !mac {
                        assert!(nodes
                            .iter()
                            .any(|node| node.text == format!("Tour  ·  {} of 5", index + 1)));
                    } else if lesson == "commandBar" {
                        assert!(nodes
                            .iter()
                            .any(|node| node.text == "Choose New Tab to open the command bar."));
                    }
                    assert_eq!(
                        nodes.iter().filter(|node| node.kind == 15).count(),
                        actions.len()
                    );
                    let ids: Vec<_> = actions.iter().map(|(label, _)| button(ui, label)).collect();
                    let mut frames = std::collections::HashMap::new();
                    for width in [479., 480.] {
                        f.width.set(width);
                        layout::layout(ui, width, 400., &mut frames);
                        for (i, (label, _)) in actions.iter().enumerate() {
                            assert_eq!(button(ui, label), ids[i]);
                        }
                        let first = frames[&ids[0]];
                        let last = frames[ids.last().unwrap()];
                        assert_eq!(first.y < last.y, !mac && width < 480.);
                        assert!(first.x < last.x || first.y < last.y);
                    }
                    let id = button(ui, label);
                    previous = Some(id);
                    batch(|| {
                        click(ui, id);
                        for other in ids {
                            click(ui, other);
                        }
                    });
                    assert_eq!(
                        f.events.take(),
                        [format!("1|{WINDOW}|{SESSION}|{n}|setupTour|{verb}")]
                    );
                }
            }
        });
    }
}

#[test]
fn safe_shortcut_only_on_the_mac_command_lesson_and_stale_actions_retire() {
    exercise(|ui, mut f| {
        let mut n = 1;
        let mut current = frame(n, "mac", "commandBar", false);
        current["shortcut"] = json!("⌘T");
        assert!(f.tour.apply(n, Some(current.to_string().as_bytes())));
        assert!(ui
            .inspect()
            .iter()
            .any(|node| node.text == "Press ⌘T to open the command bar."));
        let id = button(ui, "Continue");
        for (key, value) in [
            ("shortcut", Value::Null),
            ("shortcut", json!("  ")),
            ("shortcut", json!("é".repeat(129))),
            ("shortcut", json!("A\nB")),
            ("shortcut", json!("x\u{2028}")),
            ("shortcut", json!("x\u{2029}")),
            ("session", json!(WINDOW)),
            ("lesson", json!("other")),
            ("lesson", json!({"pins":null})),
            ("replay", json!(true)),
            ("style", json!("windows")),
            ("extra", json!(true)),
        ] {
            n += 1;
            let mut invalid = frame(n, "mac", "commandBar", false);
            invalid[key] = value;
            assert!(!f.tour.apply(n, Some(invalid.to_string().as_bytes())));
        }
        assert!(!f.tour.apply(1, Some(current.to_string().as_bytes())));
        assert!(!ui.inspect().iter().any(|node| node.kind == 15));
        click(ui, id);
        n += 1;
        assert!(f.tour.apply(
            n,
            Some(frame(n, "mac", "spaces", false).to_string().as_bytes())
        ));
        let fresh = button(ui, "Back");
        batch(|| {
            assert!(!f.tour.apply(n + 1, None));
            click(ui, fresh);
        });
        assert!(f.events.take().is_empty());
    });
    for (style, lesson) in [("windows", "commandBar"), ("mac", "spaces")] {
        exercise(|_, mut f| {
            let mut invalid = frame(1, style, lesson, false);
            invalid["shortcut"] = json!("⌘T");
            assert!(!f.tour.apply(1, Some(invalid.to_string().as_bytes())));
        });
    }
}

#[test]
fn mac_cancel_skips_and_a_replay_cannot_replace_a_first_run() {
    exercise(|ui, mut f| {
        assert!(f.tour.apply(
            1,
            Some(frame(1, "mac", "spaces", false).to_string().as_bytes())
        ));
        let skip = button(ui, "Skip Setup");
        let advance = button(ui, "Continue");
        let mut changes = eidos::Commands::default();
        // SAFETY: inspect this live owner's commands synchronously before another call.
        unsafe {
            assert_eq!(eidos::eidos_ui_updates(ui, &mut changes), 1);
            assert!((0..changes.len).any(|i| {
                let c = &*changes.data.add(i);
                c.op == 77 && c.index == advance && c.kind == skip
            }));
        }
    });
    exercise(|ui, mut f| {
        assert!(f.tour.apply(
            1,
            Some(frame(1, "windows", "spaces", false).to_string().as_bytes())
        ));
        let back = button(ui, "Back");
        assert!(!f.tour.apply(
            2,
            Some(frame(2, "windows", "spaces", true).to_string().as_bytes())
        ));
        click(ui, back);
        assert!(f.events.take().is_empty());
        assert!(!ui.inspect().iter().any(|node| node.kind == 15));
    });
}

#[test]
fn lesson_change_reveals_the_current_heading_without_focus() {
    for style in ["mac", "windows"] {
        exercise(|ui, mut f| {
            assert!(f.tour.apply(
                1,
                Some(frame(1, style, "spaces", false).to_string().as_bytes())
            ));
            reveal::requests(ui);
            batch(|| {
                for (n, lesson) in [(2, "pins"), (3, "commandBar")] {
                    assert!(f.tour.apply(
                        n,
                        Some(frame(n, style, lesson, false).to_string().as_bytes())
                    ));
                }
            });
            let target = reveal::target(ui, "Command bar");
            assert_eq!(reveal::requests(ui), [target]);
            assert!(f.tour.apply(
                4,
                Some(frame(4, style, "splits", false).to_string().as_bytes())
            ));
            assert!(!f.tour.apply(5, None));
            assert!(reveal::requests(ui).is_empty());
        });
    }
}

#[test]
fn only_the_fixed_mac_skip_failure_can_be_shown_and_then_withdrawn() {
    const MESSAGE: &str = "Couldn’t save setup.";
    for lesson in ["spaces", "pins", "commandBar", "splits", "glance"] {
        exercise(|ui, mut f| {
            assert!(f.tour.apply(
                1,
                Some(frame(1, "mac", lesson, false).to_string().as_bytes())
            ));
            let skip = button(ui, "Skip Setup");
            click(ui, skip);
            assert_eq!(
                f.events.take(),
                [format!("1|{WINDOW}|{SESSION}|1|setupTour|skip")]
            );
            let mut failed = frame(2, "mac", lesson, false);
            failed["failure"] = json!(MESSAGE);
            assert!(f.tour.apply(2, Some(failed.to_string().as_bytes())));
            let target = reveal::target(ui, MESSAGE);
            assert_eq!(reveal::requests(ui), [target]);
            let retry = button(ui, "Skip Setup");
            click(ui, skip);
            click(ui, retry);
            assert_eq!(
                f.events.take(),
                [format!("1|{WINDOW}|{SESSION}|2|setupTour|skip")]
            );
            assert!(f.tour.apply(
                3,
                Some(frame(3, "mac", lesson, false).to_string().as_bytes())
            ));
            assert!(!ui.inspect().iter().any(|node| node.text == MESSAGE));
        });
    }
    for (style, message) in [
        ("mac", Value::Null),
        ("mac", json!("raw error")),
        ("windows", json!(MESSAGE)),
    ] {
        exercise(|ui, mut f| {
            let mut rejected = frame(1, style, "pins", false);
            rejected["failure"] = message;
            assert!(!f.tour.apply(1, Some(rejected.to_string().as_bytes())));
            assert!(!ui
                .inspect()
                .iter()
                .any(|node| node.kind == 15 || node.text == MESSAGE));
        });
    }
}
