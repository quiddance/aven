#[path = "support/menus.rs"]
pub mod menus;
#[path = "support/profile_menu.rs"]
mod profile_menu;
#[path = "support/startup.rs"]
pub mod startup;
use aven_settings_view::panes::{Pane, PaneSessions, SettingsPanes};
use aven_settings_view::{Action, Intent, SettingsView};
use eidos::{batch, eidos_ui_event, eidos_ui_updates, Bytes, Commands, Ui};
use serde_json::{json, Value};
use startup::{named_switches, toggle};
use std::{cell::RefCell, rc::Rc};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";

fn fixtures() -> Vec<Value> {
    serde_json::from_str(include_str!("fixtures/navigation-v1.json")).unwrap()
}

fn mount() -> (Ui, SettingsView, Rc<RefCell<Vec<Intent>>>) {
    let mut ui = Ui::new("Settings", "space.aven.component", 320., 740.);
    let events = Rc::new(RefCell::new(Vec::new()));
    let output = events.clone();
    let view = SettingsView::mount(&mut ui, WINDOW, SESSION, move |i| {
        output.borrow_mut().push(i)
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, events)
}

fn apply(view: &mut SettingsView, frame: &Value) -> bool {
    view.apply(
        frame["revision"].as_u64().unwrap(),
        Some(&serde_json::to_vec(frame).unwrap()),
    )
}

fn node(ui: &Ui, label: &str) -> u32 {
    ui.inspect()
        .into_iter()
        .find(|n| n.label == label)
        .unwrap()
        .id
}

fn click(ui: &mut Ui, id: u32) {
    // SAFETY: the UI and empty click payload live throughout synchronous dispatch on this thread.
    unsafe {
        eidos_ui_event(
            ui,
            id,
            0,
            Bytes {
                data: b"".as_ptr(),
                len: 0,
            },
            0,
        );
    }
}

fn selection_updates(ui: &mut Ui) -> Vec<(u32, bool)> {
    let mut commands = Commands::default();
    let mut changes = Vec::new();
    // SAFETY: copy scalar list-item updates before any further call on this owned UI.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        if commands.len > 0 {
            for cmd in std::slice::from_raw_parts(commands.data, commands.len) {
                if cmd.op == 35 {
                    changes.push((cmd.id, cmd.checked != 0));
                }
            }
        }
    }
    changes
}

#[test]
fn both_hosts_keep_owner_order_labels_selection_and_action_bytes() {
    let fixtures = fixtures();
    assert_eq!(fixtures.len(), 2);
    for fixture in fixtures {
        let (mut ui, mut view, events) = mount();
        let frame = &fixture["frame"];
        assert!(apply(&mut view, frame));
        let mut expected = Vec::new();
        for row in frame["rows"].as_array().unwrap() {
            if let Some(group) = row["group"].as_str() {
                if !expected.contains(&group) {
                    expected.push(group);
                }
            }
            expected.push(row["title"].as_str().unwrap());
        }
        expected.push(frame["back"].as_str().unwrap());
        let text: Vec<_> = ui
            .inspect()
            .into_iter()
            .filter_map(|n| (!n.text.is_empty()).then_some(n.text))
            .collect();
        assert_eq!(text, expected);
        let main = node(&ui, "General");
        assert!(selection_updates(&mut ui).contains(&(main, true)));
        let icon = frame["rows"]
            .as_array()
            .unwrap()
            .iter()
            .find(|r| r["id"] == 10)
            .unwrap();
        for (title, key, action) in [
            (&frame["back"], "back", Action::BackToGeneral),
            (&icon["title"], "selectIcon", Action::Select(10)),
        ] {
            let id = node(&ui, title.as_str().unwrap());
            click(&mut ui, id);
            let event = events.borrow_mut().pop().unwrap();
            assert!(event.action() == action);
            assert_eq!(event.wire(), fixture[key].as_str().unwrap().as_bytes());
        }
    }
}

#[test]
fn retained_controls_update_labels_selection_admission_and_retire_missing_targets() {
    let (mut ui, mut view, events) = mount();
    let mut frame = fixtures()[0]["frame"].clone();
    assert!(apply(&mut view, &frame));
    let account = node(&ui, "Identity 🗝");
    let general = node(&ui, "General");
    let back = node(&ui, "Back to General");
    selection_updates(&mut ui);
    frame["revision"] = json!(2);
    frame["rows"][1]["title"] = json!("Offline");
    frame["selected"] = json!(2);
    frame.as_object_mut().unwrap().remove("back");
    batch(|| {
        assert!(apply(&mut view, &frame));
        click(&mut ui, account);
        click(&mut ui, back);
    });
    assert!(events.borrow().is_empty());
    assert_eq!(node(&ui, "Offline"), account);
    let changed = selection_updates(&mut ui);
    assert!(changed.contains(&(account, true)) && changed.contains(&(general, false)));
    click(&mut ui, account);
    assert_eq!(
        events.borrow_mut().pop().unwrap().wire(),
        format!("1|{WINDOW}|{SESSION}|2|2").as_bytes()
    );
    frame["revision"] = json!(3);
    frame["enabled"] = json!(false);
    assert!(apply(&mut view, &frame));
    click(&mut ui, account);
    frame["revision"] = json!(4);
    frame["enabled"] = json!(true);
    frame["rows"].as_array_mut().unwrap().remove(1);
    frame["selected"] = json!(1);
    assert!(apply(&mut view, &frame));
    click(&mut ui, account);
    click(&mut ui, back);
    assert!(events.borrow().is_empty());
    assert_eq!(node(&ui, "General"), general);
    assert!(!ui.inspect().iter().any(|n| n.label == "Offline"));
    drop(view);
    click(&mut ui, general);
    assert!(events.borrow().is_empty());
}

#[test]
fn malformed_cross_scope_and_missing_updates_clear_and_cannot_replay() {
    let (mut ui, mut view, events) = mount();
    let mut frame = fixtures()[1]["frame"].clone();
    let bad = [
        ("/window", json!(SESSION)),
        ("/session", json!(WINDOW)),
        ("/version", json!(2)),
        ("/selected", json!(2)),
        ("/selected", json!(3)),
        ("/back", json!("")),
        ("/rows/1/title", json!("bad\0label")),
        ("/rows/2/group", json!("App")),
        ("/rows/2/id", json!(3)),
        ("/rows/0/id", json!(12)),
        ("/enabled", json!(1)),
    ];
    let mut rev = 0;
    for (path, value) in bad {
        rev += 1;
        frame["revision"] = json!(rev);
        assert!(apply(&mut view, &frame));
        let old = node(&ui, "General");
        rev += 1;
        frame["revision"] = json!(rev);
        let mut invalid = frame.clone();
        *invalid.pointer_mut(path).unwrap() = value;
        assert!(!apply(&mut view, &invalid));
        assert!(!apply(&mut view, &frame));
        click(&mut ui, old);
        assert!(events.borrow().is_empty());
        assert!(ui
            .inspect()
            .iter()
            .all(|n| n.label.is_empty() && n.text.is_empty()));
    }
    frame["revision"] = json!(rev + 1);
    assert!(apply(&mut view, &frame));
    let old = node(&ui, "Privacy");
    frame["revision"] = json!(rev + 3);
    batch(|| {
        assert!(!view.apply(rev + 2, None));
        assert!(apply(&mut view, &frame));
        click(&mut ui, old);
    });
    assert_ne!(old, node(&ui, "Privacy"));
    assert!(events.borrow().is_empty());
    assert!(!view.apply(rev + 4, Some(&serde_json::to_vec(&frame).unwrap())));
    assert!(!apply(&mut view, &frame));
}

