#[path = "support/general.rs"]
mod general;
use general::{groups, id, sessions};
#[path = "support/reveal.rs"]
mod reveal;

use aven_settings_view::{
    general::{GeneralPane, Heading},
    transparency::Transparency,
};
use eidos::{batch, eidos_ui_event, Bytes, Ui};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const SWITCH: &str = "Make supported websites transparent";
const SITES: &str = "Site Transparency";

fn ui() -> Ui {
    let ui = Ui::new("General", "space.aven.component", 480., 240.);
    ui.on_snapshot(|_| Ok(()));
    ui
}

fn frame(revision: u64, enabled: bool, readable: bool) -> Value {
    json!({"version":1,"window":WINDOW,"session":SESSION,"revision":revision,"enabled":enabled,"readable":readable})
}

fn controls(ui: &Ui) -> [u32; 2] {
    let nodes = ui.inspect();
    [
        nodes.iter().find(|n| n.label == SWITCH).unwrap().id,
        nodes.iter().find(|n| n.text == SITES).unwrap().id,
    ]
}

fn activate(ui: &mut Ui, id: u32, checked: Option<bool>) -> bool {
    // SAFETY: synchronous event on this owned UI without text.
    unsafe {
        eidos_ui_event(
            ui,
            id,
            if checked.is_some() { 2 } else { 0 },
            Bytes::default(),
            u8::from(checked.unwrap_or_default()),
        ) == 1
    }
}

#[test]
fn both_controls_share_one_edit_and_retire_on_replacement() {
    let mut ui = ui();
    let events = Rc::new(RefCell::new(Vec::new()));
    let emit = events.clone();
    let mut view = Transparency::mount(&mut ui, WINDOW, SESSION, move |e| {
        emit.borrow_mut().push(e.to_vec())
    })
    .unwrap();
    let mut previous: Option<[u32; 2]> = None;
    for (revision, enabled, readable, open, suffix) in [
        (1, false, true, false, "transparency|1"),
        (2, true, true, false, "transparency|0"),
        (3, false, true, true, "sites|open"),
        (4, false, false, false, ""),
        (5, true, true, true, "sites|open"),
    ] {
        batch(|| {
            assert!(view.apply(
                revision,
                Some(frame(revision, enabled, readable).to_string().as_bytes())
            ));
            if let Some([switch, sites]) = previous {
                activate(&mut ui, switch, Some(true));
                activate(&mut ui, sites, None);
            }
        });
        assert!(events.borrow().is_empty());
        let [switch, sites] = controls(&ui);
        if open {
            assert!(activate(&mut ui, sites, None));
        }
        assert_eq!(activate(&mut ui, switch, Some(!enabled)), readable && !open);
        assert!(!activate(&mut ui, sites, None));
        if readable {
            assert_eq!(
                events.take(),
                [format!("1|{WINDOW}|{SESSION}|{revision}|{suffix}").into_bytes()]
            );
        }
        assert!(events.borrow().is_empty());
        previous = Some([switch, sites]);
    }
}

#[test]
fn malformed_and_replayed_snapshots_clear_controls() {
    let mut ui = ui();
    let mut view =
        Transparency::mount(&mut ui, WINDOW, SESSION, |_| panic!("unexpected edit")).unwrap();
    for (i, (field, value)) in [
        ("enabled", json!(true)),
        ("enabled", json!(1)),
        ("readable", json!("false")),
        ("extra", json!(false)),
        ("window", json!(SESSION)),
        ("session", json!(WINDOW)),
        ("revision", json!(0)),
        ("version", json!(2)),
    ]
    .into_iter()
    .enumerate()
    {
        let n = i as u64 * 2 + 1;
        assert!(view.apply(n, Some(frame(n, true, true).to_string().as_bytes())));
        let mut bad = frame(n + 1, false, false);
        bad[field] = value;
        assert!(!view.apply(n + 1, Some(bad.to_string().as_bytes())));
        assert!(!view.apply(n + 1, Some(frame(n + 1, true, true).to_string().as_bytes())));
        assert!(!view.reveal(n));
        assert!(ui
            .inspect()
            .iter()
            .all(|node| node.text.is_empty() && node.label.is_empty()));
    }
}
#[test]
fn distinct_sessions_atomic_updates_and_current_heading() {
    for i in 3..=5 {
        assert!(sessions().with_transparency(id(i)).is_none());
    }
    assert!(sessions()
        .with_transparency(id(2))
        .unwrap()
        .with_transparency(id(6))
        .is_none());
    assert!(sessions()
        .with_transparency(id(2))
        .unwrap()
        .with_default_browser(id(2))
        .is_none());
    assert!(sessions()
        .with_default_browser(id(2))
        .unwrap()
        .with_transparency(id(2))
        .is_none());
    for both in [false, true] {
        let mut ui = ui();
        let mut scopes = sessions().with_transparency(id(2)).unwrap();
        if both {
            scopes = scopes.with_default_browser(id(6)).unwrap();
        }
        let mut pane = GeneralPane::mount(
            &mut ui,
            &id(1),
            scopes,
            |_| {},
            |_| panic!("unexpected edit"),
        );
        for n in 1..=4 {
            let data = groups(n);
            let refs = data.each_ref().map(Vec::as_slice);
            let default=json!({"version":1,"window":WINDOW,"session":id(6).as_str(),"revision":n,"status":"both","canOpen":true}).to_string();
            let extra = both.then_some(default.as_bytes());
            let valid = match n {
                2 => pane.apply_with_transparency(n, refs, extra, b"{}"),
                4 if both => pane.apply_with_default_browser(n, refs, default.as_bytes()),
                4 => pane.apply(n, refs),
                _ => pane.apply_with_transparency(
                    n,
                    refs,
                    extra,
                    frame(n, false, true).to_string().as_bytes(),
                ),
            };
            assert_eq!(valid, n % 2 == 1);
            assert!(!pane.reveal(n - 1, Heading::Transparency));
            assert_eq!(pane.reveal(n, Heading::Transparency), valid);
            assert!(!pane.reveal(n, Heading::Transparency));
            if valid {
                assert_eq!(
                    reveal::requests(&mut ui),
                    [reveal::target(&ui, "Web transparency")]
                );
            } else {
                assert!(ui
                    .inspect()
                    .iter()
                    .all(|node| node.text.is_empty() && node.label.is_empty()));
            }
        }
    }
}
