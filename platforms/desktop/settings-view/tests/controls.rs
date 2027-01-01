#[path = "support/startup.rs"]
pub mod startup;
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
    use aven_settings_view::panes::{PaneSessions, SettingsPanes};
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
    use aven_settings_view::panes::{Pane, PaneSessions, SettingsPanes};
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
    for (style, heading) in [("mac", "Content blocking"), ("windows", "Site protection")] {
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