#[path = "support/general.rs"]
mod general;

#[test]
fn composition_rejects_session_collisions_before_mounting() {
    use general::{id, sessions};
    let mut ui = Ui::new("Settings", "space.aven.component", 880., 720.);
    let before = ui.inspect().len();
    for (nav, links, auto) in [
        (2, 2, 8),
        (3, 6, 8),
        (2, 4, 8),
        (2, 5, 8),
        (7, 6, 8),
        (2, 7, 8),
        (2, 6, 2),
        (2, 6, 3),
        (2, 6, 6),
        (2, 6, 7),
        (2, 6, 9),
        (2, 6, 10),
    ] {
        assert!(SettingsPanes::mount(
            &mut ui,
            &id(1),
            PaneSessions {
                navigation: id(nav),
                general: sessions(),
                links: id(links),
                profiles: id(7),
                autofill: id(auto),
                shortcuts: id(9),
                protection: id(10),
            },
            |_| panic!()
        )
        .is_none());
        assert_eq!(ui.inspect().len(), before);
    }
}

#[test]
fn disabled_mismatched_and_replayed_sections_retire_controls() {
    use general::{id, sessions};
    let mut ui = Ui::new("Settings", "space.aven.component", 880., 720.);
    let received = Rc::new(RefCell::new(Vec::new()));
    let output = received.clone();
    let mut view = SettingsPanes::mount(
        &mut ui,
        &id(1),
        PaneSessions {
            navigation: id(2),
            general: sessions(),
            links: id(6),
            profiles: id(7),
            autofill: id(8),
            shortcuts: id(9),
            protection: id(10),
        },
        move |wire| {
            output.borrow_mut().push(wire.to_vec());
        },
    )
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    let nav = |revision, section, enabled| {
        let mut frame = fixtures()[0]["frame"].take();
        frame.as_object_mut().unwrap().remove("back");
        frame["selected"] = json!(section);
        frame["revision"] = json!(revision);
        frame["enabled"] = json!(enabled);
        serde_json::to_vec(&frame).unwrap()
    };
    let publish = |view: &mut SettingsPanes, n, section, enabled, r| {
        let frame=serde_json::to_vec(&json!({"version":1,"window":WINDOW,"session":id(6).as_str(),"revision":r,"style":"windows","openGlance":true})).unwrap();
        view.present(
            n,
            &nav(n, section, enabled),
            Pane::Links {
                revision: r,
                frame: &frame,
            },
        )
    };
    let open = |ui: &Ui| {
        ui.inspect()
            .iter()
            .find(|n| n.text == "Open Glance")
            .map(|n| n.id)
    };
    assert!(publish(&mut view, 1, 6, true, 1));
    let first = open(&ui).unwrap();
    batch(|| {
        assert!(!publish(&mut view, 2, 6, false, 2));
        click(&mut ui, first);
        assert!(publish(&mut view, 3, 6, true, 3));
    });
    assert!(received.borrow().is_empty());
    assert_ne!(open(&ui).unwrap(), first);
    click(&mut ui, first);
    let sidebar = node(&ui, "General");
    assert!(!publish(&mut view, 4, 1, true, 4));
    assert!(open(&ui).is_none());
    assert!(!ui
        .inspect()
        .iter()
        .any(|n| n.label == "General" || n.text == "Identity 🗝"));
    click(&mut ui, sidebar);
    assert!(publish(&mut view, 5, 6, true, 5));
    assert_ne!(sidebar, node(&ui, "General"));
    click(&mut ui, sidebar);
    assert!(!publish(&mut view, 6, 6, true, 5));
    assert!(open(&ui).is_none());
    let groups = general::groups(1);
    let body = || Pane::General {
        revision: 1,
        groups: groups.each_ref().map(Vec::as_slice),
        extra: Default::default(),
    };
    assert!(view.present(7, &nav(7, 1, true), body()));
    let old = node(&ui, "Sidebar position");
    assert!(!view.present(7, &nav(7, 1, true), body()));
    assert!(!ui.inspect().iter().any(|n| n.id == old));
    view.clear(8);
    assert!(!publish(&mut view, 8, 6, true, 6));
    assert!(received.borrow().is_empty());
    assert!(publish(&mut view, 9, 6, true, 7));
    let final_open = open(&ui).unwrap();
    let final_sidebar = node(&ui, "General");
    let bytes = serde_json::to_vec(&shortcuts(1, "mac")).unwrap();
    let shortcuts = || Pane::Shortcuts {
        revision: 1,
        frame: &bytes,
    };
    assert!(view.present(10, &nav(10, 9, true), shortcuts()));
    let reset = node(&ui, "Reset Close");
    assert!(!view.present(11, &nav(11, 6, true), shortcuts()));
    click(&mut ui, reset);
    let bytes = protection(1, "windows", [false, true], true).to_string();
    let privacy = || Pane::Protection {
        revision: 1,
        frame: bytes.as_bytes(),
    };
    assert!(view.present(12, &nav(12, 3, true), privacy()));
    let ads = node(&ui, "Block ads");
    assert!(!view.present(13, &nav(13, 9, true), privacy()));
    assert!(!ui.inspect().iter().any(|n| n.id == ads));
    toggle(&mut ui, ads, true);
    drop(view);
    assert_eq!(Rc::strong_count(&received), 1);
    click(&mut ui, final_open);
    click(&mut ui, final_sidebar);
    assert!(received.borrow().is_empty());
}

fn shortcuts(revision: u64, style: &str) -> Value {
    json!({"version":1,"window":WINDOW,"session":general::id(9).as_str(),"revision":revision,
    "style":style,"customized":true,"rows":[
        {"category":"Tabs","title":"Open","binding":"F1","detail":"","customized":false},
        {"category":"Tabs","title":"Close","binding":"","detail":"Available in tabs","customized":true},
        {"category":"Window","title":"Open","binding":"F2","detail":"","customized":true}
    ]})
}

#[test]
fn shortcut_actions_use_the_visible_index_and_a_single_live_revision() {
    use aven_settings_view::shortcuts::ShortcutControls;
    for (style, record, unassigned, all) in [
        (
            "mac",
            "Shortcut: F2",
            "Shortcut: Record Shortcut",
            "Reset All Shortcuts…",
        ),
        (
            "windows",
            "Shortcut: Open, F2",
            "Shortcut: Close, unassigned",
            "Reset all shortcuts",
        ),
    ] {
        let mut ui = Ui::new("Shortcuts", "space.aven.component", 880., 720.);
        let received = Rc::new(RefCell::new(Vec::new()));
        let output = received.clone();
        let session = general::id(9);
        let mut view = ShortcutControls::mount(&mut ui, WINDOW, session.as_str(), move |wire| {
            output
                .borrow_mut()
                .push(String::from_utf8(wire.to_vec()).unwrap());
        })
        .unwrap();
        ui.on_snapshot(|_| Ok(()));
        let mut old = None;
        for (n, label, action) in [
            (1, record, "record|2"),
            (2, unassigned, "record|1"),
            (3, "Reset Close", "reset|1"),
            (4, "Disable Close", "disable|1"),
            (5, all, "resetAll|confirm"),
        ] {
            let bytes = serde_json::to_vec(&shortcuts(n, style)).unwrap();
            batch(|| {
                assert!(view.apply(n, Some(&bytes)));
                if let Some(id) = old {
                    click(&mut ui, id);
                }
            });
            assert_eq!(ui.inspect().iter().filter(|n| n.text == "Tabs").count(), 1);
            assert!(ui.inspect().iter().any(|n| n.text == "Record Shortcut"));
            assert!(ui.inspect().iter().any(|n| n.text == "Available in tabs"));
            let reset = node(&ui, "Reset Open");
            click(&mut ui, reset);
            assert!(received.borrow().is_empty());
            let id = node(&ui, label);
            old = Some(id);
            click(&mut ui, id);
            click(&mut ui, id);
            assert_eq!(
                received.take(),
                [format!("1|{WINDOW}|{}|{n}|{action}", session.as_str())]
            );
        }
        let mut empty = shortcuts(6, style);
        empty["rows"] = json!([]);
        empty["customized"] = json!(false);
        assert!(view.apply(6, Some(empty.to_string().as_bytes())));
        assert!(ui
            .inspect()
            .iter()
            .any(|n| n.text == "No matching shortcuts"));
        let reset = node(&ui, all);
        click(&mut ui, reset);
        assert!(received.borrow().is_empty());
    }
}

