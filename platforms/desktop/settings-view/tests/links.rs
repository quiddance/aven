#[path = "support/menus.rs"]
pub mod menus;
#[path = "support/reveal.rs"]
mod reveal;
#[path = "support/startup.rs"]
pub mod startup;

use aven_settings_view::links::LinksSettings;
use eidos::{eidos_ui_event, style, Bytes, Ui};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const ARCHIVE: &str = "Archive inactive Glance windows after";
const HOVER: &str = "Preview links on hover";
const OPEN: &str = "Open Glance";
const SHIFT: &str = "Shift-click opens Quick View";
const MAC_SHIFT: &str = "Open Quick View when clicking links with Shift held";
type Events = Rc<RefCell<Vec<String>>>;

fn mount() -> (Ui, LinksSettings, Events) {
    let mut ui = Ui::new("Settings", "space.aven.component", 560., 400.);
    let events = Events::default();
    let output = events.clone();
    let mut group = None;
    ui.scroll(style! {height:120}, |ui| {
        group = LinksSettings::mount(ui, WINDOW, SESSION, move |bytes| {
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
        "openGlance":true,"global":false,"shortcut":"Custom ⌘G","modifier":true,
        "external":false,"archive":24,"hover":"option","shift":true,"pinned":false})
}

fn id(ui: &Ui, label: &str) -> u32 {
    ui.inspect()
        .iter()
        .find(|node| node.label == label || (label == OPEN && node.text == OPEN))
        .unwrap_or_else(|| panic!("missing {label}"))
        .id
}

fn click(ui: &mut Ui, id: u32) -> i32 {
    // SAFETY: this synthetic UI owns the synchronous event and no payload is read.
    unsafe { eidos_ui_event(ui, id, 0, Bytes::default(), 0) }
}

#[test]
fn capabilities_select_headings_and_one_focus_preserving_reveal() {
    let (mut ui, mut group, events) = mount();
    for (revision, fields, headings) in [
        (1, json!({"shift":false}), vec!["Quick View"]),
        (2, json!({"global":false}), vec!["Glance"]),
        (
            3,
            json!({"archive":720,"hover":"off"}),
            vec!["Glance", "Quick View"],
        ),
    ] {
        let mut f = json!({"version":1,"window":WINDOW,"session":SESSION,"revision":revision,"style":"windows"});
        f.as_object_mut()
            .unwrap()
            .extend(fields.as_object().unwrap().clone());
        assert!(group.apply(revision, Some(f.to_string().as_bytes())));
        let nodes = ui.inspect();
        assert_eq!(
            nodes
                .iter()
                .map(|n| n.text.as_str())
                .filter(|t| matches!(*t, "Glance" | "Quick View"))
                .collect::<Vec<_>>(),
            headings
        );
        assert!(!nodes.iter().any(|n| n.text == OPEN));
        assert_eq!(nodes.iter().any(|n| n.label == SHIFT), revision == 1);
        assert_eq!(
            nodes
                .iter()
                .any(|n| n.label == "Use the Glance shortcut in any app"),
            revision == 2
        );
        let target = reveal::target(&ui, headings[0]);
        assert!(!group.reveal(revision - 1));
        assert!(group.reveal(revision));
        assert!(!group.reveal(revision));
        assert_eq!(reveal::requests(&mut ui), [target]);
    }
    assert!(events.borrow().is_empty());
}

#[test]
fn both_styles_share_one_action_across_all_rows() {
    for (style, keys) in [("mac", "⌥⌘"), ("windows", "Control + Alt")] {
        let (mut ui, mut group, events) = mount();
        let modifier = format!("Open Glance when clicking links with {keys} held");
        for (revision, label, suffix) in [
            (1, OPEN, "openGlance|1"),
            (2, "Open Glance with Custom ⌘G in any app", "global|1"),
            (3, modifier.as_str(), "modifier|0"),
            (4, "Links from other apps open in Glance", "external|1"),
            (5, if style == "mac" { MAC_SHIFT } else { SHIFT }, "shift|0"),
            (
                6,
                if style == "mac" {
                    "Preview links that open a new tab or window from pinned tabs"
                } else {
                    "Preview new-tab or window links from pinned tabs"
                },
                "pinned|1",
            ),
        ] {
            assert!(group.apply(
                revision,
                Some(frame(revision, style).to_string().as_bytes())
            ));
            if label == OPEN {
                let nodes = ui.inspect();
                assert!(nodes.iter().any(|n| n.text
                    == "A small window for quick lookups. Move it into a Space to keep it."));
                #[cfg(target_vendor = "apple")]
                assert_eq!(
                    nodes
                        .iter()
                        .any(|n| n.text == "link:macwindow.on.rectangle" && n.label.is_empty()),
                    style == "mac"
                );
            }
            let control = id(&ui, label);
            let button = id(&ui, OPEN);
            let hover = id(&ui, HOVER);
            if label == OPEN {
                assert_eq!(click(&mut ui, button), 1);
            } else {
                assert!(ui.inspect().iter().any(|n| n.text == label));
                assert!(startup::toggle(&mut ui, control, suffix.ends_with('1')));
            }
            click(&mut ui, button);
            menus::pick(&mut ui, hover, 0);
            assert!(!group.reveal(revision));
            assert_eq!(
                events.take(),
                [format!("1|{WINDOW}|{SESSION}|{revision}|{suffix}")]
            );
        }
    }
}

#[test]
fn menu_keys_are_portable_and_pending_selections_block_reveal() {
    for style in ["mac", "windows"] {
        let (mut ui, mut group, events) = mount();
        let mut revision = 0;
        for (title, field, options) in [
            (
                ARCHIVE,
                "archive",
                &["0", "1", "6", "12", "24", "168", "720"][..],
            ),
            (
                HOVER,
                "hover",
                &["shift", "option", "control", "command", "off"][..],
            ),
        ] {
            for (index, key) in options.iter().enumerate() {
                revision += 1;
                let mut f = frame(revision, style);
                f["archive"] = json!(if *key == "0" { 1 } else { 0 });
                f["hover"] = json!(if *key == "off" { "shift" } else { "off" });
                assert!(group.apply(revision, Some(f.to_string().as_bytes())));
                let menu = id(&ui, title);
                let toggle = id(&ui, if style == "mac" { MAC_SHIFT } else { SHIFT });
                eidos::batch(|| {
                    assert!(menus::pick(&mut ui, menu, index as u32));
                    assert!(!group.reveal(revision));
                });
                assert!(!startup::toggle(&mut ui, toggle, false));
                assert_eq!(
                    events.take(),
                    [format!("1|{WINDOW}|{SESSION}|{revision}|{field}|{key}")]
                );
            }
        }
    }
}

#[test]
fn stale_malformed_or_cleared_frames_revoke_every_row() {
    let (mut ui, mut group, events) = mount();
    let mut invalid = vec![
        ("window", json!(SESSION)),
        ("session", json!(WINDOW)),
        ("version", json!(2)),
        ("revision", json!(0)),
        ("style", json!("linux")),
        ("extra", json!(true)),
        ("shortcut", json!(" ")),
        ("shortcut", json!("a\nb")),
        ("shortcut", json!("é".repeat(65))),
        ("archive", json!("24")),
        ("archive", json!(2)),
        ("hover", json!("alt")),
        ("openGlance", json!(false)),
        ("websites", json!(false)),
        ("traffic", json!(false)),
        ("websites", json!(1)),
        ("traffic", json!("true")),
        ("global", json!(1)),
    ];
    invalid.extend(
        [
            "openGlance",
            "websites",
            "traffic",
            "global",
            "shortcut",
            "modifier",
            "external",
            "archive",
            "hover",
            "shift",
            "pinned",
        ]
        .map(|key| (key, Value::Null)),
    );
    let mut revision = 0;
    for (key, value) in invalid {
        revision += 1;
        assert!(group.apply(
            revision,
            Some(frame(revision, "mac").to_string().as_bytes())
        ));
        let button = id(&ui, OPEN);
        let toggle = id(&ui, MAC_SHIFT);
        let menu = id(&ui, ARCHIVE);
        revision += 1;
        let mut f = frame(revision, "mac");
        f[key] = value;
        assert!(
            !group.apply(revision, Some(f.to_string().as_bytes())),
            "{key}"
        );
        assert!(!group.reveal(revision - 1));
        assert!(!group.apply(
            revision,
            Some(frame(revision, "mac").to_string().as_bytes())
        ));
        assert!(!ui
            .inspect()
            .iter()
            .any(|n| n.text == OPEN || n.label == MAC_SHIFT || n.label == ARCHIVE));
        revision += 1;
        assert!(group.apply(
            revision,
            Some(frame(revision, "windows").to_string().as_bytes())
        ));
        click(&mut ui, button);
        startup::toggle(&mut ui, toggle, false);
        menus::pick(&mut ui, menu, 0);
        revision += 1;
        assert!(!group.apply(revision, None));
    }
    let mut orphan = frame(revision + 1, "mac");
    orphan.as_object_mut().unwrap().remove("global");
    assert!(!group.apply(revision + 1, Some(orphan.to_string().as_bytes())));
    let blank =
        json!({"version":1,"window":WINDOW,"session":SESSION,"revision":revision+2,"style":"mac"});
    assert!(!group.apply(revision + 2, Some(blank.to_string().as_bytes())));
    assert!(events.borrow().is_empty());
}

#[test]
fn replacing_or_dropping_the_owner_retires_queued_menu_edits() {
    let (mut ui, mut group, events) = mount();
    assert!(group.apply(1, Some(frame(1, "mac").to_string().as_bytes())));
    let menu = id(&ui, HOVER);
    let button = id(&ui, OPEN);
    eidos::batch(|| {
        assert!(menus::pick(&mut ui, menu, 2));
        assert!(group.apply(2, Some(frame(2, "mac").to_string().as_bytes())));
        click(&mut ui, button);
    });
    assert!(group.reveal(2));
    let archive = id(&ui, ARCHIVE);
    eidos::batch(|| {
        assert!(menus::pick(&mut ui, archive, 0));
        drop(group);
    });
    assert!(events.borrow().is_empty());
}

#[test]
fn unavailable_global_registration_keeps_the_off_switch_visible_but_inert() {
    let (mut ui, mut group, events) = mount();
    let mut data = frame(1, "windows");
    data["globalDisabled"] = json!(true);
    assert!(group.apply(1, Some(&serde_json::to_vec(&data).unwrap())));
    let control = id(&ui, "Open Glance with Custom ⌘G in any app");
    assert!(!startup::toggle(&mut ui, control, true));
    assert!(events.borrow().is_empty());
    data["global"] = json!(true);
    data["revision"] = json!(2);
    assert!(!group.apply(2, Some(&serde_json::to_vec(&data).unwrap())));
    data.as_object_mut().unwrap().remove("globalDisabled");
    data["revision"] = json!(3);
    assert!(group.apply(3, Some(&serde_json::to_vec(&data).unwrap())));
    let current = id(&ui, "Open Glance with Custom ⌘G in any app");
    assert!(startup::toggle(&mut ui, current, false));
    assert_eq!(events.take(), [format!("1|{WINDOW}|{SESSION}|3|global|0")]);
}

#[test]
fn routing_launchers_follow_the_available_destinations_and_share_one_action() {
    for (style, websites, traffic) in [
        ("mac", "Website Profiles…", "Traffic Control…"),
        ("windows", "Website Profiles", "Manage Traffic Control"),
    ] {
        let mac = style == "mac";
        let (mut ui, mut group, events) = mount();
        let mut both = frame(1, style);
        both["websites"] = json!(true);
        both["traffic"] = json!(true);
        assert!(group.apply(1, Some(both.to_string().as_bytes())));
        let nodes = ui.inspect();
        let headings = nodes
            .iter()
            .map(|n| n.text.as_str())
            .filter(|text| {
                matches!(
                    *text,
                    "Glance"
                        | "Quick View"
                        | "Website Profiles"
                        | "Traffic Control"
                        | "Link routing"
                )
            })
            .collect::<Vec<_>>();
        assert_eq!(
            headings,
            if mac {
                vec!["Glance", "Quick View", "Link routing"]
            } else {
                vec![
                    "Glance",
                    "Quick View",
                    "Website Profiles",
                    "Traffic Control",
                ]
            }
        );
        assert_eq!(
            nodes.iter().filter(|n| n.text == "Manage").count(),
            if mac { 0 } else { 2 }
        );
        assert!(nodes.iter().any(|n| n.text
            == if mac {
                "Choose which profile opens each website."
            } else {
                "Open websites with a specific browsing profile"
            }));
        assert!(nodes.iter().any(|n| n.text
            == if mac {
                "Choose which Space receives links from other apps."
            } else {
                "Route links from other apps to Spaces"
            }));
        assert_eq!(
            nodes
                .iter()
                .any(|n| n.text.starts_with("Traffic Control rules take priority")),
            mac
        );
        assert_eq!(
            nodes
                .iter()
                .any(|n| n.text.starts_with("Rules match the exact website host")),
            !mac
        );
        let site = id(&ui, websites);
        let route = id(&ui, traffic);
        let open = id(&ui, OPEN);
        assert_eq!(click(&mut ui, site), 1);
        click(&mut ui, route);
        click(&mut ui, open);
        assert_eq!(
            events.take(),
            [format!("1|{WINDOW}|{SESSION}|1|routing|websites")]
        );

        let only = |revision: u64, key: &str| {
            let mut data = json!({"version":1,"window":WINDOW,"session":SESSION,"revision":revision,"style":style});
            data[key] = json!(true);
            data.to_string()
        };
        assert!(group.apply(2, Some(only(2, "websites").as_bytes())));
        assert!(!ui
            .inspect()
            .iter()
            .any(|n| n.label == traffic || n.text.starts_with("Traffic Control rules")));
        let stale = id(&ui, websites);
        eidos::batch(|| {
            assert!(group.apply(3, Some(only(3, "traffic").as_bytes())));
            click(&mut ui, stale);
        });
        assert!(events.borrow().is_empty());
        assert!(!ui.inspect().iter().any(
            |n| n.label == websites || n.text.starts_with("Rules match the exact website host")
        ));
        let target = reveal::target(
            &ui,
            if mac {
                "Link routing"
            } else {
                "Traffic Control"
            },
        );
        assert!(group.reveal(3));
        assert_eq!(reveal::requests(&mut ui), [target]);
        let current = id(&ui, traffic);
        assert_eq!(click(&mut ui, current), 1);
        assert_eq!(
            events.take(),
            [format!("1|{WINDOW}|{SESSION}|3|routing|traffic")]
        );
    }
}
