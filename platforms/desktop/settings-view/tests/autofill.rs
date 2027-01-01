#[path = "support/reveal.rs"]
mod reveal;
#[path = "support/startup.rs"]
pub mod startup;

use aven_settings_view::autofill::AutofillControls;
use eidos::{eidos_ui_event, style, Bytes, Ui};
use serde_json::{json, Value};
use startup::toggle;
use std::{cell::RefCell, rc::Rc};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const FIELDS: [&str; 5] = [
    "passwordSuggestions",
    "offerToSavePasswords",
    "automaticSignIn",
    "fillAddresses",
    "fillPaymentMethods",
];
type Events = Rc<RefCell<Vec<String>>>;

fn labels(style: &str) -> [&'static str; 5] {
    [
        "Show built-in password suggestions",
        "Offer to save passwords",
        if style == "mac" {
            "Allow automatic sign-in on websites"
        } else {
            "Sign in automatically"
        },
        "Fill addresses and contact details",
        "Fill payment methods",
    ]
}

fn mount() -> (Ui, AutofillControls, Events) {
    let mut ui = Ui::new("Settings", "space.aven.component", 560., 400.);
    let events = Events::default();
    let output = events.clone();
    let mut group = None;
    ui.scroll(style! {height:120}, |ui| {
        group = AutofillControls::mount(ui, WINDOW, SESSION, move |bytes| {
            output
                .borrow_mut()
                .push(String::from_utf8(bytes.to_vec()).unwrap())
        });
    });
    ui.on_snapshot(|_| Ok(()));
    (ui, group.unwrap(), events)
}

fn frame(revision: u64, style: &str, mask: u64) -> Value {
    let mut f =
        json!({"version":1,"window":WINDOW,"session":SESSION,"revision":revision,"style":style});
    for (index, key) in FIELDS.iter().enumerate() {
        if mask & (1 << index) != 0 {
            f[*key] = json!({"checked":false,"enabled":true});
        }
    }
    f
}

fn switches(ui: &Ui) -> Vec<u32> {
    ui.inspect()
        .iter()
        .filter(|n| n.kind == 11)
        .map(|n| n.id)
        .collect()
}

#[test]
fn every_nonempty_subset_keeps_native_order_and_reveals_only_the_first_heading() {
    for style in ["mac", "windows"] {
        let (mut ui, mut group, events) = mount();
        for mask in 1..=31 {
            assert!(group.apply(mask, Some(frame(mask, style, mask).to_string().as_bytes())));
            let nodes = ui.inspect();
            assert!(!nodes.iter().any(|n| matches!(n.kind, 3 | 15)));
            let expected: Vec<_> = labels(style)
                .into_iter()
                .enumerate()
                .filter_map(|(index, label)| (mask & (1 << index) != 0).then_some(label))
                .collect();
            assert_eq!(
                nodes
                    .iter()
                    .filter(|n| n.kind == 11)
                    .map(|n| n.label.as_str())
                    .collect::<Vec<_>>(),
                expected
            );
            for title in expected {
                assert!(nodes.iter().any(|n| n.text == title));
            }
            for (heading, bits) in [("Passwords", 7), ("Form autofill", 24)] {
                assert_eq!(
                    nodes.iter().filter(|n| n.text == heading).count(),
                    usize::from(mask & bits != 0)
                );
            }
            assert_eq!(
                nodes
                    .iter()
                    .any(|n| n.text.starts_with("Use Autofill in Page Actions")),
                style == "mac" && mask & 1 != 0
            );
            assert_eq!(
                nodes
                    .iter()
                    .any(|n| n.text.starts_with("Password saving and filling")),
                mask & 7 != 0
            );
            let target = reveal::target(
                &ui,
                if mask & 7 != 0 {
                    "Passwords"
                } else {
                    "Form autofill"
                },
            );
            assert!(!group.reveal(mask - 1));
            assert!(group.reveal(mask));
            assert!(!group.reveal(mask));
            assert_eq!(reveal::requests(&mut ui), [target]);
        }
        assert!(events.borrow().is_empty());
    }
}

