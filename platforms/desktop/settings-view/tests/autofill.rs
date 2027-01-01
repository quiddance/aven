#[path = "support/reveal.rs"]
mod reveal;
#[path = "support/startup.rs"]
pub mod startup;

use aven_settings_view::autofill::AutofillControls;
use eidos::{style, Ui};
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