#[test]
fn shortcuts_reject_malformed_rows_and_oversized_frames() {
    use aven_settings_view::shortcuts::ShortcutControls;
    let mut ui = Ui::new("Shortcuts", "space.aven.component", 880., 720.);
    let mut view =
        ShortcutControls::mount(&mut ui, WINDOW, general::id(9).as_str(), |_| panic!()).unwrap();
    ui.on_snapshot(|_| Ok(()));
    for i in 0..12 {
        let n = i * 2 + 1;
        assert!(view.apply(n, Some(shortcuts(n, "mac").to_string().as_bytes())));
        let old = node(&ui, "Reset Close");
        let mut f = shortcuts(n + 1, "mac");
        match i {
            0 => f["rows"][0] = json!(["Tabs", "Open", "F1", "", false]),
            1 => f["rows"][0]["category"] = json!("  "),
            2 => f["rows"][1]["binding"] = Value::Null,
            3 => f["rows"][1]["title"] = json!("A\0B"),
            4 => f["rows"][1]["extra"] = json!(true),
            5 => f["rows"] = json!(vec![f["rows"][0].clone(); 513]),
            6 => f["style"] = json!("other"),
            7 => f["session"] = json!(SESSION),
            8 => f["revision"] = json!(n),
            9 => f["rows"][0]["detail"] = json!("x".repeat(1 << 20)),
            10 => f["customized"] = json!(false),
            _ => f["extra"] = Value::Null,
        }
        assert!(!view.apply(n + 1, Some(f.to_string().as_bytes())));
        assert!(!ui.inspect().iter().any(|n| n.label == "Reset Close"));
        click(&mut ui, old);
    }
}

fn protection(revision: u64, style: &str, [ads, trackers]: [bool; 2], enabled: bool) -> Value {
    json!({"version":1,"window":WINDOW,"session":general::id(10).as_str(),
        "revision":revision,"style":style,"ads":ads,"trackers":trackers,"enabled":enabled})
}

#[test]
fn independent_privacy_switches_consume_one_presentation() {
    use aven_settings_view::protection::ProtectionControls;
    for style in ["mac", "windows"] {
        let heading = "Aven Armour";
        let mut ui = Ui::new("Privacy", "space.aven.component", 600., 400.);
        let received = Rc::new(RefCell::new(Vec::new()));
        let output = received.clone();
        let session = general::id(10);
        let mut view = ProtectionControls::mount(&mut ui, WINDOW, session.as_str(), move |wire| {
            output
                .borrow_mut()
                .push(String::from_utf8(wire.to_vec()).unwrap());
        })
        .unwrap();
        ui.on_snapshot(|_| Ok(()));
        let apply = |view: &mut ProtectionControls, n, values: [bool; 2], enabled| {
            let frame = protection(n, style, values, enabled);
            view.apply(n, Some(frame.to_string().as_bytes()))
        };
        let labels = ["Block ads", "Block trackers"];
        assert!(apply(&mut view, 1, [true, true], true));
        let nodes = ui.inspect();
        let marks: Vec<_> = nodes.iter().filter(|n| n.text == "\u{F1F4}").collect();
        assert_eq!(marks.len(), 1);
        assert!(marks[0].label.is_empty());
        assert_eq!(nodes.iter().filter(|n| n.text == heading).count(), 1);
        assert!(view.reveal(1));
        assert!(!view.reveal(2));
        let [ads, trackers] = named_switches(&mut ui, heading, labels, [true, true], [true, true]);
        assert!(ui.inspect().iter().any(|n| n.text
            == "Ads and trackers can overlap. Reload open pages after changing these settings."));
        assert!(toggle(&mut ui, ads, false));
        toggle(&mut ui, trackers, false);
        assert_eq!(
            received.take(),
            [format!("1|{WINDOW}|{}|1|ads|0", session.as_str())]
        );

        assert!(apply(&mut view, 2, [false, true], true));
        let [_, trackers] = named_switches(&mut ui, heading, labels, [false, true], [true, true]);
        assert!(toggle(&mut ui, trackers, false));
        assert_eq!(
            received.take(),
            [format!("1|{WINDOW}|{}|2|trackers|0", session.as_str())]
        );

        assert!(apply(&mut view, 3, [false, false], false));
        let disabled = named_switches(&mut ui, heading, labels, [false, false], [false, false]);
        for id in disabled {
            assert!(!toggle(&mut ui, id, true));
        }
        assert!(received.borrow().is_empty());

        assert!(apply(&mut view, 4, [false, false], true));
        let stale = node(&ui, "Block ads");
        batch(|| {
            assert!(apply(&mut view, 5, [false, false], true));
            toggle(&mut ui, stale, true);
        });
        assert!(received.borrow().is_empty());
        let fresh = node(&ui, "Block ads");
        assert!(toggle(&mut ui, fresh, true));
        assert_eq!(
            received.take(),
            [format!("1|{WINDOW}|{}|5|ads|1", session.as_str())]
        );
        assert!(!apply(&mut view, 5, [false, false], true));
        assert!(!ui.inspect().iter().any(|n| n.label == "Block ads"));
        assert!(received.borrow().is_empty());
    }
}

