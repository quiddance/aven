#[path = "support/reveal.rs"]
mod reveal;

use aven_desktop_identity::Id;
use aven_settings_view::{
    default_browser::DefaultBrowser,
    general::{GeneralPane, Heading, Sessions},
};
use eidos::{batch, eidos_ui_event, Bytes, Ui};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const NAME: &str = "Make Aven the default browser";

fn frame(revision: u64, status: &str, enabled: bool) -> Value {
    json!({"version":1,"window":WINDOW,"session":SESSION,"revision":revision,"canOpen":enabled,"status":status})
}

fn button(ui: &Ui) -> u32 {
    let nodes = ui.inspect();
    assert!(nodes
        .iter()
        .any(|n| n.text == "Open web links in Aven by default."));
    let id = nodes.iter().find(|n| n.label == NAME).unwrap().id;
    assert!(nodes
        .iter()
        .any(|n| n.text == "Make Default…" && n.parent == Some(id)));
    id
}

fn click(ui: &mut Ui, id: u32) -> i32 {
    // SAFETY: the synthetic UI owns this synchronous event and no payload is read.
    unsafe { eidos_ui_event(ui, id, 0, Bytes::default(), 0) }
}

fn ui() -> Ui {
    let ui = Ui::new("General", "space.aven.component", 480., 240.);
    ui.on_snapshot(|_| Ok(()));
    ui
}

#[test]
fn status_does_not_grant_permission_and_actions_are_single_use() {
    let mut ui = ui();
    let events = Rc::new(RefCell::new(Vec::new()));
    let emit = events.clone();
    let mut view = DefaultBrowser::mount(&mut ui, WINDOW, SESSION, move |e| {
        emit.borrow_mut().push(e.to_vec())
    })
    .unwrap();
    let mut revision = 0;
    let mut old = None;
    for (status, message) in [
        ("macOS", ""),
        ("checking", "Checking the default browser…"),
        (
            "unavailable",
            "Could not check the default browser in Windows.",
        ),
        (
            "neither",
            "Choose Aven for HTTP and HTTPS links in Windows Settings.",
        ),
        (
            "http",
            "Aven opens HTTP links. Choose Aven for HTTPS in Windows Settings.",
        ),
        (
            "https",
            "Aven opens HTTPS links. Choose Aven for HTTP in Windows Settings.",
        ),
        (
            "both",
            "Aven is your default browser for HTTP and HTTPS links.",
        ),
    ] {
        for enabled in [true, false] {
            revision += 1;
            let data = frame(revision, status, enabled).to_string();
            let invalid = status == "macOS" && !enabled;
            batch(|| {
                assert_ne!(view.apply(revision, Some(data.as_bytes())), invalid);
                if let Some(id) = old {
                    click(&mut ui, id);
                }
            });
            assert!(events.borrow().is_empty());
            if invalid {
                assert!(ui.inspect().iter().all(|n| n.label != NAME));
                continue;
            }
            let id = button(&ui);
            old = Some(id);
            let labels: Vec<_> = ui
                .inspect()
                .into_iter()
                .filter(|n| !n.text.is_empty())
                .map(|n| n.text)
                .collect();
            assert_eq!(labels.len(), if message.is_empty() { 3 } else { 4 });
            if !message.is_empty() {
                assert!(labels.iter().any(|s| s == message));
            }
            assert_eq!(click(&mut ui, id), i32::from(enabled));
            assert_eq!(click(&mut ui, id), 0);
            if enabled {
                assert_eq!(
                    events.take(),
                    [format!("1|{WINDOW}|{SESSION}|{revision}|default|open").into_bytes()]
                );
            }
            assert!(events.borrow().is_empty());
        }
    }
}

#[test]
fn malformed_or_replayed_frames_retire_buttons() {
    let mut ui = ui();
    let mut view =
        DefaultBrowser::mount(&mut ui, WINDOW, SESSION, |_| panic!("unexpected action")).unwrap();
    for (index, (key, value)) in [
        ("window", json!(SESSION)),
        ("session", json!(WINDOW)),
        ("revision", json!(0)),
        ("version", json!(2)),
        ("canOpen", json!(1)),
        ("extra", json!(true)),
        ("status", json!("macos")),
        ("status", json!({"both":null})),
    ]
    .into_iter()
    .enumerate()
    {
        let n = index as u64 * 2 + 1;
        assert!(view.apply(n, Some(frame(n, "checking", true).to_string().as_bytes())));
        let id = button(&ui);
        let mut bad = frame(n + 1, "both", true);
        bad[key] = value;
        assert!(!view.apply(n + 1, Some(bad.to_string().as_bytes())));
        assert!(!view.apply(
            n + 1,
            Some(frame(n + 1, "both", true).to_string().as_bytes())
        ));
        assert_eq!(click(&mut ui, id), 0);
        assert!(ui.inspect().iter().all(|n| n.label != NAME));
    }
}

