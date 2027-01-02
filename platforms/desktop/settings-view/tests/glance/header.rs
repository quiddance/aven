use super::*;
use aven_settings_view::glance::{GlanceHeader, Host};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const HINT: &str = "Connection is not secure";

fn mount_header(style: &str) -> (Ui, GlanceHeader, Events) {
    let mut ui = Ui::new("Glance", "space.aven.component", 740., 40.);
    let events = Events::default();
    let sink = events.clone();
    let host = if style == "mac" {
        Host::Mac
    } else {
        Host::Windows
    };
    let view = GlanceHeader::mount(&mut ui, host, WINDOW, SESSION, move |bytes| {
        sink.borrow_mut()
            .push(String::from_utf8(bytes.to_vec()).unwrap());
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, events)
}

fn token(revision: u64) -> String {
    format!("BBBBBBBB-FFFF-CCCC-DDDD-{revision:012}")
}

fn header(rev: u64, style: &str) -> Value {
    json!({"version":1,"session":SESSION,"revision":rev,"profile":"Team","canEdit":true,
        "address":{"version":1,"window":WINDOW,"token":token(rev),"label":"test.invalid","hint":HINT},
        "promotion":page(rev,style)})
}

fn show(view: &mut GlanceHeader, frame: Value) -> bool {
    view.apply(
        frame["revision"].as_u64().unwrap(),
        Some(frame.to_string().as_bytes()),
    )
}

fn address(ui: &Ui, style: &str) -> u32 {
    let name = if style == "mac" {
        "Address bar"
    } else {
        "Not secure, test.invalid"
    };
    let nodes = ui.inspect();
    assert!(nodes.iter().any(|n| n.text == "Team"));
    assert!(nodes.iter().any(|n| n.text == "test.invalid"));
    nodes.iter().find(|n| n.label == name).unwrap().id
}

fn empty(ui: &Ui) {
    assert!(!ui
        .inspect()
        .iter()
        .any(|n| !n.text.is_empty() || !n.label.is_empty()));
}

#[test]
fn one_request_across_edit_primary_and_menu_including_same_batch() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, events) = mount_header(style);
        empty(&ui);
        for rev in 1..=3 {
            assert!(show(&mut view, header(rev, style)));
            let edit = address(&ui, style);
            let action = primary(&ui);
            let menu = open_named(&mut ui, TITLE);
            batch(|| {
                match rev {
                    1 => assert!(click(&mut ui, edit)),
                    2 => assert!(click(&mut ui, action)),
                    _ => invoke(&mut ui, &menu, 1),
                }
                click(&mut ui, edit);
                click(&mut ui, action);
                invoke(&mut ui, &menu, 2);
            });
            empty(&ui);
            let expected = match rev {
                1 => format!("1|{WINDOW}|{}|edit-current", token(rev)),
                2 => format!("1|{SESSION}|2|primary"),
                _ => format!("1|{SESSION}|3|open|0"),
            };
            assert_eq!(events.take(), [expected]);
        }
    }
}

#[test]
fn edit_and_promotion_availability_are_independent() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, events) = mount_header(style);
        let mut read_only = header(1, style);
        read_only["canEdit"] = json!(false);
        assert!(show(&mut view, read_only));
        let edit = address(&ui, style);
        let action = primary(&ui);
        assert!(!click(&mut ui, edit));
        assert!(click(&mut ui, action));
        assert_eq!(events.take(), [format!("1|{SESSION}|1|primary")]);

        let mut no_transfer = header(2, style);
        no_transfer["promotion"]["enabled"] = json!(false);
        assert!(show(&mut view, no_transfer));
        let edit = address(&ui, style);
        let action = primary(&ui);
        assert!(!click(&mut ui, action));
        assert!(click(&mut ui, edit));
        assert_eq!(
            events.take(),
            [format!("1|{WINDOW}|{}|edit-current", token(2))]
        );
    }
}

#[test]
fn refresh_and_drop_retire_both_parts_before_a_batch_flushes() {
    let (mut ui, mut view, events) = mount_header("mac");
    assert!(show(&mut view, header(1, "mac")));
    let old = address(&ui, "mac");
    let old_menu = open_named(&mut ui, TITLE);
    batch(|| {
        assert!(show(&mut view, header(2, "mac")));
        click(&mut ui, old);
        invoke(&mut ui, &old_menu, 1);
    });
    let fresh = address(&ui, "mac");
    assert_ne!(fresh, old);
    assert!(!view.apply(2, None));
    assert!(!view.apply(1, None));
    assert_eq!(fresh, address(&ui, "mac"));
    let menu = open_named(&mut ui, TITLE);
    batch(|| {
        drop(view);
        click(&mut ui, fresh);
        invoke(&mut ui, &menu, 1);
    });
    empty(&ui);
    assert!(events.borrow().is_empty());
}

#[test]
fn malformed_or_mixed_openings_never_leave_partial_content() {
    let (ui, mut view, events) = mount_header("windows");
    let mut rev = 0;
    for (path, bad) in [
        ("/version", json!(2)),
        ("/session", json!(WINDOW)),
        ("/canEdit", Value::Null),
        ("/profile", json!(" ")),
        ("/profile", json!("x".repeat(4097))),
        ("/profile", json!("Team\n")),
        ("/address/window", json!(SESSION)),
        ("/address/hint", json!("Trusted")),
        ("/address/label", json!("")),
        ("/promotion/style", json!("mac")),
        ("/promotion/session", json!(WINDOW)),
        ("/promotion/revision", json!(0)),
        ("/promotion/spaces", json!([])),
    ] {
        rev += 1;
        assert!(show(&mut view, header(rev, "windows")));
        rev += 1;
        let mut mixed = header(rev, "windows");
        *mixed.pointer_mut(path).unwrap() = bad;
        assert!(!show(&mut view, mixed));
        empty(&ui);
    }
    rev += 1;
    assert!(show(&mut view, header(rev, "windows")));
    let mut repeated = header(rev + 1, "windows");
    repeated["address"]["token"] = json!(token(rev));
    assert!(!show(&mut view, repeated));
    empty(&ui);
    let duplicate = header(rev + 2, "windows")
        .to_string()
        .replace("\"hint\":", "\"hint\":\"\",\"hint\":");
    assert!(!view.apply(rev + 2, Some(duplicate.as_bytes())));
    let mut oversized = header(rev + 3, "windows").to_string().into_bytes();
    oversized.resize(256 * 1024 + 1, b' ');
    assert!(!view.apply(rev + 3, Some(&oversized)));
    empty(&ui);
    assert!(events.borrow().is_empty());
}