#[test]
fn site_rows_reject_bad_frames_and_retire_after_refresh() {
    use aven_settings_view::protection::ProtectionControls;
    let mut ui = Ui::new("Privacy", "space.aven.component", 600., 400.);
    let received = Rc::new(RefCell::new(Vec::new()));
    let output = received.clone();
    let session = general::id(10);
    let mut view = ProtectionControls::mount(&mut ui, WINDOW, session.as_str(), move |wire| {
        output
            .borrow_mut()
            .push(String::from_utf8(wire.to_vec()).unwrap());
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    let row = |host: &str| json!({"host":host,"allowAds":true,"allowTrackers":false});
    let site = row("a.test");
    let mut apply = |n, rules, enabled| {
        let mut frame = protection(n, "windows", [false, true], enabled);
        frame["exceptions"] = rules;
        view.apply(n, Some(frame.to_string().as_bytes()))
    };
    assert!(apply(1, json!([site]), true));
    let toggle_id = node(&ui, "Allow trackers on a.test");
    let remove_id = node(&ui, "Remove exception for a.test");
    batch(|| {
        assert!(apply(2, json!([row("b.test")]), false));
        toggle(&mut ui, toggle_id, true);
        click(&mut ui, remove_id);
    });
    let disabled = node(&ui, "Allow ads on b.test");
    let remove = node(&ui, "Remove exception for b.test");
    toggle(&mut ui, disabled, false);
    click(&mut ui, remove);
    assert!(received.borrow().is_empty());
    assert!(apply(3, json!([site, row("b.test")]), true));
    let enabled = node(&ui, "Allow trackers on b.test");
    let remove = node(&ui, "Remove exception for a.test");
    assert!(toggle(&mut ui, enabled, true));
    click(&mut ui, remove);
    assert_eq!(
        received.take(),
        [format!(
            "1|{WINDOW}|{}|3|siteTrackers|1|1",
            session.as_str()
        )]
    );
    for (n, rules) in [
        Value::Null,
        json!([site, site]),
        json!([row("b.test"), site]),
        json!([row("a.test/path")]),
        json!([row("")]),
        json!([row(&"a".repeat(4097))]),
        json!([["a.test", true, false]]),
        json!([{"host":"a.test","allowAds":false,"allowTrackers":false}]),
    ]
    .into_iter()
    .enumerate()
    {
        assert!(!apply(n as u64 + 4, rules, true));
        assert!(!ui
            .inspect()
            .iter()
            .any(|n| n.text == "Site exceptions" || n.label == "Block ads"));
    }
}

#[test]
fn malformed_privacy_frames_revoke_both_switches() {
    use aven_settings_view::protection::ProtectionControls;
    let mut ui = Ui::new("Privacy", "space.aven.component", 600., 400.);
    let mut view =
        ProtectionControls::mount(&mut ui, WINDOW, general::id(10).as_str(), |_| panic!()).unwrap();
    ui.on_snapshot(|_| Ok(()));
    for (i, (key, value)) in [
        ("style", json!("unknown")),
        ("style", json!({"mac":null})),
        ("version", json!(2)),
        ("session", json!(SESSION)),
        ("window", json!(SESSION)),
        ("revision", json!(0)),
        ("ads", json!(1)),
        ("trackers", Value::Null),
        ("enabled", json!("true")),
        ("extra", json!(false)),
    ]
    .into_iter()
    .enumerate()
    {
        let n = i as u64 * 2 + 1;
        assert!(view.apply(
            n,
            Some(
                protection(n, "mac", [false, true], true)
                    .to_string()
                    .as_bytes()
            )
        ));
        let old = node(&ui, "Block trackers");
        let mut bad = protection(n + 1, "mac", [false, true], true);
        bad[key] = value;
        assert!(!view.apply(n + 1, Some(bad.to_string().as_bytes())));
        assert!(!ui
            .inspect()
            .iter()
            .any(|n| n.label == "Block ads" || n.label == "Block trackers"));
        toggle(&mut ui, old, false);
    }
}

fn diagnostics(revision: u64, style: &str, enabled: bool, paused: bool, retry: bool) -> Value {
    let mut frame = protection(revision, style, [true, false], false);
    frame["diagnostics"] = json!({"enabled":enabled,"paused":paused,"retry":retry});
    frame
}

#[test]
fn diagnostics_summary_uses_local_policy_and_independent_availability() {
    use aven_settings_view::protection::ProtectionControls;
    for (style, title, field) in [
        ("mac", "Share diagnostics with Aven", "shareDiagnostics"),
        ("windows", "Keep diagnostics on this PC", "localDiagnostics"),
    ] {
        let mut ui = Ui::new("Privacy", "space.aven.component", 600., 700.);
        let session = general::id(10);
        let events = Rc::new(RefCell::new(Vec::new()));
        let output = events.clone();
        let mut view = ProtectionControls::mount(&mut ui, WINDOW, session.as_str(), move |wire| {
            output
                .borrow_mut()
                .push(String::from_utf8(wire.to_vec()).unwrap());
        })
        .unwrap();
        ui.on_snapshot(|_| Ok(()));
        let absent = |n| protection(n, style, [true, false], true);
        assert!(view.apply(1, Some(absent(1).to_string().as_bytes())));
        assert!(!ui
            .inspect()
            .iter()
            .any(|n| n.text == "Diagnostics" || n.label == title));
        let labels = ["Block ads", title];
        for (n, enabled) in [(2, false), (3, true)] {
            let f = diagnostics(n, style, enabled, false, false);
            assert!(view.apply(n, Some(f.to_string().as_bytes())));
            let [ads, toggle_id] = named_switches(
                &mut ui,
                "Diagnostics",
                labels,
                [true, enabled],
                [false, true],
            );
            let nodes = ui.inspect();
            assert!(ads < toggle_id);
            for text in [
                "Shared if enabled",
                "First install count",
                "Crash reports",
                "Never shared",
                "Sites and searches",
                "User and device IDs",
                "Aven forwards reports to PostHog without your IP address.",
            ] {
                assert_eq!(nodes.iter().any(|n| n.text == text), style == "mac");
            }
            for text in [
                "These reports stay on this PC.",
                "Crash collection is unavailable.",
                "The log excludes sites, searches, passwords",
            ] {
                assert_eq!(
                    nodes.iter().any(|n| n.text.contains(text)),
                    style == "windows"
                );
            }
            assert!(!nodes
                .iter()
                .any(|n| n.label == "Retry Turning Off" || n.label == "Clear Log"));
            assert!(!toggle(&mut ui, ads, false));
            assert!(toggle(&mut ui, toggle_id, !enabled));
            assert!(!toggle(&mut ui, toggle_id, enabled));
            assert_eq!(
                events.take(),
                [format!(
                    "1|{WINDOW}|{}|{n}|{field}|{}",
                    session.as_str(),
                    u8::from(!enabled)
                )]
            );
        }
        let mut paused = diagnostics(4, style, true, true, false);
        paused["enabled"] = json!(true);
        assert!(view.apply(4, Some(paused.to_string().as_bytes())));
        let [ads, blocked] =
            named_switches(&mut ui, "Diagnostics", labels, [true, true], [true, false]);
        assert!(!toggle(&mut ui, blocked, false));
        assert!(!ui.inspect().iter().any(|n| n.label == "Retry Turning Off"));
        assert!(toggle(&mut ui, ads, false));
        assert_eq!(
            events.take(),
            [format!("1|{WINDOW}|{}|4|ads|0", session.as_str())]
        );

        let mut retry = diagnostics(5, style, false, false, true);
        retry["diagnostics"]["warning"] = json!("Turning off failed.");
        assert!(view.apply(5, Some(retry.to_string().as_bytes())));
        let [_, blocked] = named_switches(
            &mut ui,
            "Diagnostics",
            labels,
            [true, false],
            [false, false],
        );
        assert!(!toggle(&mut ui, blocked, true));
        assert!(ui.inspect().iter().any(|n| n.text == "Turning off failed."));
        let stale_retry = node(&ui, "Retry Turning Off");
        let next = diagnostics(6, style, true, true, true);
        batch(|| {
            assert!(view.apply(6, Some(next.to_string().as_bytes())));
            click(&mut ui, stale_retry);
        });
        assert!(!ui.inspect().iter().any(|n| n.text == "Turning off failed."));
        let fresh = node(&ui, "Retry Turning Off");
        click(&mut ui, fresh);
        click(&mut ui, fresh);
        assert_eq!(
            events.take(),
            [format!("1|{WINDOW}|{}|6|retry|1", session.as_str())]
        );

        assert!(view.apply(
            7,
            Some(
                diagnostics(7, style, false, false, false)
                    .to_string()
                    .as_bytes()
            )
        ));
        let old = node(&ui, title);
        batch(|| {
            assert!(view.apply(8, Some(absent(8).to_string().as_bytes())));
            toggle(&mut ui, old, true);
        });
        assert!(!ui
            .inspect()
            .iter()
            .any(|n| n.text == "Diagnostics" || n.label == title));
        assert!(events.borrow().is_empty());
    }
}

#[test]
fn malformed_diagnostics_revoke_the_whole_privacy_frame() {
    use aven_settings_view::protection::ProtectionControls;
    let mut ui = Ui::new("Privacy", "space.aven.component", 600., 700.);
    let mut view =
        ProtectionControls::mount(&mut ui, WINDOW, general::id(10).as_str(), |_| panic!()).unwrap();
    ui.on_snapshot(|_| Ok(()));
    let mut revision = 0;
    for (key, value) in [
        ("diagnostics", Value::Null),
        ("diagnostics", json!([true, false, false])),
        ("diagnostics", json!({"enabled":true,"paused":false})),
        ("enabled", json!("false")),
        ("paused", json!(0)),
        ("retry", Value::Null),
        ("extra", json!(false)),
        ("warning", Value::Null),
        ("warning", json!(" ")),
        ("warning", json!("a\nb")),
        ("warning", json!("é".repeat(2049))),
    ] {
        revision += 1;
        let mut initial = diagnostics(revision, "windows", true, false, false);
        initial["diagnostics"]["warning"] = json!("é".repeat(2048));
        assert!(view.apply(revision, Some(initial.to_string().as_bytes())));
        let old = node(&ui, "Keep diagnostics on this PC");
        revision += 1;
        let mut bad = diagnostics(revision, "windows", true, false, false);
        if key == "diagnostics" {
            bad[key] = value;
        } else {
            bad["diagnostics"][key] = value;
        }
        assert!(
            !view.apply(revision, Some(bad.to_string().as_bytes())),
            "{key}"
        );
        assert!(!ui
            .inspect()
            .iter()
            .any(|n| n.text == "Diagnostics" || n.label == "Block ads"));
        toggle(&mut ui, old, false);
    }
}

fn input(ui: &mut Ui, id: u32, text: &str, phase: u8) {
    // SAFETY: the buffer and the synthetic UI outlive this synchronous dispatch.
    unsafe {
        eidos_ui_event(
            ui,
            id,
            1,
            Bytes {
                data: text.as_ptr(),
                len: text.len(),
            },
            phase,
        );
    }
}

type ProviderCalls = Rc<RefCell<Vec<(u64, String, String)>>>;
type ProviderEvents = Rc<RefCell<Vec<String>>>;

fn provider_pane() -> (Ui, SettingsPanes, ProviderCalls, ProviderEvents) {
    provider_pane_with_picker(false)
}

fn pane_sessions() -> PaneSessions {
    use general::{id, sessions};
    PaneSessions {
        navigation: id(2),
        general: sessions(),
        links: id(6),
        profiles: id(7),
        autofill: id(8),
        shortcuts: id(9),
        protection: id(10),
    }
}

fn provider_pane_with_picker(managed: bool) -> (Ui, SettingsPanes, ProviderCalls, ProviderEvents) {
    use general::id;
    let mut ui = Ui::new("Settings", "space.aven.component", 880., 720.);
    let calls = Rc::new(RefCell::new(Vec::new()));
    let log = calls.clone();
    let events = Rc::new(RefCell::new(Vec::new()));
    let output = events.clone();
    let validate = move |revision: u64, name: &str, query: &str| {
        log.borrow_mut()
            .push((revision, name.to_owned(), query.to_owned()));
        match (name, query) {
            ("Duplicate", _) => Some((71, true)),
            ("Unavailable", _) => None,
            ("One", "approved") => Some((80 + revision, false)),
            ("Two", "approved") => Some((82, false)),
            _ => Some((0, false)),
        }
    };
    let emit = move |wire: &[u8]| {
        output
            .borrow_mut()
            .push(String::from_utf8(wire.to_vec()).unwrap())
    };
    let view = if managed {
        SettingsPanes::mount_with_profile_picker(
            &mut ui,
            &id(1),
            pane_sessions(),
            &id(11),
            validate,
            emit,
        )
    } else {
        SettingsPanes::mount_with_provider_validation(
            &mut ui,
            &id(1),
            pane_sessions(),
            validate,
            emit,
        )
    }
    .unwrap();
    ui.on_snapshot(|_| Ok(()));

    (ui, view, calls, events)
}

fn provider_nav(revision: u64, section: u8) -> Vec<u8> {
    let mut nav = fixtures()[0]["frame"].take();
    nav.as_object_mut().unwrap().remove("back");
    nav["selected"] = json!(section);
    nav["revision"] = json!(revision);
    serde_json::to_vec(&nav).unwrap()
}

#[test]
fn site_editor_submits_only_live_committed_text() {
    use aven_settings_view::protection::SiteValidation;
    let mut ui = Ui::new("Settings", "space.aven.component", 880., 720.);
    let calls = Rc::new(RefCell::new(Vec::new()));
    let log = calls.clone();
    let site = move |revision, text: &str| {
        log.borrow_mut().push((revision, text.to_string()));
        match text {
            "limit.test" => Some(SiteValidation::Limit),
            "blocked.test" => None,
            "zero.test" => Some(SiteValidation::Ready(0)),
            _ => Some(SiteValidation::Ready(72)),
        }
    };
    let events = Rc::new(RefCell::new(Vec::new()));
    let output = events.clone();
    let mut view = SettingsPanes::mount_with_validators(
        &mut ui,
        &general::id(1),
        pane_sessions(),
        None,
        None,
        Some(Rc::new(site)),
        move |wire| {
            output
                .borrow_mut()
                .push(String::from_utf8(wire.to_vec()).unwrap())
        },
    )
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    let publish = |view: &mut SettingsPanes, revision, enabled| {
        let mut data = protection(revision, "windows", [true, false], enabled);
        data["exceptions"] = json!([]);
        assert!(view.present(
            revision,
            &provider_nav(revision, 3),
            Pane::Protection {
                revision,
                frame: data.to_string().as_bytes(),
            }
        ));
    };
    let field = "Site address for Aven Armour exception";
    let add = "Add site exception";
    publish(&mut view, 1, false);
    let disabled = node(&ui, field);
    let off = node(&ui, add);
    input(&mut ui, disabled, "disabled.test", 0);
    click(&mut ui, off);
    publish(&mut view, 2, true);
    let retired = node(&ui, field);
    let stale = node(&ui, add);
    input(&mut ui, retired, "retired.test", 0);
    publish(&mut view, 3, true);
    click(&mut ui, stale);
    input(&mut ui, retired, "late.test", 0);
    let editor = node(&ui, field);
    let button = node(&ui, add);
    for text in ["  ", "a\0b", &"x".repeat(16_385)] {
        input(&mut ui, editor, text, 0);
        click(&mut ui, button);
    }
    assert!(calls.borrow().is_empty());
    for text in ["blocked.test", "zero.test", "limit.test"] {
        input(&mut ui, editor, text, 0);
        click(&mut ui, button);
    }
    assert!(ui
        .inspect()
        .iter()
        .any(|n| n.text == "Could not save Aven Armour settings. Try again."));
    assert!(events.borrow().is_empty());
    input(&mut ui, editor, "new.test", 0);
    click(&mut ui, button);
    click(&mut ui, button);
    assert_eq!(calls.borrow().len(), 4);
    assert_eq!(calls.borrow()[3], (3, "new.test".to_string()));
    assert_eq!(
        *events.borrow(),
        [format!(
            "1|{WINDOW}|{}|3|siteAdd|72",
            general::id(10).as_str()
        )]
    );
}

fn publish_profiles(view: &mut SettingsPanes, revision: u64, style: &str, patch: Value) -> bool {
    let mut frame = json!({"version":1,"window":WINDOW,"session":general::id(7).as_str(),"revision":revision,"style":style,"ask":true});
    frame
        .as_object_mut()
        .unwrap()
        .extend(patch.as_object().unwrap().clone());
    view.present(
        revision,
        &provider_nav(revision, 4),
        Pane::Profiles {
            revision,
            frame: frame.to_string().as_bytes(),
        },
    )
}

#[test]
fn provider_form_requires_current_committed_owner_approval() {
    use general::id;
    for style in ["mac", "windows"] {
        let (mut ui, mut view, calls, events) = provider_pane();
        let publish = |view: &mut SettingsPanes, revision: u64, providers: bool| {
            publish_profiles(
                view,
                revision,
                style,
                if providers {
                    json!({"customProviders":[]})
                } else {
                    json!({})
                },
            )
        };
        let has = |ui: &Ui, text: &str| ui.inspect().iter().any(|n| n.text == text);
        assert!(publish(&mut view, 1, true));
        let name = node(&ui, "Provider name");
        let query = node(&ui, "Provider query URL");
        let add = node(&ui, "Add Provider");
        assert!(has(&ui,"Use {query} or %s where the search text goes, for example https://www.youtube.com/results?search_query={query}."));
        click(&mut ui, add);
        input(&mut ui, name, "One", 1);
        assert!(calls.borrow().is_empty());
        input(&mut ui, name, "One", 2);
        assert_eq!(calls.take(), [(1, "One".to_owned(), String::new())]);
        let invalid =
            "Enter a name and an HTTP or HTTPS query URL with {query} in its path or query.";
        assert!(!has(&ui, invalid));
        input(&mut ui, query, "invalid", 0);
        assert!(has(&ui, invalid));
        click(&mut ui, add);
        input(&mut ui, name, "Duplicate", 0);
        assert!(has(&ui, "A provider with this name already exists."));
        assert!(!has(&ui, invalid));
        click(&mut ui, add);
        input(&mut ui, name, "Unavailable", 0);
        assert!(has(
            &ui,
            "Could not validate this provider. Select its profile again."
        ));
        click(&mut ui, add);
        input(&mut ui, name, "One", 0);
        calls.take();
        input(&mut ui, query, "approved", 0);
        assert_eq!(calls.take(), [(1, "One".to_owned(), "approved".to_owned())]);
        input(&mut ui, query, "marked", 1);
        click(&mut ui, add);
        assert!(calls.borrow().is_empty());
        input(&mut ui, query, "approved", 2);
        batch(|| {
            input(&mut ui, name, "Two", 0);
            click(&mut ui, add);
        });
        assert!(events.borrow().is_empty());
        assert_eq!(calls.take(), [(1, "Two".to_owned(), "approved".to_owned())]);
        assert_eq!(node(&ui, "Provider name"), name);
        assert_eq!(node(&ui, "Provider query URL"), query);
        click(&mut ui, add);
        click(&mut ui, add);
        assert_eq!(
            events.take(),
            [format!("1|{WINDOW}|{}|1|addProvider|82", id(7).as_str())]
        );
        assert!(publish(&mut view, 2, true));
        let next = node(&ui, "Add Provider");
        click(&mut ui, next);
        let fresh = node(&ui, "Provider name");
        let address = node(&ui, "Provider query URL");
        input(&mut ui, fresh, "One", 0);
        input(&mut ui, address, "approved", 0);
        calls.take();
        batch(|| {
            assert!(publish(&mut view, 3, false));
            click(&mut ui, next);
            input(&mut ui, fresh, "Two", 0);
        });
        assert!(!ui.inspect().iter().any(|n| n.label == "Add Provider"));
        assert!(events.borrow().is_empty());
        assert!(calls.borrow().is_empty());
    }
}

fn resume(previous: u64) -> Value {
    json!({"customProviders":[],"resumeProviderDraft":previous})
}

#[test]
fn resumed_provider_draft_uses_fresh_validation_and_excludes_preedit() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, calls, events) = provider_pane();
        assert!(publish_profiles(
            &mut view,
            1,
            style,
            json!({"customProviders":[]})
        ));
        let name = node(&ui, "Provider name");
        let url = node(&ui, "Provider query URL");
        let add = node(&ui, "Add Provider");
        input(&mut ui, name, "One", 0);
        input(&mut ui, url, "approved", 0);
        input(&mut ui, url, "marked", 1);
        calls.take();
        batch(|| {
            assert!(publish_profiles(&mut view, 3, style, resume(1)));
            input(&mut ui, name, "Two", 0);
            click(&mut ui, add);
        });
        for (label, old, text) in [
            ("Provider name", name, "One"),
            ("Provider query URL", url, "approved"),
        ] {
            let fresh = node(&ui, label);
            assert_ne!(fresh, old);
            assert!(ui.inspect().iter().any(|n| n.id == fresh && n.text == text));
        }
        assert_eq!(calls.take(), [(3, "One".to_owned(), "approved".to_owned())]);
        assert!(events.borrow().is_empty());
        let fresh = node(&ui, "Add Provider");
        click(&mut ui, fresh);
        assert_eq!(
            events.take(),
            [format!(
                "1|{WINDOW}|{}|3|addProvider|83",
                general::id(7).as_str()
            )]
        );
        // A failed request can be explicitly resumed. A successful one omits the hint.
        assert!(publish_profiles(&mut view, 4, style, resume(3)));
        assert_eq!(calls.take(), [(4, "One".to_owned(), "approved".to_owned())]);
        assert!(publish_profiles(
            &mut view,
            5,
            style,
            json!({"customProviders":[]})
        ));
        assert!(calls.borrow().is_empty());
        let add = node(&ui, "Add Provider");
        click(&mut ui, add);
        assert!(events.borrow().is_empty());
        let name = node(&ui, "Provider name");
        input(&mut ui, name, "Duplicate", 0);
        calls.take();
        assert!(publish_profiles(&mut view, 6, style, resume(5)));
        assert_eq!(calls.take(), [(6, "Duplicate".to_owned(), String::new())]);
        assert!(ui
            .inspect()
            .iter()
            .any(|n| n.text == "A provider with this name already exists."));
    }
}

