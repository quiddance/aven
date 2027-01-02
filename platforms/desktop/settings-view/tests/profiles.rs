#[path = "support/menus.rs"]
pub mod menus;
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

const ENGINE: &str = "Search engine";
const MANAGE: &str = "Manage search engines";
const SUGGESTIONS: &str = "Include search engine suggestions";

fn search_frame(revision: u64, style: &str) -> Value {
    let mut f = frame(revision, style);
    f["engines"] = json!(["Same name", "Same name", "Other"]);
    f["selected"] = json!(1);
    f["manage"] = json!(true);
    f["suggestions"] = json!(false);
    f
}

#[test]
fn search_uses_indices_and_consumes_the_entire_profile_revision() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, events) = mount();
        for (revision, suffix) in [
            (1, "engine|0"),
            (2, "engine|2"),
            (3, "suggestions|1"),
            (4, "suggestions|0"),
            (5, "manage|open"),
            (6, "folder|choose"),
        ] {
            let mut f = search_frame(revision, style);
            f["suggestions"] = json!(revision == 4);
            assert!(view.apply(revision, Some(f.to_string().as_bytes())));
            let [engine, manage, suggestions, folder] =
                [ENGINE, MANAGE, SUGGESTIONS, FOLDER].map(|label| id(&ui, label));
            let nodes = ui.inspect();
            let downloads = if style == "mac" {
                "Tabs and downloads"
            } else {
                "Downloads"
            };
            assert_eq!(
                nodes
                    .iter()
                    .map(|n| n.text.as_str())
                    .filter(|&title| ["Search", downloads, "Browsing data"].contains(&title))
                    .collect::<Vec<_>>(),
                ["Search", downloads, "Browsing data"]
            );
            assert!(nodes.iter().any(|n| n.text == "Search Settings…"));
            assert!(events.borrow().is_empty());
            match revision {
                1 | 2 => eidos::batch(|| {
                    assert!(menus::pick(
                        &mut ui,
                        engine,
                        if revision == 1 { 0 } else { 2 }
                    ));
                    assert!(!view.reveal(revision));
                }),
                3 | 4 => assert!(startup::toggle(&mut ui, suggestions, revision == 3)),
                5 => assert_eq!(click(&mut ui, manage), 1),
                _ => assert_eq!(click(&mut ui, folder), 1),
            }
            click(&mut ui, folder);
            click(&mut ui, manage);
            menus::pick(&mut ui, engine, 2);
            assert!(!view.reveal(revision));
            assert_eq!(
                events.take(),
                [format!("1|{WINDOW}|{SESSION}|{revision}|{suffix}")]
            );
        }
    }
}

#[test]
fn standalone_search_rows_omit_unavailable_actions_and_reveal_once() {
    let (mut ui, mut view, events) = mount();
    for (revision, fields, label) in [
        (1, json!({"engines":["One"],"selected":0}), ENGINE),
        (2, json!({"suggestions":false}), SUGGESTIONS),
        (3, json!({"manage":true}), MANAGE),
    ] {
        let mut f = json!({"version":1,"window":WINDOW,"session":SESSION,"revision":revision,"style":"mac"});
        f.as_object_mut()
            .unwrap()
            .extend(fields.as_object().unwrap().clone());
        assert!(view.apply(revision, Some(f.to_string().as_bytes())));
        for key in [ENGINE, MANAGE, SUGGESTIONS, FOLDER, ASK, PRIVACY] {
            assert_eq!(ui.inspect().iter().any(|n| n.label == key), label == key);
        }
        let target = reveal::target(&ui, "Search");
        assert!(view.reveal(revision));
        assert!(!view.reveal(revision));
        assert_eq!(reveal::requests(&mut ui), [target]);
    }
    assert!(events.borrow().is_empty());
}

