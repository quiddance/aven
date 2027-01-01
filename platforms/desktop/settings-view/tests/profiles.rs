#[path = "support/reveal.rs"]
mod reveal;
#[path = "support/startup.rs"]
pub mod startup;

use aven_settings_view::profiles::ProfileControls;
use eidos::{eidos_ui_event, style, Bytes, Ui};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const ASK: &str = "Ask where to save each download";
const FOLDER: &str = "Choose download location";
const PRIVACY: &str = "Privacy and Security";
type Events = Rc<RefCell<Vec<String>>>;

fn mount() -> (Ui, ProfileControls, Events) {
    let mut ui = Ui::new("Settings", "space.aven.component", 560., 400.);
    let events = Events::default();
    let output = events.clone();
    let mut group = None;
    ui.scroll(style! {height:120}, |ui| {
        group = ProfileControls::mount(ui, WINDOW, SESSION, move |bytes| {
            output
                .borrow_mut()
                .push(String::from_utf8(bytes.to_vec()).unwrap())
        });
    });
    ui.on_snapshot(|_| Ok(()));
    (ui, group.unwrap(), events)
}

fn frame(revision: u64, style: &str) -> Value {
    json!({"version":1,"window":WINDOW,"session":SESSION,"revision":revision,"style":style,
        "ask":false,"folder":"Synthetic","pages":true})
}

fn id(ui: &Ui, label: &str) -> u32 {
    let nodes = ui.inspect();
    let mut matching = nodes.iter().filter(|n| n.label == label);
    let id = matching
        .next()
        .unwrap_or_else(|| panic!("missing {label}"))
        .id;
    assert!(matching.next().is_none());
    id
}

fn click(ui: &mut Ui, id: u32) -> i32 {
    // SAFETY: synchronous click without a payload on this owned UI.
    unsafe { eidos_ui_event(ui, id, 0, Bytes::default(), 0) }
}

#[test]
fn both_styles_emit_only_the_scoped_request_once() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, events) = mount();
        let mac = style == "mac";
        for (revision, label, suffix) in [
            (1, ASK, "ask|1"),
            (2, ASK, "ask|0"),
            (3, FOLDER, "folder|choose"),
            (4, PRIVACY, "page|privacy"),
            (5, "Third-Party Cookies", "page|cookies"),
            (
                6,
                if mac { "Password Manager" } else { "Passwords" },
                "page|passwords",
            ),
            (
                7,
                if mac {
                    "More Payment Methods"
                } else {
                    "Credit Cards"
                },
                "page|payments",
            ),
            (8, "Notifications", "page|notifications"),
            (
                9,
                if mac {
                    "Clear Other Browsing Data"
                } else {
                    "Clear Chromium Browsing Data"
                },
                "page|clearData",
            ),
        ] {
            let mut f = frame(revision, style);
            f["ask"] = json!(revision == 2);
            assert!(view.apply(revision, Some(f.to_string().as_bytes())));
            let nodes = ui.inspect();
            assert_eq!(
                nodes.iter().filter(|n| n.text == "Open").count(),
                if mac { 0 } else { 6 }
            );
            assert!(nodes.iter().any(|n| n.text == "Synthetic"));
            assert!(nodes
                .iter()
                .any(|n| n.text == label || (label == FOLDER && n.text == "Download location")));
            #[cfg(target_vendor = "apple")]
            if mac {
                for symbol in [
                    "lock.fill",
                    "lock.shield",
                    "key.fill",
                    "creditcard.fill",
                    "bell.fill",
                    "trash",
                    "arrow.right",
                ] {
                    assert_eq!(
                        nodes
                            .iter()
                            .filter(
                                |n| n.text.ends_with(&format!(":{symbol}")) && n.label.is_empty()
                            )
                            .count(),
                        if symbol == "arrow.right" { 6 } else { 1 }
                    );
                }
            }
            let control = id(&ui, label);
            let choose = id(&ui, FOLDER);
            let ask = id(&ui, ASK);
            assert!(events.borrow().is_empty());
            if label == ASK {
                assert!(startup::toggle(&mut ui, control, revision == 1));
            } else {
                assert_eq!(click(&mut ui, control), 1);
            }
            click(&mut ui, choose);
            startup::toggle(&mut ui, ask, true);
            assert!(!view.reveal(revision));
            assert_eq!(
                events.take(),
                [format!("1|{WINDOW}|{SESSION}|{revision}|{suffix}")]
            );
        }
    }
}