#[test]
fn provider_resume_never_reaches_across_lost_access_scope_or_invalid_delivery() {
    for gap in [
        "style",
        "wrong revision",
        "omitted",
        "clear",
        "other pane",
        "unavailable",
        "overlong name",
        "overlong query",
        "control",
        "invalid",
    ] {
        let (mut ui, mut view, calls, events) = provider_pane();
        assert!(publish_profiles(
            &mut view,
            2,
            "mac",
            json!({"customProviders":[]})
        ));
        let name = node(&ui, "Provider name");
        let url = node(&ui, "Provider query URL");
        input(&mut ui, name, "One", 0);
        input(&mut ui, url, "approved", 0);
        calls.take();
        let mut style = "mac";
        let mut previous = 2;
        match gap {
            "style" => style = "windows",
            "wrong revision" => previous = 1,
            "omitted" => assert!(publish_profiles(&mut view, 3, style, json!({}))),
            "clear" => view.clear(3),
            "other pane" => {
                let groups = general::groups(1);
                assert!(view.present(
                    3,
                    &provider_nav(3, 1),
                    Pane::General {
                        revision: 1,
                        groups: groups.each_ref().map(Vec::as_slice),
                        extra: Default::default()
                    }
                ));
            }
            "invalid" => assert!(!publish_profiles(
                &mut view,
                3,
                style,
                json!({"customProviders":null})
            )),
            "unavailable" => input(&mut ui, name, "Unavailable", 0),
            "overlong name" => input(&mut ui, name, &"é".repeat(128), 0),
            "overlong query" => input(&mut ui, url, &"x".repeat(16385), 0),
            "control" => input(&mut ui, url, "bad\tquery", 0),
            _ => unreachable!(),
        }
        calls.take();
        assert!(publish_profiles(&mut view, 4, style, resume(previous)));
        assert!(calls.borrow().is_empty(), "{gap}");
        for label in ["Provider name", "Provider query URL"] {
            let new = node(&ui, label);
            assert!(
                ui.inspect()
                    .iter()
                    .any(|n| n.id == new && n.text.is_empty()),
                "{gap}"
            );
        }
        let add = node(&ui, "Add Provider");
        click(&mut ui, add);
        assert!(events.borrow().is_empty(), "{gap}");
    }
}