fn id(i: u8) -> Id {
    Id::try_from(format!("AAAAAAAA-BBBB-CCCC-DDDD-{i:012}")).unwrap()
}
fn sessions() -> Sessions {
    Sessions::new(id(3), id(4), id(5)).unwrap()
}
fn groups(n: u64) -> [Vec<u8>; 3] {
    let make = |session, mut f: Value| {
        f["version"] = json!(1);
        f["window"] = json!(WINDOW);
        f["session"] = json!(id(session).as_str());
        f["revision"] = json!(n);
        serde_json::to_vec(&f).unwrap()
    };
    [
        make(
            3,
            json!({"restore":true,"warn":true,"canRestore":true,"canWarn":true}),
        ),
        make(4, json!({"position":"left"})),
        make(5, json!({"layout":"list","count":5,"scope":"allSpaces"})),
    ]
}

#[test]
fn optional_group_requires_a_distinct_session_and_complete_revisions() {
    for i in 3..=5 {
        assert!(sessions().with_default_browser(id(i)).is_none());
    }
    for extra in [true, false] {
        let mut ui = ui();
        let scopes = if extra {
            sessions().with_default_browser(id(2)).unwrap()
        } else {
            sessions()
        };
        let mut pane = GeneralPane::mount(
            &mut ui,
            &id(1),
            scopes,
            |_| {},
            |_| panic!("unexpected edit"),
        );
        let mut publish = |n, use_extra: bool, broken: Option<usize>| {
            let mut data = groups(n);
            if let Some(i @ 0..=2) = broken {
                data[i].clear();
            }
            let refs = data.each_ref().map(Vec::as_slice);
            if use_extra {
                let mut default = frame(n, "neither", false).to_string();
                if broken == Some(3) {
                    default.clear();
                }
                pane.apply_with_default_browser(n, refs, default.as_bytes())
            } else {
                pane.apply(n, refs)
            }
        };
        for i in 0..if extra { 4 } else { 3 } {
            let n = i * 2 + 1;
            assert!(publish(n, extra, None));
            assert_eq!(ui.inspect().iter().any(|node| node.label == NAME), extra);
            assert!(!publish(n + 1, extra, Some(i as usize)));
            assert!(ui
                .inspect()
                .iter()
                .all(|node| node.text.is_empty() && node.label.is_empty()));
        }
        assert!(!publish(9, !extra, None));
        assert!(ui
            .inspect()
            .iter()
            .all(|node| node.text.is_empty() && node.label.is_empty()));
        assert!(publish(10, extra, None));
        assert_eq!(pane.reveal(10, Heading::DefaultBrowser), extra);
        assert!(!pane.reveal(10, Heading::DefaultBrowser));
        if extra {
            assert_eq!(
                reveal::requests(&mut ui),
                [reveal::target(&ui, "Default browser")]
            );
        }
    }
}

#[test]
fn only_changed_windows_results_request_a_polite_announcement() {
    use eidos::{eidos_ui_updates, Commands};

    let mut ui = ui();
    let mut view =
        DefaultBrowser::mount(&mut ui, WINDOW, SESSION, |_| panic!("unexpected edit")).unwrap();
    for (revision, status, announce) in [
        (1, "macOS", false),
        (2, "checking", false),
        (3, "both", true),
        (4, "both", false),
        (5, "https", true),
    ] {
        assert!(view.apply(
            revision,
            Some(frame(revision, status, true).to_string().as_bytes())
        ));
        let mut commands = Commands::default();
        let mut count = 0;
        // SAFETY: inspect scalar command fields only until the next UI call.
        unsafe {
            assert_eq!(eidos_ui_updates(&mut ui, &mut commands), 1);
            for i in 0..commands.len {
                if (*commands.data.add(i)).op == 59 {
                    count += 1;
                }
            }
        }
        assert_eq!(count, usize::from(cfg!(windows) && announce));
    }
}
