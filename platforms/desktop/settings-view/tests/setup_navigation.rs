#[path = "support/layout.rs"]
mod layout;
#[path = "support/owned.rs"]
mod owned;
use aven_settings_view::setup::SetupNavigation;
use eidos::{batch, eidos_ui_event, signal, style, Bytes, Signal, Ui};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";

#[derive(Default)]
struct Events(RefCell<Vec<String>>);

fn exercise(run: impl FnOnce(&mut Ui, &mut SetupNavigation, Signal<f32>, Rc<Events>)) {
    owned::with_app(
        || {
            let mut ui = Ui::new("Getting Started", "space.aven.synthetic", 840., 540.);
            let width = signal(480.);
            let panel = width.clone();
            let events = Rc::new(Events::default());
            let output = events.clone();
            let mut navigation = None;
            ui.column(style! {}, |ui| {
                navigation =
                    SetupNavigation::mount(ui, WINDOW, SESSION, width.clone(), move |wire| {
                        output
                            .0
                            .borrow_mut()
                            .push(String::from_utf8(wire.to_vec()).unwrap());
                    });
            })
            .style(move || style! {width:panel.get()});
            ui.on_snapshot(|_| Ok(()));
            (ui, (navigation.unwrap(), width, events))
        },
        |ui, (mut navigation, width, events)| run(ui, &mut navigation, width, events),
    );
}

fn frame(n: u64, style: &str, page: &str, is_default: bool) -> Value {
    json!({"version":1,"window":WINDOW,"session":SESSION,"revision":n,
        "style":style,"page":page,"isDefault":is_default})
}

fn buttons(ui: &Ui, title: &str) -> [u32; 3] {
    let nodes = ui.inspect();
    let buttons: Vec<_> = nodes.iter().filter(|n| n.kind == 15).collect();
    assert_eq!(buttons.len(), 3);
    ["Back", "Skip Setup", title].map(|name| {
        assert!(nodes.iter().any(|n| n.text == name));
        buttons.iter().find(|n| n.label == name).unwrap().id
    })
}

fn click(ui: &mut Ui, id: u32) -> bool {
    // SAFETY: this is the owning thread of the live, idle create_app fixture.
    unsafe { eidos_ui_event(ui, id, 0, Bytes::default(), 0) == 1 }
}

#[test]
fn full_setup_uses_current_page_and_default_status_once() {
    for style in ["mac", "windows"] {
        exercise(|ui, view, _, events| {
            let mut n = 0;
            for (page, current, title, action) in [
                ("blocking", false, "Continue", "next"),
                ("defaultBrowser", false, "Not Now", "next"),
                ("defaultBrowser", true, "Continue", "next"),
                ("search", false, "Save and Continue", "save"),
            ] {
                for (i, verb) in ["back", "skip", action].into_iter().enumerate() {
                    n += 1;
                    assert!(view.apply(
                        n,
                        Some(frame(n, style, page, current).to_string().as_bytes())
                    ));
                    let ids = buttons(ui, title);
                    assert!(click(ui, ids[i]));
                    for id in ids {
                        click(ui, id);
                    }
                    assert_eq!(
                        events.0.take(),
                        [format!("1|{WINDOW}|{SESSION}|{n}|setupNavigation|{verb}")]
                    );
                }
            }
        })
    }
}

#[test]
fn measured_footer_reflows_without_replacing_the_buttons() {
    for style in ["windows", "mac"] {
        exercise(|ui, view, width, events| {
            assert!(view.apply(
                1,
                Some(frame(1, style, "search", false).to_string().as_bytes())
            ));
            let ids = buttons(ui, "Save and Continue");
            let mut bounds = std::collections::HashMap::new();
            for size in [479., 480., 481., 479.] {
                width.set(size);
                layout::layout(ui, 840., 540., &mut bounds);
                assert_eq!(buttons(ui, "Save and Continue"), ids);
                let [back, skip, save] = ids.map(|id| bounds[&id]);
                if style == "mac" {
                    assert_eq!(back.x, 26.);
                    assert_eq!(back.y, skip.y);
                    assert_eq!(skip.y, save.y);
                    assert_eq!(skip.x + skip.width + 12., save.x);
                    assert_eq!(save.x + save.width + 26., size);
                } else {
                    assert_eq!(back.y, 12.);
                    assert!(back.x >= 16. && save.x + save.width <= size - 16.);
                    assert!((back.x + save.x + save.width - size).abs() <= 1.);
                    if size < 480. {
                        assert_eq!(back.x, skip.x);
                        assert_eq!(skip.x, save.x);
                        assert_eq!(back.y + back.height + 10., skip.y);
                        assert_eq!(skip.y + skip.height + 10., save.y);
                    } else {
                        assert_eq!(back.y, skip.y);
                        assert_eq!(skip.y, save.y);
                        assert_eq!(back.x + back.width + 10., skip.x);
                        assert_eq!(skip.x + skip.width + 10., save.x);
                    }
                }
            }
            assert!(events.0.borrow().is_empty());
            assert!(click(ui, ids[2]));
            assert_eq!(
                events.0.take(),
                [format!("1|{WINDOW}|{SESSION}|1|setupNavigation|save")]
            );
        });
    }
}