#[test]
fn malformed_provider_continuation_retires_the_old_editor() {
    for invalid in [
        resume(0),
        resume(2),
        resume(3),
        json!({"resumeProviderDraft":1}),
        json!({"customProviders":[],"resumeProviderDraft":null}),
        json!({"customProviders":[],"resumeProviderDraft":"1"}),
    ] {
        let (mut ui, mut view, calls, events) = provider_pane();
        assert!(publish_profiles(
            &mut view,
            1,
            "windows",
            json!({"customProviders":[]})
        ));
        let name = node(&ui, "Provider name");
        input(&mut ui, name, "One", 0);
        calls.take();
        assert!(!publish_profiles(&mut view, 2, "windows", invalid));
        input(&mut ui, name, "Two", 0);
        assert!(publish_profiles(&mut view, 3, "windows", resume(1)));
        assert!(calls.borrow().is_empty() && events.borrow().is_empty());
    }
}

#[test]
fn list_only_mount_accepts_a_valid_continuation_without_an_editor() {
    use aven_settings_view::profiles::ProfileControls;
    let mut ui = Ui::new("Settings", "space.aven.component", 880., 720.);
    let mut view = ProfileControls::mount(&mut ui, WINDOW, SESSION, |_| panic!()).unwrap();
    let frame = json!({"version":1,"window":WINDOW,"session":SESSION,"revision":2,
        "style":"mac","customProviders":[],"resumeProviderDraft":1});
    assert!(view.apply(2, Some(frame.to_string().as_bytes())));
    let nodes = ui.inspect();
    assert!(nodes
        .iter()
        .any(|n| n.text == "Command bar search providers"));
    assert!(!nodes.iter().any(|n| n.label == "Provider name"));
}