#[test]
fn profile_frame_bounds_admit_the_last_index_and_reject_one_more_byte() {
    let (mut ui, mut view, events) = mount();
    let large = |revision: u64, size: usize| {
        let mut f = search_frame(revision, "windows");
        f["engines"] = json!(vec!["x".repeat(255); 256]);
        f["selected"] = json!(255);
        let mut data = serde_json::to_vec(&f).unwrap();
        assert!(data.len() <= size);
        data.resize(size, b' ');
        data
    };
    assert!(view.apply(1, Some(&large(1, 128 * 1024))));
    let engine = id(&ui, ENGINE);
    menus::pick(&mut ui, engine, 255);
    assert!(events.borrow().is_empty());
    assert!(menus::pick(&mut ui, engine, 254));
    assert_eq!(
        events.take(),
        [format!("1|{WINDOW}|{SESSION}|1|engine|254")]
    );
    assert!(!view.apply(2, Some(&large(2, 128 * 1024 + 1))));
}

#[test]
fn invalid_search_data_and_refresh_revoke_queued_actions() {
    let (mut ui, mut view, events) = mount();
    let mut revision = 0;
    for patch in [
        json!({"engines":["Missing index"]}),
        json!({"selected":0}),
        json!({"engines":[],"selected":0}),
        json!({"engines":["A"],"selected":1}),
        json!({"engines":["A"],"selected":-1}),
        json!({"engines":["A"],"selected":null}),
        json!({"engines":null,"selected":0}),
        json!({"engines":[" "],"selected":0}),
        json!({"engines":["A","bad\nname"],"selected":0}),
        json!({"engines":["é".repeat(128)],"selected":0}),
        json!({"engines":vec!["A";257],"selected":0}),
        json!({"manage":false}),
        json!({"manage":null}),
        json!({"suggestions":null}),
        json!({"suggestions":1}),
    ] {
        revision += 1;
        assert!(view.apply(
            revision,
            Some(search_frame(revision, "mac").to_string().as_bytes())
        ));
        let [engine, manage, suggestions] =
            [ENGINE, MANAGE, SUGGESTIONS].map(|label| id(&ui, label));
        revision += 1;
        let mut f = frame(revision, "mac");
        f.as_object_mut()
            .unwrap()
            .extend(patch.as_object().unwrap().clone());
        eidos::batch(|| {
            assert!(menus::pick(&mut ui, engine, 0));
            assert!(!view.apply(revision, Some(f.to_string().as_bytes())));
        });
        assert!(!view.reveal(revision - 1));
        revision += 1;
        assert!(view.apply(
            revision,
            Some(search_frame(revision, "windows").to_string().as_bytes())
        ));
        menus::pick(&mut ui, engine, 2);
        click(&mut ui, manage);
        startup::toggle(&mut ui, suggestions, true);
        assert!(events.borrow().is_empty());
    }
}

const PROVIDERS: &str = "Command bar search providers";