#[test]
fn disabled_or_unchanged_switches_leave_one_edit_for_the_whole_pane() {
    for style in ["mac", "windows"] {
        let (mut ui, mut group, events) = mount();
        let mut revision = 0;
        for (index, field) in FIELDS.into_iter().enumerate() {
            for checked in [false, true] {
                revision += 1;
                let mut f = frame(revision, style, 31);
                let disabled = (index + 1) % 5;
                f[FIELDS[disabled]]["enabled"] = json!(false);
                f[field]["checked"] = json!(checked);
                assert!(group.apply(revision, Some(f.to_string().as_bytes())));
                let ids = switches(&ui);
                assert!(!toggle(&mut ui, ids[disabled], true));
                assert!(toggle(&mut ui, ids[index], checked));
                assert!(events.borrow().is_empty());
                assert!(toggle(&mut ui, ids[index], !checked));
                for id in ids {
                    assert!(!toggle(&mut ui, id, true));
                }
                assert!(!group.reveal(revision));
                assert_eq!(
                    events.take(),
                    [format!(
                        "1|{WINDOW}|{SESSION}|{revision}|{field}|{}",
                        u8::from(!checked)
                    )]
                );
            }
        }
    }
}

#[test]
fn reject_null_positional_malformed_empty_or_wrong_scope_without_replaying() {
    let (mut ui, mut group, events) = mount();
    let mut invalid = vec![
        ("version", json!(2)),
        ("window", json!(SESSION)),
        ("session", json!(WINDOW)),
        ("revision", json!(0)),
        ("style", json!("other")),
        ("unexpected", json!(false)),
        ("managers", Value::Null),
        ("managers", json!(1)),
        ("managers", json!("true")),
        ("managers", json!({"enabled":true})),
        (FIELDS[0], json!(false)),
        (FIELDS[0], json!([true, false])),
        (FIELDS[0], json!({"checked":true})),
        (FIELDS[0], json!({"enabled":true})),
        (FIELDS[0], json!({"checked":true,"enabled":1})),
        (
            FIELDS[0],
            json!({"checked":true,"enabled":false,"other":true}),
        ),
    ];
    invalid.extend(FIELDS.map(|key| (key, Value::Null)));
    let mut revision = 1;
    assert!(!group.apply(
        revision,
        Some(frame(revision, "mac", 0).to_string().as_bytes())
    ));
    for (key, value) in invalid {
        revision += 1;
        assert!(group.apply(
            revision,
            Some(frame(revision, "mac", 31).to_string().as_bytes())
        ));
        let old = switches(&ui);
        revision += 1;
        let mut f = frame(revision, "windows", 31);
        f[key] = value;
        assert!(!group.apply(revision, Some(f.to_string().as_bytes())));
        assert!(switches(&ui).is_empty());
        assert!(!group.reveal(revision - 1));
        assert!(!group.apply(
            revision,
            Some(frame(revision, "mac", 31).to_string().as_bytes())
        ));
        for id in old {
            toggle(&mut ui, id, true);
        }
    }
    assert!(events.borrow().is_empty());
}

#[test]
fn pane_retirement_and_replacement_revoke_old_switches_without_resetting_revision() {
    let (mut ui, mut group, events) = mount();
    assert!(group.apply(2, Some(frame(2, "mac", 31).to_string().as_bytes())));
    let old = switches(&ui);
    assert!(!group.apply(0, None));
    assert!(switches(&ui).is_empty());
    assert!(!group.apply(2, Some(frame(2, "mac", 31).to_string().as_bytes())));
    assert!(group.apply(3, Some(frame(3, "mac", 31).to_string().as_bytes())));
    for id in old {
        toggle(&mut ui, id, true);
    }
    let prior = switches(&ui);
    eidos::batch(|| {
        assert!(group.apply(4, Some(frame(4, "mac", 31).to_string().as_bytes())));
        toggle(&mut ui, prior[0], true);
    });
    let current = switches(&ui);
    drop(group);
    toggle(&mut ui, current[0], true);
    assert!(events.borrow().is_empty());
}

fn click(ui: &mut Ui, id: u32) -> bool {
    // SAFETY: synchronous click without a payload on this owned UI.
    unsafe { eidos_ui_event(ui, id, 0, Bytes::default(), 0) == 1 }
}