fn managed_frames(revision: u64, style: &str, selected: usize) -> [Value; 2] {
    use general::id;
    [
        json!({"version":1,"window":WINDOW,"session":id(11).as_str(),"revision":revision,"style":style,
        "profiles":["Work","Work"],"selected":selected,"spaces":selected+1,"canRemove":selected==0}),
        json!({"version":1,"window":WINDOW,"session":id(7).as_str(),"revision":revision,"style":style,
        "folder":if selected==0 {"First"} else {"Second"},"customProviders":[]}),
    ]
}

fn managed(view: &mut SettingsPanes, n: u64, revision: u64, [header, frame]: [Value; 2]) -> bool {
    view.present(
        n,
        &provider_nav(n, 4),
        Pane::ManagedProfiles {
            revision,
            header: header.to_string().as_bytes(),
            frame: frame.to_string().as_bytes(),
        },
    )
}

fn scroll_parent(ui: &Ui, id: u32) -> Option<u32> {
    let nodes = ui.inspect();
    let mut current = Some(id);
    while let Some(id) = current {
        let node = nodes.iter().find(|n| n.id == id).unwrap();
        if node.kind == 6 {
            return Some(id);
        }
        current = node.parent;
    }
    None
}

fn assert_profile_layout(
    ui: &mut Ui,
    picker: u32,
    name: u32,
    width: f32,
) -> (eidos::Frame, eidos::Frame) {
    unsafe extern "C" fn measure(
        _: *mut std::ffi::c_void,
        _: u32,
        _: f32,
        _: f32,
    ) -> eidos::UiSize {
        eidos::UiSize {
            width: 96.,
            height: 18.,
        }
    }
    let body = scroll_parent(ui, name).unwrap();
    assert_eq!(scroll_parent(ui, picker), None);
    let mut layout = eidos::Frames::default();
    // SAFETY: Inspect the synthetic UI's frames before its next operation.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut Commands::default()), 1);
        assert_eq!(
            eidos::eidos_ui_layout(
                ui,
                width,
                360.,
                Some(measure),
                std::ptr::null_mut(),
                &mut layout
            ),
            1
        );
        assert!(layout.len > 0 && !layout.data.is_null());
        let frames = std::slice::from_raw_parts(layout.data, layout.len);
        let header = frames.iter().find(|f| f.id == picker).unwrap();
        let viewport = frames.iter().find(|f| f.id == body).unwrap();
        assert!(header.height > 0. && header.width > 0. && viewport.height > 0.);
        assert!(header.y + header.height <= viewport.y);
        (*header, *viewport)
    }
}

#[test]
fn windows_profiles_wraps_with_the_pane_even_when_the_window_is_wide() {
    let (mut ui, mut view, _, _) = provider_pane_with_picker(true);
    assert!(managed(&mut view, 1, 1, managed_frames(1, "windows", 0)));
    let picker = node(&ui, "Browsing profile");
    let name = node(&ui, "Provider name");
    let (header, body) = assert_profile_layout(&mut ui, picker, name, 676.);
    assert_eq!(body.width, 460.);
    assert_eq!(header.x, body.x);
}