#[test]
fn replacement_and_rejection_withdraw_every_old_action() {
    for style in ["mac", "windows"] {
        exercise(|ui, view, _, events| {
            let show = |view: &mut SetupNavigation, n| {
                view.apply(
                    n,
                    Some(frame(n, style, "blocking", false).to_string().as_bytes()),
                )
            };
            assert!(show(view, 1));
            let stale = buttons(ui, "Continue");
            batch(|| {
                assert!(show(view, 2));
                for id in stale {
                    click(ui, id);
                }
            });
            assert!(events.0.borrow().is_empty());
            let fresh = buttons(ui, "Continue");
            assert_ne!(stale, fresh);
            assert!(!show(view, 2));
            for id in fresh {
                assert!(!click(ui, id));
            }
            for (i, (key, value)) in [
                ("version", json!(2)),
                ("window", json!(SESSION)),
                ("session", json!(WINDOW)),
                ("page", json!("finish")),
                ("page", json!({"search":null})),
                ("style", json!("other")),
                ("isDefault", json!(true)),
                ("isDefault", Value::Null),
                ("extra", json!(false)),
            ]
            .into_iter()
            .enumerate()
            {
                let n = i as u64 * 2 + 3;
                assert!(show(view, n));
                let ids = buttons(ui, "Continue");
                let mut invalid = frame(n + 1, style, "search", false);
                invalid[key] = value;
                assert!(!view.apply(n + 1, Some(invalid.to_string().as_bytes())));
                assert!(!ui.inspect().iter().any(|n| n.kind == 15));
                for id in ids {
                    assert!(!click(ui, id));
                }
            }
            assert!(show(view, 30));
            assert!(!view.apply(31, None));
            assert!(events.0.borrow().is_empty());
            assert!(!ui.inspect().iter().any(|n| n.kind == 15));
        });
    }
}

#[test]
fn mac_keys_focus_and_feedback_stay_with_the_live_footer() {
    exercise(|ui, view, _, events| {
        assert!(view.apply(
            1,
            Some(frame(1, "mac", "blocking", false).to_string().as_bytes())
        ));
        let [back, skip, next] = buttons(ui, "Continue");
        let mut batch = eidos::Commands::default();
        // SAFETY: the app lives on this thread. Read command data only before
        // the following call and keep the focus packet alive during dispatch.
        unsafe {
            assert_eq!(eidos::eidos_ui_updates(ui, &mut batch), 1);
            assert!(batch.len > 0);
            let commands = std::slice::from_raw_parts(batch.data, batch.len);
            assert!(commands
                .iter()
                .any(|c| c.op == 77 && c.index == next && c.kind == back));
            for (id, color) in [(back, 0x2426291a), (skip, 0x2426291a), (next, 0x242629ff)] {
                assert!(commands
                    .iter()
                    .any(|c| c.op == 50 && c.id == id && c.kind == color && c.index == color));
            }
            let focus = [1u32.to_le_bytes(), next.to_le_bytes(), 0u32.to_le_bytes()].concat();
            assert_eq!(
                eidos::eidos_ui_focus(
                    ui,
                    Bytes {
                        data: focus.as_ptr(),
                        len: focus.len()
                    }
                ),
                1
            );
            assert_eq!(eidos_ui_event(ui, next, 4, Bytes::default(), 3), 1);
            assert_eq!(eidos::eidos_ui_updates(ui, &mut batch), 1);
            assert!((0..batch.len).any(|i| {
                let command = &*batch.data.add(i);
                let style = &command.appearance;
                command.id == next
                    && style.border_rgba == 0x1a4ae6ff
                    && style.border_width == 2.
                    && style.opacity == 0.75
            }));
        }
        assert!(events.0.borrow().is_empty());
        assert!(click(ui, next));
        // SAFETY: inspect the new batch synchronously on the app's owning thread.
        unsafe {
            assert_eq!(eidos::eidos_ui_updates(ui, &mut batch), 1);
            assert!(batch.len > 0);
            let commands = std::slice::from_raw_parts(batch.data, batch.len);
            for id in [back, skip, next] {
                assert!(commands.iter().any(|c| {
                    c.op == 5
                        && c.id == id
                        && c.appearance.mask & (1 << 28) != 0
                        && c.appearance.opacity == 0.36
                }));
            }
        }
    });
}