#[test]
fn provider_list_is_optional_and_removal_uses_only_the_visible_index() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, events) = mount();
        let hint = if style == "mac" {
            "Type a provider’s name in the command bar, then press Tab to search with it."
        } else {
            "Type a provider's name in the command bar, then press Tab to search with it."
        };
        let empty = json!({"version":1,"window":WINDOW,"session":SESSION,"revision":1,
                           "style":style,"customProviders":[]});
        assert!(view.apply(1, Some(empty.to_string().as_bytes())));
        let nodes = ui.inspect();
        assert_eq!(nodes.iter().filter(|n| n.text == PROVIDERS).count(), 1);
        assert!(nodes.iter().any(|n| n.text == hint));
        assert!(!nodes
            .iter()
            .any(|n| n.text == "Search" || n.label.starts_with("Remove ")));

        for label in ["Provider name", "Provider query URL", "Add Provider"] {
            assert!(!nodes.iter().any(|n| n.label == label));
        }

        let mut f = search_frame(2, style);
        let a = "https://example.org/?q={query}";
        let b = "https://example.org/%s";
        f["customProviders"] = json!([{"name":"Same","queryURL":a},{"name":"Same","queryURL":b}]);
        assert!(view.apply(2, Some(f.to_string().as_bytes())));
        let nodes = ui.inspect();
        let downloads = if style == "mac" {
            "Tabs and downloads"
        } else {
            "Downloads"
        };
        let headings = ["Search", PROVIDERS, downloads, "Browsing data"];
        assert_eq!(
            nodes
                .iter()
                .map(|n| n.text.as_str())
                .filter(|s| headings.contains(s))
                .collect::<Vec<_>>(),
            headings
        );
        assert_eq!(nodes.iter().filter(|n| n.text == "Same").count(), 2);
        assert_eq!(
            nodes
                .iter()
                .map(|n| n.text.as_str())
                .filter(|s| [a, b].contains(s))
                .collect::<Vec<_>>(),
            [a, b]
        );
        let buttons: Vec<_> = nodes
            .iter()
            .filter(|n| n.label == "Remove Same")
            .map(|n| n.id)
            .collect();
        assert_eq!(buttons.len(), 2);
        let folder = id(&ui, FOLDER);
        assert_eq!(click(&mut ui, buttons[1]), 1);
        click(&mut ui, buttons[0]);
        click(&mut ui, folder);
        assert_eq!(
            events.take(),
            [format!("1|{WINDOW}|{SESSION}|2|removeProvider|1")]
        );

        f["revision"] = json!(3);
        assert!(view.apply(3, Some(f.to_string().as_bytes())));
        let stale = ui
            .inspect()
            .iter()
            .find(|n| n.label == "Remove Same")
            .unwrap()
            .id;
        assert!(view.apply(4, Some(search_frame(4, style).to_string().as_bytes())));
        assert!(!ui
            .inspect()
            .iter()
            .any(|n| n.text == PROVIDERS || n.text == hint || n.label == "Remove Same"));
        click(&mut ui, stale);
        assert!(events.borrow().is_empty());
    }
}

#[test]
fn malformed_providers_revoke_the_whole_presentation() {
    let (mut ui, mut view, events) = mount();
    let valid = json!({"name":"One","queryURL":"https://example.org/%s"});
    let mut rows = vec![valid.clone(); 256];
    rows[255] = json!({"name":"x".repeat(255),"queryURL":"é".repeat(8192)});
    let mut f = frame(1, "windows");
    f["customProviders"] = json!(rows);
    assert!(view.apply(1, Some(f.to_string().as_bytes())));
    let last = id(&ui, &format!("Remove {}", "x".repeat(255)));
    assert_eq!(click(&mut ui, last), 1);
    assert_eq!(
        events.take(),
        [format!("1|{WINDOW}|{SESSION}|1|removeProvider|255")]
    );
    let mut revision = 1;
    for invalid in [
        json!(null),
        json!({}),
        json!([["One", "address"]]),
        json!([{"name":"One"}]),
        json!([{"name":"One","queryURL":"address","id":0}]),
        json!([{"name":" ","queryURL":"address"}]),
        json!([{"name":"One\n","queryURL":"address"}]),
        json!([{"name":"é".repeat(128),"queryURL":"address"}]),
        json!([{"name":"One","queryURL":" "}]),
        json!([{"name":"One","queryURL":"bad\ttext"}]),
        json!([{"name":"One","queryURL":"x".repeat(16385)}]),
        json!(vec![valid.clone(); 257]),
    ] {
        revision += 1;
        let mut f = frame(revision, "mac");
        f["customProviders"] = json!([valid]);
        assert!(view.apply(revision, Some(f.to_string().as_bytes())));
        let stale = id(&ui, "Remove One");
        revision += 1;
        f["revision"] = json!(revision);
        f["customProviders"] = invalid;
        assert!(!view.apply(revision, Some(f.to_string().as_bytes())));
        click(&mut ui, stale);
        assert!(!ui
            .inspect()
            .iter()
            .any(|n| n.label == FOLDER || n.label == "Remove One"));
        assert!(events.borrow().is_empty());
    }
}