#[test]
fn managed_profiles_switches_the_scrolling_body_and_consumes_both_groups() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, calls, events) = provider_pane_with_picker(true);
        assert!(managed(&mut view, 1, 1, managed_frames(1, style, 0)));
        let picker = node(&ui, "Browsing profile");
        let name = node(&ui, "Provider name");
        assert_profile_layout(&mut ui, picker, name, 880.);
        assert!(ui
            .inspect()
            .iter()
            .any(|n| n.text == "First" || n.label == "First"));
        input(&mut ui, name, "Private draft", 0);
        calls.take();
        let menu = profile_menu::open(&mut ui);
        assert!(menus::pick(&mut ui, picker, 1));
        profile_menu::invoke(&mut ui, &menu, 3);
        input(&mut ui, name, "queued", 0);
        assert!(calls.borrow().is_empty());
        assert_eq!(
            events.take(),
            [format!(
                "1|{WINDOW}|{}|1|select|1",
                general::id(11).as_str()
            )]
        );

        assert!(managed(&mut view, 2, 2, managed_frames(2, style, 1)));
        assert!(ui
            .inspect()
            .iter()
            .any(|n| n.text == "Spaces using this profile: 2"));
        assert!(ui
            .inspect()
            .iter()
            .any(|n| n.text == "Second" || n.label == "Second"));
        assert!(!ui.inspect().iter().any(|n| n.text == "Private draft"));
        let editor = node(&ui, "Provider name");
        input(&mut ui, editor, "One", 0);
        let query = node(&ui, "Provider query URL");
        input(&mut ui, query, "approved", 0);
        calls.take();
        let mut next = managed_frames(3, style, 1);
        next[1]["resumeProviderDraft"] = json!(2);
        assert!(managed(&mut view, 3, 3, next));
        assert_eq!(calls.take(), [(3, "One".to_owned(), "approved".to_owned())]);
        let add = node(&ui, "Add Provider");
        let menu = profile_menu::open(&mut ui);
        let picker = node(&ui, "Browsing profile");
        click(&mut ui, add);
        profile_menu::invoke(&mut ui, &menu, 2);
        menus::pick(&mut ui, picker, 0);
        assert_eq!(
            events.take(),
            [format!(
                "1|{WINDOW}|{}|3|addProvider|83",
                general::id(7).as_str()
            )]
        );

        assert!(managed(&mut view, 4, 4, managed_frames(4, style, 1)));
        let menu = profile_menu::open(&mut ui);
        let name = node(&ui, "Provider name");
        profile_menu::invoke(&mut ui, &menu, 2);
        input(&mut ui, name, "late", 0);
        assert!(calls.borrow().is_empty());
        assert_eq!(
            events.take(),
            [format!(
                "1|{WINDOW}|{}|4|manage|edit",
                general::id(11).as_str()
            )]
        );
    }
}

#[test]
fn managed_profiles_rejects_duplicate_sessions_before_mounting() {
    use general::id;
    let mut ui = Ui::new("Settings", "space.aven.component", 880., 720.);
    let initial = ui.inspect().len();
    for number in 2..=10 {
        assert!(SettingsPanes::mount_with_profile_picker(
            &mut ui,
            &id(1),
            pane_sessions(),
            &id(number),
            |_, _, _| panic!(),
            |_| panic!()
        )
        .is_none());
        assert_eq!(ui.inspect().len(), initial);
    }
}

#[test]
fn managed_delivery_is_atomic_and_cannot_downgrade_to_an_unmanaged_body() {
    for (side, key, bad) in [
        (0, "style", json!("windows")),
        (1, "style", json!("windows")),
        (0, "session", json!(general::id(7).as_str())),
        (1, "session", json!(general::id(11).as_str())),
        (0, "revision", json!(1)),
        (1, "revision", json!(1)),
        (0, "profiles", json!([])),
        (1, "customProviders", Value::Null),
    ] {
        let (mut ui, mut view, calls, events) = provider_pane_with_picker(true);
        assert!(managed(&mut view, 1, 1, managed_frames(1, "mac", 0)));
        let menu = profile_menu::open(&mut ui);
        let field = node(&ui, "Provider name");
        input(&mut ui, field, "One", 0);
        calls.take();
        let mut pair = managed_frames(2, "mac", 0);
        pair[1]["resumeProviderDraft"] = json!(1);
        pair[side][key] = bad;
        assert!(!managed(&mut view, 2, 2, pair));
        assert!(!ui.inspect().iter().any(|n| matches!(
            n.label.as_str(),
            "Browsing profile" | "Provider name" | "Profiles"
        )));
        profile_menu::invoke(&mut ui, &menu, 1);
        input(&mut ui, field, "late", 0);
        assert!(!managed(&mut view, 3, 2, managed_frames(2, "mac", 0)));
        let mut recovered = managed_frames(3, "mac", 0);
        recovered[1]["resumeProviderDraft"] = json!(1);
        assert!(managed(&mut view, 4, 3, recovered));
        assert!(calls.borrow().is_empty());
        assert!(events.borrow().is_empty());
        assert!(!publish_profiles(&mut view, 5, "mac", json!({})));
    }
    let (_ui, mut legacy, _, _) = provider_pane();
    assert!(!managed(&mut legacy, 1, 1, managed_frames(1, "mac", 0)));
}

#[test]
fn changing_section_or_losing_permission_retires_both_profile_surfaces() {
    for clear in [true, false] {
        let (mut ui, mut view, calls, events) = provider_pane_with_picker(true);
        assert!(managed(&mut view, 1, 1, managed_frames(1, "windows", 0)));
        let picker = node(&ui, "Browsing profile");
        let field = node(&ui, "Provider name");
        input(&mut ui, field, "One", 0);
        calls.take();
        let menu = profile_menu::open(&mut ui);
        if clear {
            view.clear(2);
        } else {
            let groups = general::groups(1);
            assert!(view.present(
                2,
                &provider_nav(2, 1),
                Pane::General {
                    revision: 1,
                    groups: groups.each_ref().map(Vec::as_slice),
                    extra: Default::default()
                }
            ));
        }
        assert!(!ui
            .inspect()
            .iter()
            .any(|n| matches!(n.label.as_str(), "Browsing profile" | "Provider name")));
        let mut back = managed_frames(2, "windows", 0);
        back[1]["resumeProviderDraft"] = json!(1);
        assert!(managed(&mut view, 3, 2, back));
        menus::pick(&mut ui, picker, 1);
        profile_menu::invoke(&mut ui, &menu, 1);
        input(&mut ui, field, "stale", 0);
        assert!(calls.borrow().is_empty());
        assert!(events.borrow().is_empty());
    }
}

#[test]
fn pending_profile_switch_blocks_provider_actions_and_draft_edits_in_the_same_batch() {
    for style in ["mac", "windows"] {
        for action in ["Add Provider", "Remove Saved"] {
            let (mut ui, mut view, calls, events) = provider_pane_with_picker(true);
            let mut page = managed_frames(1, style, 0);
            page[1]["customProviders"] =
                json!([{"name":"Saved","queryURL":"https://example.invalid/{query}"}]);
            assert!(managed(&mut view, 1, 1, page));
            let name = node(&ui, "Provider name");
            let query = node(&ui, "Provider query URL");
            input(&mut ui, name, "One", 0);
            input(&mut ui, query, "approved", 0);
            assert_eq!(calls.take().len(), 2);
            let button = node(&ui, action);
            let picker = node(&ui, "Browsing profile");
            batch(|| {
                assert!(menus::pick(&mut ui, picker, 1));
                click(&mut ui, button);
                input(&mut ui, name, "Two", 0);
                assert!(events.borrow().is_empty());
            });
            assert_eq!(
                events.take(),
                [format!(
                    "1|{WINDOW}|{}|1|select|1",
                    general::id(11).as_str()
                )]
            );
            assert!(calls.borrow().is_empty());
            // The owner declined the switch and explicitly resumed the original profile.
            let mut restored = managed_frames(2, style, 0);
            restored[1]["resumeProviderDraft"] = json!(1);
            assert!(managed(&mut view, 2, 2, restored));
            assert_eq!(calls.take(), [(2, "One".to_owned(), "approved".to_owned())]);
        }
    }
}

#[path = "support/setup.rs"]
mod setup;