fn managers(ui: &Ui) -> Vec<u32> {
    ui.inspect()
        .iter()
        .filter(|n| matches!(n.kind, 3 | 15))
        .map(|n| n.id)
        .collect()
}

#[test]
fn managers_keep_their_positions_even_when_switches_are_omitted() {
    for style in ["mac", "windows"] {
        let (mut ui, mut group, events) = mount();
        let mac = style == "mac";
        let titles = if mac {
            [
                "Open Password Manager…",
                "More Addresses…",
                "More Payment Methods…",
            ]
        } else {
            [
                "Manage Saved Passwords",
                "Manage Addresses",
                "Manage Payment Methods",
            ]
        };
        for mask in 0..=31 {
            let revision = mask + 1;
            let mut f = frame(revision, style, mask);
            f["managers"] = json!(true);
            assert!(group.apply(revision, Some(f.to_string().as_bytes())));
            let nodes = ui.inspect();
            let mut expected = vec!["Passwords"];
            for (index, label) in labels(style).into_iter().enumerate() {
                if mask & (1 << index) != 0 {
                    expected.push(label);
                }
                if index >= 2 {
                    expected.push(titles[index - 2]);
                }
                if index == 2 {
                    if mac {
                        expected.push("secure");
                    }
                    expected.push("Form autofill");
                }
            }
            if !mac {
                expected.push("secure");
            }
            let actual: Vec<_> = nodes
                .iter()
                .filter_map(|n| match n.kind {
                    3 => Some(n.text.as_str()),
                    11 | 15 => Some(n.label.as_str()),
                    _ if n.text == "Passwords" || n.text == "Form autofill" => {
                        Some(n.text.as_str())
                    }
                    _ if n.text.starts_with("Password saving and filling") => Some("secure"),
                    _ => None,
                })
                .collect();
            assert_eq!(actual, expected);
            assert_eq!(
                nodes.iter().filter(|n| n.text == "Open").count(),
                if mac { 0 } else { 3 }
            );
            for title in titles {
                assert!(nodes.iter().any(|n| n.text == title));
            }
            let target = reveal::target(&ui, "Passwords");
            assert!(group.reveal(revision));
            assert_eq!(reveal::requests(&mut ui), [target]);
        }
        assert!(events.borrow().is_empty());
    }
}

#[test]
fn managers_and_switches_share_one_scoped_action_per_revision() {
    for style in ["mac", "windows"] {
        let (mut ui, mut group, events) = mount();
        let mut apply = |revision, mask, enabled| {
            let mut f = frame(revision, style, mask);
            f["managers"] = json!(enabled);
            assert!(group.apply(revision, Some(f.to_string().as_bytes())));
        };
        for (index, key) in ["passwords", "addresses", "payments"]
            .into_iter()
            .enumerate()
        {
            let revision = index as u64 + 1;
            apply(revision, if index == 0 { 0 } else { 31 }, true);
            let ids = managers(&ui);
            assert!(click(&mut ui, ids[index]));
            for id in ids {
                assert!(!click(&mut ui, id));
            }
            for id in switches(&ui) {
                assert!(!toggle(&mut ui, id, true));
            }
            assert_eq!(
                events.take(),
                [format!("1|{WINDOW}|{SESSION}|{revision}|page|{key}")]
            );
        }
        apply(4, 0, false);
        let disabled = managers(&ui);
        assert_eq!(disabled.len(), 3);
        for id in disabled {
            assert!(!click(&mut ui, id));
        }
        apply(5, 31, true);
        let old = managers(&ui);
        eidos::batch(|| {
            apply(6, 31, true);
            click(&mut ui, old[0]);
        });
        let id = switches(&ui)[0];
        assert!(toggle(&mut ui, id, true));
        for id in managers(&ui) {
            assert!(!click(&mut ui, id));
        }
        assert_eq!(
            events.take(),
            [format!("1|{WINDOW}|{SESSION}|6|passwordSuggestions|1")]
        );
        apply(7, 31, true);
        let active = managers(&ui);
        drop(group);
        for id in active {
            click(&mut ui, id);
        }
        assert!(events.borrow().is_empty());
    }
}
