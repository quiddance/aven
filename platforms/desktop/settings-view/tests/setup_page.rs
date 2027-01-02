#[path = "support/layout.rs"]
mod layout;
#[path = "support/owned.rs"]
mod owned;

use aven_settings_view::setup::{Page, SetupPage};
use eidos::{batch, eidos_ui_event, signal, Bytes, Signal, Ui};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const BODY: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const FOOTER: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000003";

struct Fixture {
    page: SetupPage,
    events: Rc<RefCell<Vec<String>>>,
    width: Signal<f32>,
    row: Signal<f32>,
}

fn exercise(page: Page, run: impl FnOnce(&mut Ui, Fixture)) {
    owned::with_app(
        || {
            let mut ui = Ui::new("Setup", "space.aven.synthetic", 840., 540.);
            let events = Rc::new(RefCell::new(Vec::new()));
            let out = events.clone();
            let row = signal(480.);
            let width = signal(840.);
            assert!(SetupPage::mount(
                &mut ui,
                WINDOW,
                BODY,
                BODY,
                page,
                row.clone(),
                width.clone(),
                |_| {}
            )
            .is_none());
            let page = SetupPage::mount(
                &mut ui,
                WINDOW,
                BODY,
                FOOTER,
                page,
                row.clone(),
                width.clone(),
                move |wire| {
                    out.borrow_mut()
                        .push(String::from_utf8(wire.to_vec()).unwrap());
                },
            )
            .unwrap();
            ui.on_snapshot(|_| Ok(()));
            (
                ui,
                Fixture {
                    page,
                    events,
                    width,
                    row,
                },
            )
        },
        run,
    )
}

fn frames(page: Page, style: &str, n: u64) -> (Value, Value) {
    let (key, mut body) = match page {
        Page::Blocking => (
            "blocking",
            json!({"ads":true,"trackers":false,"enabled":true}),
        ),
        Page::DefaultBrowser => ("defaultBrowser", json!({"status":"neither","canOpen":true})),
        Page::Search => (
            "search",
            json!({"engines":[{"name":"Example","keyword":"example.test"},{"name":"Other","keyword":"other.test"}],"selected":0}),
        ),
    };
    let mut footer = json!({"page":key,"isDefault":false});
    for (frame, session) in [(&mut body, BODY), (&mut footer, FOOTER)] {
        frame["version"] = json!(1);
        frame["session"] = json!(session);
        frame["window"] = json!(WINDOW);
        frame["style"] = json!(style);
        frame["revision"] = json!(n);
    }
    (body, footer)
}

impl Fixture {
    fn apply(&mut self, n: u64, (body, footer): (Value, Value)) -> bool {
        self.page.apply(
            n,
            Some(body.to_string().as_bytes()),
            Some(footer.to_string().as_bytes()),
        )
    }
}

fn button(ui: &Ui, name: &str) -> u32 {
    ui.inspect().iter().find(|n| n.label == name).unwrap().id
}

fn action(ui: &Ui, page: Page) -> u32 {
    match page {
        Page::Blocking => button(ui, "Block ads"),
        Page::DefaultBrowser => button(ui, "Make Aven Default…"),
        Page::Search => {
            ui.inspect()
                .iter()
                .find(|n| n.kind == 20 && n.text.starts_with("Other "))
                .unwrap()
                .id
        }
    }
}

fn activate(ui: &mut Ui, id: u32, toggle: bool) {
    // SAFETY: with_app retains the live app on this thread during the call.
    unsafe {
        eidos_ui_event(ui, id, if toggle { 2 } else { 0 }, Bytes::default(), 0);
    }
}

fn check_marks(ui: &mut Ui, page: Page, edited: u32, won: bool) {
    let mut changes = eidos::Commands::default();
    // SAFETY: read the final native marks on this owned app before its next FFI call.
    let mut marks = std::collections::HashMap::new();
    unsafe {
        assert_eq!(eidos::eidos_ui_updates(ui, &mut changes), 1);
        for i in 0..changes.len {
            let c = &*changes.data.add(i);
            match c.op {
                3 => {
                    marks.insert(c.id, c.checked != 0);
                }
                42 => {
                    marks.insert(c.id, c.index == 1);
                }
                _ => {}
            }
        }
    }
    match page {
        Page::Blocking => assert_eq!(marks.get(&edited).copied(), Some(!won)),
        Page::Search => {
            let original = ui
                .inspect()
                .into_iter()
                .find(|node| node.kind == 20 && node.text.starts_with("Example "))
                .unwrap();
            assert_eq!(marks.get(&original.id).copied(), Some(!won));
            assert_eq!(marks.get(&edited).copied(), Some(won));
        }
        Page::DefaultBrowser => {}
    }
}

#[test]
fn missing_body_then_valid_search_in_one_batch_arms_the_current_footer() {
    for style in ["mac", "windows"] {
        for (title, verb) in [
            ("Save and Continue", "save"),
            ("Skip Setup", "skip"),
            ("Back", "back"),
        ] {
            exercise(Page::Search, |ui, mut f| {
                let (_, footer) = frames(Page::Search, style, 1);
                batch(|| {
                    assert!(!f.page.apply(1, None, Some(footer.to_string().as_bytes())));
                    assert!(f.apply(2, frames(Page::Search, style, 2)));
                });
                let id = button(ui, title);
                activate(ui, id, false);
                assert_eq!(
                    f.events.take(),
                    [format!("1|{WINDOW}|{FOOTER}|2|setupNavigation|{verb}")]
                );
            });
        }
    }
}