#[test]
fn every_capability_subset_has_only_its_headings_and_one_reveal() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, events) = mount();
        let downloads = if style == "mac" {
            "Tabs and downloads"
        } else {
            "Downloads"
        };
        for mask in 1..=7 {
            let mut f = frame(mask, style);
            f["folder"] = json!("Choose…");
            for (bit, key) in [(1, "ask"), (2, "folder"), (4, "pages")] {
                if mask & bit == 0 {
                    f.as_object_mut().unwrap().remove(key);
                }
            }
            assert!(view.apply(mask, Some(f.to_string().as_bytes())));
            let nodes = ui.inspect();
            for (bit, label) in [(1, ASK), (2, FOLDER), (4, PRIVACY)] {
                assert_eq!(nodes.iter().any(|n| n.label == label), mask & bit != 0);
            }
            assert_eq!(nodes.iter().any(|n| n.text == "Choose…"), mask & 2 != 0);
            assert_eq!(nodes.iter().any(|n| n.text == downloads), mask & 3 != 0);
            assert_eq!(
                nodes.iter().filter(|n| n.text == "Browsing data").count(),
                usize::from(mask & 4 != 0)
            );
            let target = reveal::target(
                &ui,
                if mask & 3 != 0 {
                    downloads
                } else {
                    "Browsing data"
                },
            );
            assert!(!view.reveal(mask - 1));
            assert!(view.reveal(mask));
            assert!(!view.reveal(mask));
            assert_eq!(reveal::requests(&mut ui), [target]);
        }
        assert!(events.borrow().is_empty());
    }
}

#[test]
fn invalid_or_replayed_profiles_retire_old_input() {
    let (mut ui, mut view, events) = mount();
    let mut invalid = vec![
        ("window", json!(SESSION)),
        ("session", json!(WINDOW)),
        ("revision", json!(0)),
        ("version", json!(2)),
        ("style", json!("other")),
        ("pages", json!(false)),
        ("ask", json!(1)),
        ("extra", json!(true)),
        ("pages", Value::Null),
        ("folder", Value::Null),
        ("ask", Value::Null),
        ("folder", json!("é".repeat(128))),
    ];
    invalid.extend(
        [
            " ",
            ".",
            "..",
            "a/b",
            "C:Downloads",
            "file:Downloads",
            "a\\b",
            "a\nb",
        ]
        .map(|name| ("folder", json!(name))),
    );
    let mut revision = 0;
    for (key, value) in invalid {
        revision += 1;
        assert!(view.apply(
            revision,
            Some(frame(revision, "mac").to_string().as_bytes())
        ));
        let old = [ASK, FOLDER, PRIVACY].map(|label| id(&ui, label));
        revision += 1;
        let mut f = frame(revision, "mac");
        f[key] = value;
        assert!(!view.apply(revision, Some(f.to_string().as_bytes())));
        assert!(!view.apply(
            revision,
            Some(frame(revision, "mac").to_string().as_bytes())
        ));
        assert!(!view.reveal(revision - 1));
        revision += 1;
        assert!(view.apply(
            revision,
            Some(frame(revision, "windows").to_string().as_bytes())
        ));
        startup::toggle(&mut ui, old[0], true);
        click(&mut ui, old[1]);
        click(&mut ui, old[2]);
        assert!(!view.apply(revision + 1, None));
        revision += 1;
    }
    let blank =
        json!({"window":WINDOW,"session":SESSION,"version":1,"revision":revision+1,"style":"mac"});
    assert!(!view.apply(revision + 1, Some(blank.to_string().as_bytes())));
    assert!(events.borrow().is_empty());
}