#[test]
fn one_revision_allows_exactly_one_proposal_in_either_order() {
    for style in ["mac", "windows"] {
        for (page, title, verb, result) in [
            (Page::Blocking, "Continue", "next", "setupAds|0"),
            (Page::DefaultBrowser, "Not Now", "next", "setupDefault|open"),
            (Page::Search, "Save and Continue", "save", "setupSearch|1"),
        ] {
            exercise(page, |ui, mut f| {
                let mut stale = None;
                for n in 1..=3 {
                    batch(|| {
                        assert!(f.apply(n, frames(page, style, n)));
                        if let Some((body, footer)) = stale {
                            activate(ui, body, page == Page::Blocking);
                            activate(ui, footer, false);
                        }
                    });
                    assert!(f.events.borrow().is_empty());
                    let body = action(ui, page);
                    let footer = button(ui, title);
                    assert_ne!(stale, Some((body, footer)));
                    let body_first = n != 2;
                    // Drain mounts, so initial marks cannot satisfy the edit assertions.
                    unsafe {
                        // SAFETY: with_app retains the app on this thread.
                        assert_eq!(
                            eidos::eidos_ui_updates(ui, &mut eidos::Commands::default()),
                            1
                        );
                    }
                    batch(|| {
                        if body_first {
                            activate(ui, body, page == Page::Blocking);
                        }
                        activate(ui, footer, false);
                        if !body_first {
                            activate(ui, body, page == Page::Blocking);
                        }
                    });
                    check_marks(ui, page, body, body_first);
                    let back = button(ui, "Back");
                    activate(ui, back, false);
                    let expected = if body_first {
                        format!("1|{WINDOW}|{BODY}|{n}|{result}")
                    } else {
                        format!("1|{WINDOW}|{FOOTER}|{n}|setupNavigation|{verb}")
                    };
                    assert_eq!(f.events.take(), [expected]);
                    stale = Some((body, footer));
                }
            });
        }
    }
}

#[test]
fn invalid_or_missing_half_withdraws_both_and_prevents_replay() {
    for style in ["mac", "windows"] {
        exercise(Page::DefaultBrowser, |ui, mut f| {
            let values = |n| frames(Page::DefaultBrowser, style, n);
            let other = if style == "mac" { "windows" } else { "mac" };
            for i in 0..10 {
                let n = 2 * i + 1;
                assert!(f.apply(n, values(n)));
                let old = [button(ui, "Not Now"), action(ui, Page::DefaultBrowser)];
                let (mut body, mut footer) = values(n + 1);
                match i {
                    0 => footer["isDefault"] = json!(true),
                    1 => body["style"] = json!(other),
                    2 => footer["page"] = json!("blocking"),
                    3 => body["revision"] = json!(n),
                    4 => footer["session"] = json!(BODY),
                    5 => body["window"] = json!(BODY),
                    6 => footer["revision"] = json!(n + 2),
                    7 => {
                        body["style"] = json!(other);
                        footer["style"] = json!(other);
                    }
                    _ => {}
                }
                batch(|| {
                    let a = body.to_string();
                    let b = footer.to_string();
                    assert!(!f.page.apply(
                        n + 1,
                        (i != 8).then_some(a.as_bytes()),
                        (i != 9).then_some(b.as_bytes())
                    ));
                    for id in old {
                        activate(ui, id, false);
                    }
                });
                assert!(!ui.inspect().iter().any(|n| n.kind == 15));
                assert!(!f.apply(n + 1, values(n + 1)));
                assert!(f.events.borrow().is_empty());
            }
            assert!(f.apply(21, values(21)));
            let replayed = button(ui, "Skip Setup");
            assert!(!f.apply(21, values(21)));
            activate(ui, replayed, false);
            assert!(!ui.inspect().iter().any(|n| n.kind == 15));
            let (mut body, mut footer) = values(22);
            body["canOpen"] = json!(false);
            body["status"] = json!("both");
            footer["isDefault"] = json!(true);
            assert!(f.apply(22, (body, footer)));
            let next = button(ui, "Continue");
            assert!(!f.page.apply(23, None, None));
            activate(ui, next, false);
            assert!(f.events.borrow().is_empty());
        });
    }
}

#[test]
fn scroll_and_footer_keep_identity_when_only_width_changes() {
    for style in ["mac", "windows"] {
        exercise(Page::Blocking, |ui, mut f| {
            assert!(f.apply(1, frames(Page::Blocking, style, 1)));
            let controls = |ui: &Ui| {
                [
                    action(ui, Page::Blocking),
                    button(ui, "Back"),
                    button(ui, "Continue"),
                    ui.inspect().iter().find(|n| n.kind == 6).unwrap().id,
                ]
            };
            let ids = controls(ui);
            let mut bounds = std::collections::HashMap::new();
            for width in [479., 480., 475., 840.] {
                f.width.set(width);
                f.row.set(if style == "mac" {
                    width - 64.
                } else {
                    (width - 56.).min(590.)
                });
                layout::layout(ui, width, 220., &mut bounds);
                assert_eq!(controls(ui), ids);
                let [_, back, next, scroll] = ids.map(|id| bounds[&id]);
                assert!(scroll.height > 0. && scroll.y + scroll.height <= back.y);
                assert!(next.height > 0. && next.y + next.height <= 220.);
                assert_eq!(back.y < next.y, style == "windows" && width < 480.);
            }
            activate(ui, ids[1], false);
            assert_eq!(
                f.events.take(),
                [format!("1|{WINDOW}|{FOOTER}|1|setupNavigation|back")]
            );
        });
    }
}
