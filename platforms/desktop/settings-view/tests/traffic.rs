#[path = "support/menus.rs"]
pub mod menus;

use aven_settings_view::traffic::TrafficControl;
use eidos::{eidos_ui_event, eidos_ui_updates, Bytes, Commands, Ui};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const MENU: &str = "Default destination";
const UP: &str = "Move Rule Up";
const DOWN: &str = "Move Rule Down";
const REMOVE: &str = "Remove Rule";
const ENABLED: &str = "Enabled";
type Events = Rc<RefCell<Vec<String>>>;

fn mount() -> (Ui, TrafficControl, Events) {
    with_preview(|_, _| panic!("unexpected preview"))
}

fn with_preview(
    preview: impl Fn(u64, &str) -> Option<String> + 'static,
) -> (Ui, TrafficControl, Events) {
    with_edit(preview, |_, _, _| panic!("unexpected pattern edit"))
}

fn with_edit(
    preview: impl Fn(u64, &str) -> Option<String> + 'static,
    edit: impl Fn(u64, usize, &str) -> Option<(bool, bool)> + 'static,
) -> (Ui, TrafficControl, Events) {
    let mut ui = Ui::new("Settings", "space.aven.component", 760., 530.);
    let events = Events::default();
    let output = events.clone();
    let view = TrafficControl::mount(&mut ui, WINDOW, SESSION, preview, edit, move |bytes| {
        output
            .borrow_mut()
            .push(String::from_utf8(bytes.to_vec()).unwrap());
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, events)
}

fn frame(revision: u64, style: &str) -> Value {
    json!({"version":1,"window":WINDOW,"session":SESSION,"revision":revision,"style":style,
        "spaces":["Work","Home"],"fallback":2,"canAdd":true,"canSave":true,
        "rules":[{"enabled":true,"match":"Host","pattern":"one.example","space":1},
                 {"enabled":false,"match":"URL contains","pattern":"two","space":0}]})
}

fn unavailable(revision: u64, style: &str) -> Value {
    json!({"version":1,"window":WINDOW,"session":SESSION,"revision":revision,"style":style,
        "spaces":[],"rules":[],"fallback":0,"canAdd":false,"canSave":false,"unavailable":"Reopen Traffic Control."})
}

fn id(ui: &Ui, label: &str, row: usize) -> u32 {
    let mut ids: Vec<_> = ui
        .inspect()
        .iter()
        .filter(|node| node.label == label)
        .map(|node| node.id)
        .collect();
    ids.sort_unstable();
    ids[row]
}
fn click(ui: &mut Ui, id: u32) {
    // SAFETY: the UI owns the synchronous synthetic event and no payload is read.
    unsafe {
        eidos_ui_event(ui, id, 0, Bytes::default(), 0);
    }
}

#[test]
fn summaries_and_actions_preserve_owner_order_and_consume_one_revision() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, events) = mount();
        for (i, (title, row, suffix)) in [
            ("Add Rule", 0, "add|1"),
            (UP, 1, "up|1"),
            (DOWN, 0, "down|0"),
            (REMOVE, 0, "remove|0"),
            (REMOVE, 1, "remove|1"),
            ("Cancel", 0, "cancel|1"),
            ("Save", 0, "save|1"),
        ]
        .into_iter()
        .enumerate()
        {
            let revision = i as u64 + 1;
            assert!(view.apply(
                revision,
                Some(frame(revision, style).to_string().as_bytes())
            ));
            let mut nodes = ui.inspect();
            nodes.sort_by_key(|n| n.id);
            for text in [
                "Traffic Control",
                "For all other links",
                if style == "mac" {
                    "Routing rules"
                } else {
                    "Links from other apps use the first matching rule."
                },
            ] {
                assert!(nodes.iter().any(|n| n.text == text));
            }
            let summary = ["one.example", "two"];
            assert!(nodes
                .iter()
                .all(|n| !matches!(n.text.as_str(), "Enabled" | "Disabled")));
            let ids = [
                id(&ui, "Match", 0),
                id(&ui, "Space", 0),
                id(&ui, "Match", 1),
                id(&ui, "Space", 1),
            ];
            menus::assert_options(
                &mut ui,
                ids,
                [
                    &[
                        ("0:0", "Host"),
                        ("0:1", "URL contains"),
                        ("0:2", "URL starts with"),
                        ("0:3", "URL equals"),
                    ],
                    &[("0:0", "Work"), ("0:1", "Home")],
                    &[
                        ("1:0", "Host"),
                        ("1:1", "URL contains"),
                        ("1:2", "URL starts with"),
                        ("1:3", "URL equals"),
                    ],
                    &[("1:0", "Work"), ("1:1", "Home")],
                ],
                [0, 1, 1, 0],
            );
            let labels: Vec<_> = nodes
                .iter()
                .map(|n| n.text.as_str())
                .filter(|t| summary.contains(t))
                .collect();
            assert_eq!(labels, summary);
            for blocked in [id(&ui, UP, 0), id(&ui, DOWN, 1)] {
                click(&mut ui, blocked);
            }
            assert!(events.borrow().is_empty());
            let action = id(&ui, title, row);
            let menu = id(&ui, MENU, 0);
            click(&mut ui, action);
            click(&mut ui, action);
            menus::pick(&mut ui, menu, 1);
            assert!(!view.reveal(revision));
            assert_eq!(
                events.take(),
                [format!("1|{WINDOW}|{SESSION}|{revision}|{suffix}")]
            );
        }
    }
}

#[test]
fn fallback_includes_glance_current_and_duplicate_space_names() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, events) = mount();
        for index in 0..4 {
            let revision = index as u64 + 1;
            let mut f = frame(revision, style);
            f["spaces"] = json!(["Work", "Work"]);
            f["fallback"] = json!((index + 1) % 4);
            f["rules"][0]["pattern"] = json!("");
            f["rules"][0]["match"] = json!("URL starts with");
            f["rules"][1]["match"] = json!("URL equals");
            assert!(view.apply(revision, Some(f.to_string().as_bytes())));
            let menu = id(&ui, MENU, 0);
            menus::pick(&mut ui, menu, 4);
            menus::pick(&mut ui, menu, (index + 1) % 4);
            assert!(events.borrow().is_empty());
            eidos::batch(|| {
                assert!(menus::pick(&mut ui, menu, index));
                assert!(!view.reveal(revision));
            });
            assert_eq!(
                events.take(),
                [format!("1|{WINDOW}|{SESSION}|{revision}|fallback|{index}")]
            );
        }
    }
}

#[test]
fn empty_rules_keep_options_but_unavailability_retires_everything_except_cancel() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, events) = mount();
        let mut single = frame(1, style);
        single["rules"].as_array_mut().unwrap().pop();
        assert!(view.apply(1, Some(single.to_string().as_bytes())));
        let remove = id(&ui, REMOVE, 0);
        assert_eq!(ui.inspect().iter().any(|n| n.label == UP), style == "mac");

        let mut empty = frame(2, style);
        empty["rules"] = json!([]);
        empty["canAdd"] = json!(false);
        empty["canSave"] = json!(false);
        assert!(view.apply(2, Some(empty.to_string().as_bytes())));
        let text = if style == "mac" {
            "No routing rules"
        } else {
            "No rules yet. Links use the default destination below."
        };
        assert!(ui.inspect().iter().any(|n| n.text == text));
        let menu = id(&ui, MENU, 0);
        let cancel = id(&ui, "Cancel", 0);
        for button in [remove, id(&ui, "Save", 0), id(&ui, "Add Rule", 0)] {
            click(&mut ui, button);
        }
        assert!(events.borrow().is_empty());
        assert!(view.apply(3, Some(unavailable(3, style).to_string().as_bytes())));
        let nodes = ui.inspect();
        assert!(nodes.iter().any(|n| n.text == "Reopen Traffic Control."));
        assert!(!nodes.iter().any(|n| n.text == text
            || [UP, DOWN, REMOVE, MENU, "Save", "Add Rule", "Match", "Space"]
                .contains(&n.label.as_str())));
        menus::pick(&mut ui, menu, 0);
        click(&mut ui, cancel);
        assert!(events.borrow().is_empty());
        let current = id(&ui, "Cancel", 0);
        click(&mut ui, current);
        assert_eq!(events.take(), [format!("1|{WINDOW}|{SESSION}|3|cancel|1")]);
    }
}

#[test]
fn malformed_or_replayed_frames_revoke_controls() {
    let (mut ui, mut view, events) = mount();
    let mut revision = 0;
    for (key, value) in [
        ("window", json!(SESSION)),
        ("session", json!(WINDOW)),
        ("revision", json!(0)),
        ("version", json!(2)),
        ("style", json!("linux")),
        ("extra", json!(1)),
        ("unavailable", Value::Null),
        ("unavailable", json!("Locked")),
        ("spaces", json!([" ", "Home"])),
        ("spaces", json!(["Home", "a\nb"])),
        ("spaces", json!(vec!["a"; 4095])),
        ("spaces", json!(["Home", "é".repeat(2049)])),
        ("fallback", json!(4)),
        ("fallback", json!(-1)),
        ("canSave", json!(1)),
        ("canAdd", Value::Null),
        ("rules", json!([[true, "Host", "a", 0]])),
        (
            "rules",
            json!([{"enabled":true,"match":"host","pattern":"","space":1}]),
        ),
        (
            "rules",
            json!([{"enabled":true,"match":"Host","pattern":"a","space":2}]),
        ),
        (
            "rules",
            json!([{"enabled":true,"match":"Host","pattern":"a\n","space":1}]),
        ),
        (
            "rules",
            json!([{"enabled":true,"match":"Host","pattern":"a","space":1,"extra":0}]),
        ),
        (
            "rules",
            json!(vec![frame(1, "mac")["rules"][0].clone(); 4097]),
        ),
    ] {
        revision += 1;
        assert!(view.apply(
            revision,
            Some(frame(revision, "mac").to_string().as_bytes())
        ));
        let save = id(&ui, "Save", 0);
        let stale = id(&ui, "Space", 0);
        revision += 1;
        let mut bad = frame(revision, "mac");
        bad[key] = value;
        assert!(
            !view.apply(revision, Some(bad.to_string().as_bytes())),
            "{key}"
        );
        click(&mut ui, save);
        menus::pick(&mut ui, stale, 0);
        assert!(!ui.inspect().iter().any(|n| n.label == "Cancel"));
        assert!(!view.apply(
            revision,
            Some(frame(revision, "mac").to_string().as_bytes())
        ));
    }
    for (key, value) in [
        ("spaces", json!(["Home"])),
        ("canSave", json!(true)),
        ("fallback", json!(1)),
        ("unavailable", json!(" ")),
    ] {
        revision += 1;
        let mut bad = unavailable(revision, "windows");
        bad[key] = value;
        assert!(!view.apply(revision, Some(bad.to_string().as_bytes())));
    }
    revision += 1;
    let mut large = frame(revision, "windows").to_string();
    large.push_str(&" ".repeat(1 << 20));
    assert!(!view.apply(revision, Some(large.as_bytes())));
    assert!(events.borrow().is_empty());
}

#[test]
fn rule_pickers_send_scoped_indices_and_reject_stale_or_pending_choices() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, events) = mount();
        let mut retired = None;
        for (i, (field, row, selected, next)) in [
            ("Match", 0, 0, 1),
            ("Match", 1, 1, 0),
            ("Match", 1, 1, 2),
            ("Match", 0, 0, 3),
            ("Space", 0, 1, 0),
            ("Space", 1, 0, 1),
        ]
        .into_iter()
        .enumerate()
        {
            let revision = i as u64 + 1;
            let mut f = frame(revision, style);
            f["spaces"] = json!(["Work", "Work"]);
            assert!(view.apply(revision, Some(f.to_string().as_bytes())));
            if let Some((old, index)) = retired {
                menus::pick(&mut ui, old, index);
            }
            let menu = id(&ui, field, row);
            let fallback = id(&ui, MENU, 0);
            let other = id(&ui, if field == "Match" { "Space" } else { "Match" }, 0);
            menus::pick(&mut ui, menu, if field == "Space" { 2 } else { 4 });
            menus::pick(&mut ui, menu, selected);
            assert!(events.borrow().is_empty());
            eidos::batch(|| {
                assert!(menus::pick(&mut ui, menu, next));
                assert!(!view.reveal(revision));
            });
            menus::pick(&mut ui, other, if field == "Match" { 0 } else { 3 });
            menus::pick(&mut ui, fallback, 1);
            let name = field.to_ascii_lowercase();
            assert_eq!(
                events.take(),
                [format!(
                    "1|{WINDOW}|{SESSION}|{revision}|{name}|{row}:{next}"
                )]
            );
            retired = Some((menu, selected));
        }
        let old = id(&ui, "Space", 1);
        eidos::batch(|| {
            assert!(view.apply(7, Some(frame(7, style).to_string().as_bytes())));
            menus::pick(&mut ui, old, 0);
        });
        let current = id(&ui, "Match", 0);
        eidos::batch(|| {
            assert!(menus::pick(&mut ui, current, 3));
            assert!(view.apply(8, Some(unavailable(8, style).to_string().as_bytes())));
        });
        assert!(events.borrow().is_empty());
    }
}

#[test]
fn menu_expansion_counts_the_fallback_and_each_rule() {
    let (_ui, mut view, _events) = mount();
    let mut f = frame(1, "mac");
    // Without fallback overhead the space labels would fit the per-menu limit.
    let mut labels = vec!["a".repeat(4032); 256];
    labels[0].truncate(4031);
    f["spaces"] = json!(labels);
    let bytes = serde_json::to_vec(&f).unwrap();
    assert!(bytes.len() < 1 << 20);
    assert!(!view.apply(1, Some(&bytes)));

    f["revision"] = json!(2);
    f["spaces"] = json!(vec!["a".repeat(4096); 128]);
    // Fifteen row menus fit, but the additional fallback exceeds 8 MiB.
    f["rules"] = json!(vec![f["rules"][0].clone(); 15]);
    assert!(!view.apply(2, Some(f.to_string().as_bytes())));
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

const TEST_URL: &str = "Test a URL…";

fn hint(ui: &Ui) -> Option<String> {
    ui.inspect()
        .into_iter()
        .find(|n| n.text.starts_with("Opens in "))
        .map(|n| n.text)
}

#[test]
fn preview_resolves_only_committed_drafts_and_refreshes_with_the_owner() {
    for style in ["mac", "windows"] {
        let calls = Rc::new(RefCell::new(Vec::new()));
        let log = calls.clone();
        let (mut ui, mut view, events) = with_preview(move |revision, text| {
            log.borrow_mut().push((revision, text.to_owned()));
            match (revision, text) {
                (1, "draft") => Some("Home".into()),
                (2, "draft") => Some("Current Space".into()),
                _ => None,
            }
        });
        assert!(view.apply(1, Some(frame(1, style).to_string().as_bytes())));
        let field = id(&ui, TEST_URL, 0);
        assert!(field > id(&ui, MENU, 0));
        input(&mut ui, field, "dr", 1);
        assert!(calls.borrow().is_empty());
        input(&mut ui, field, "draft", 2);
        assert_eq!(hint(&ui).as_deref(), Some("Opens in Home"));
        input(&mut ui, field, "pending", 1);
        assert_eq!(hint(&ui), None);
        assert_eq!(calls.take(), [(1, "draft".to_string())]);
        input(&mut ui, field, "unmatched", 2);
        assert_eq!(hint(&ui), None);
        input(&mut ui, field, "draft", 0);
        assert_eq!(
            calls.take(),
            [(1, "unmatched".to_owned()), (1, "draft".to_owned())]
        );
        assert_eq!(field, id(&ui, TEST_URL, 0));
        assert!(events.borrow().is_empty());

        let menu = id(&ui, MENU, 0);
        assert!(menus::pick(&mut ui, menu, 1));
        assert_eq!(hint(&ui), None);
        assert_eq!(
            events.take(),
            [format!("1|{WINDOW}|{SESSION}|1|fallback|1")]
        );
        let mut refreshed = frame(2, style);
        refreshed["fallback"] = json!(1);
        assert!(view.apply(2, Some(refreshed.to_string().as_bytes())));
        let next = id(&ui, TEST_URL, 0);
        assert_ne!(next, field);
        assert!(ui
            .inspect()
            .iter()
            .any(|n| n.id == next && n.text == "draft"));
        input(&mut ui, field, "stale", 0);
        assert_eq!(calls.take(), [(2, "draft".to_owned())]);
        assert_eq!(hint(&ui).as_deref(), Some("Opens in Current Space"));
        let up = id(&ui, UP, 1);
        click(&mut ui, up);
        assert_eq!(hint(&ui), None);
        assert!(view.apply(3, Some(frame(3, style).to_string().as_bytes())));
        assert_eq!(calls.take(), [(3, "draft".to_owned())]);
        assert_eq!(hint(&ui), None);
    }
}

#[test]
fn empty_and_oversized_edits_clear_the_result_without_calling_the_owner() {
    let calls = Rc::new(RefCell::new(Vec::new()));
    let log = calls.clone();
    let (mut ui, mut view, events) = with_preview(move |revision, text| {
        log.borrow_mut().push((revision, text.len()));
        Some("Glance".into())
    });
    assert!(view.apply(1, Some(frame(1, "windows").to_string().as_bytes())));
    let field = id(&ui, TEST_URL, 0);
    let limit = "é".repeat(8192);
    for invalid in [String::new(), format!("{limit}x")] {
        input(&mut ui, field, &limit, 0);
        assert_eq!(hint(&ui).as_deref(), Some("Opens in Glance"));
        input(&mut ui, field, &invalid, 0);
        assert_eq!(hint(&ui), None);
        assert_eq!(calls.take(), [(1, 16_384)]);
    }
    assert!(view.apply(2, Some(frame(2, "windows").to_string().as_bytes())));
    assert!(calls.borrow().is_empty());
    assert!(events.borrow().is_empty());
}

#[test]
fn invalid_replayed_unavailable_cleared_and_closed_sheets_forget_test_input() {
    for end in [
        "malformed",
        "replay",
        "unavailable",
        "clear",
        "Cancel",
        "Save",
    ] {
        let (mut ui, mut view, _events) = with_preview(|revision, _| {
            assert_eq!(revision, 1);
            Some("Work".into())
        });
        assert!(view.apply(1, Some(frame(1, "mac").to_string().as_bytes())));
        let field = id(&ui, TEST_URL, 0);
        input(&mut ui, field, "draft", 0);
        assert_eq!(hint(&ui).as_deref(), Some("Opens in Work"));
        match end {
            "malformed" => assert!(!view.apply(2, Some(b"{}"))),
            "replay" => assert!(!view.apply(1, Some(frame(1, "mac").to_string().as_bytes()))),
            "unavailable" => {
                assert!(view.apply(2, Some(unavailable(2, "mac").to_string().as_bytes())))
            }
            "clear" => assert!(!view.apply(2, None)),
            title => {
                let action = id(&ui, title, 0);
                click(&mut ui, action);
            }
        }
        assert_eq!(hint(&ui), None);
        assert!(!ui.inspect().iter().any(|n| n.text == "draft"));
        assert!(view.apply(3, Some(frame(3, "mac").to_string().as_bytes())));
        input(&mut ui, field, "stale", 0);
        assert!(ui
            .inspect()
            .iter()
            .any(|n| n.label == TEST_URL && n.text.is_empty()));
        assert_eq!(hint(&ui), None);
    }
}

#[test]
fn pattern_edits_keep_fields_and_wait_for_every_row_before_preview_and_save() {
    for style in ["mac", "windows"] {
        let calls = Events::default();
        let previews = calls.clone();
        let edits = calls.clone();
        let (mut ui, mut view, events) = with_edit(
            move |revision, url| {
                previews
                    .borrow_mut()
                    .push(format!("preview {revision} {url}"));
                Some("Work".into())
            },
            move |revision, row, text| {
                edits
                    .borrow_mut()
                    .push(format!("edit {revision} {row} {text}"));
                if text == "reject" {
                    None
                } else {
                    Some((!text.is_empty(), false))
                }
            },
        );
        assert!(view.apply(1, Some(frame(1, style).to_string().as_bytes())));
        let test = id(&ui, TEST_URL, 0);
        let first = id(&ui, "Pattern", 0);
        let second = id(&ui, "Pattern", 1);
        let save = id(&ui, "Save", 0);
        let add = id(&ui, "Add Rule", 0);
        input(&mut ui, test, "draft", 0);
        assert_eq!(calls.take(), ["preview 1 draft"]);

        input(&mut ui, first, "composing", 1);
        click(&mut ui, save);
        assert_eq!(hint(&ui), None);
        assert!(calls.borrow().is_empty());
        input(&mut ui, second, "two changed", 0);
        click(&mut ui, save);
        assert_eq!(calls.take(), ["edit 1 1 two changed"]);
        assert_eq!(hint(&ui), None);
        input(&mut ui, first, "reject", 2);
        input(&mut ui, second, "reject", 0);
        input(&mut ui, first, "accepted", 0);
        click(&mut ui, save);
        assert_eq!(
            calls.take(),
            ["edit 1 0 reject", "edit 1 1 reject", "edit 1 0 accepted"]
        );
        assert_eq!(hint(&ui), None);
        assert!(!view.reveal(1));
        input(&mut ui, second, "corrected", 0);
        assert_eq!(calls.take(), ["edit 1 1 corrected", "preview 1 draft"]);
        assert_eq!(hint(&ui).as_deref(), Some("Opens in Work"));

        input(&mut ui, first, "", 0);
        click(&mut ui, save);
        assert_eq!(calls.take(), ["edit 1 0 ", "preview 1 draft"]);
        input(&mut ui, first, "final", 0);
        assert_eq!(calls.take(), ["edit 1 0 final", "preview 1 draft"]);
        assert_eq!(first, id(&ui, "Pattern", 0));
        assert_eq!(second, id(&ui, "Pattern", 1));
        assert_eq!(test, id(&ui, TEST_URL, 0));
        click(&mut ui, add);
        assert!(events.borrow().is_empty());
        click(&mut ui, save);
        assert_eq!(events.take(), [format!("1|{WINDOW}|{SESSION}|1|save|1")]);
        input(&mut ui, first, "late", 0);
        assert!(calls.borrow().is_empty());
    }
}

#[test]
fn owner_rejections_reach_cancel_and_stale_patterns_cannot_edit_a_new_frame() {
    let calls = Events::default();
    let edits = calls.clone();
    let (mut ui, mut view, events) = with_edit(
        |_, _| None,
        move |revision, row, text| {
            assert_eq!((revision, row), (1, 0));
            edits.borrow_mut().push(text.to_owned());
            None
        },
    );
    assert!(view.apply(1, Some(frame(1, "mac").to_string().as_bytes())));
    let first = id(&ui, "Pattern", 0);
    let save = id(&ui, "Save", 0);
    let cancel = id(&ui, "Cancel", 0);
    let oversized = "é".repeat(2049);
    eidos::batch(|| {
        input(&mut ui, first, &oversized, 0);
        click(&mut ui, save);
    });
    input(&mut ui, first, "a\nb", 0);
    assert_eq!(calls.take(), [oversized, "a\nb".into()]);
    click(&mut ui, save);
    click(&mut ui, cancel);
    assert_eq!(events.take(), [format!("1|{WINDOW}|{SESSION}|1|cancel|1")]);
    assert!(view.apply(2, Some(frame(2, "mac").to_string().as_bytes())));
    input(&mut ui, first, "stale", 0);
    let second = id(&ui, "Pattern", 1);
    eidos::batch(|| {
        assert!(view.apply(3, Some(unavailable(3, "mac").to_string().as_bytes())));
        input(&mut ui, second, "unavailable", 0);
    });
    assert!(calls.borrow().is_empty());
    assert!(!ui.inspect().iter().any(|n| n.label == "Pattern"));
}

#[test]
fn owner_can_enable_add_and_withdraw_save_without_replacing_the_frame() {
    let (mut ui, mut view, events) = with_edit(|_, _| None, |_, _, _| Some((false, true)));
    let mut f = frame(1, "windows");
    f["canAdd"] = json!(false);
    assert!(view.apply(1, Some(f.to_string().as_bytes())));
    let add = id(&ui, "Add Rule", 0);
    let save = id(&ui, "Save", 0);
    let pattern = id(&ui, "Pattern", 1);
    click(&mut ui, add);
    input(&mut ui, pattern, "", 0);
    click(&mut ui, save);
    click(&mut ui, add);
    assert_eq!(events.take(), [format!("1|{WINDOW}|{SESSION}|1|add|1")]);
}

#[test]
fn pending_patterns_suspend_all_rule_actions_until_correction() {
    for style in ["mac", "windows"] {
        for phase in [0, 1] {
            for (title, row, index, suffix) in [
                ("Match", 0, Some(2), "match|0:2"),
                ("Space", 1, Some(1), "space|1:1"),
                (MENU, 0, Some(0), "fallback|0"),
                (DOWN, 0, None, "down|0"),
                (UP, 1, None, "up|1"),
                (REMOVE, 1, None, "remove|1"),
                (ENABLED, 1, None, "enabled|1:1"),
                ("Cancel", 0, None, "cancel|1"),
            ] {
                let (mut ui, mut view, events) = with_edit(
                    |_, _| None,
                    |revision, row, text| {
                        assert_eq!((revision, row), (1, 0));
                        (text == "fixed").then_some((true, true))
                    },
                );
                assert!(view.apply(1, Some(frame(1, style).to_string().as_bytes())));
                let field = id(&ui, "Pattern", 0);
                let control = id(&ui, title, row);
                let buttons = [
                    id(&ui, ENABLED, 1),
                    id(&ui, UP, 1),
                    id(&ui, DOWN, 0),
                    id(&ui, REMOVE, 1),
                    id(&ui, "Save", 0),
                    id(&ui, "Add Rule", 0),
                ];
                let menus = [
                    (id(&ui, "Match", 0), 2),
                    (id(&ui, "Space", 1), 1),
                    (id(&ui, MENU, 0), 0),
                ];
                let attempt = |ui: &mut Ui| {
                    for button in buttons {
                        click(ui, button);
                    }
                    for (menu, index) in menus {
                        menus::pick(ui, menu, index);
                    }
                };
                // Exercise both queued edits before native disabling and
                // input against the disabled controls after the batch.
                eidos::batch(|| {
                    input(&mut ui, field, "pending", phase);
                    attempt(&mut ui);
                });
                attempt(&mut ui);
                assert!(events.borrow().is_empty());
                assert!(!view.reveal(1));
                if title != "Cancel" {
                    input(&mut ui, field, "fixed", if phase == 1 { 2 } else { 0 });
                    assert_eq!(field, id(&ui, "Pattern", 0));
                    assert!(events.borrow().is_empty());
                    assert!(view.reveal(1));
                }
                if let Some(index) = index {
                    assert!(menus::pick(&mut ui, control, index));
                } else {
                    click(&mut ui, control);
                }
                assert_eq!(events.take(), [format!("1|{WINDOW}|{SESSION}|1|{suffix}")]);
            }
        }
    }
}

#[test]
fn marked_url_returning_to_committed_text_does_not_repeat_owner_lookup() {
    let calls = Events::default();
    let previews = calls.clone();
    let (mut ui, mut view, events) = with_preview(move |_, url| {
        previews.borrow_mut().push(url.to_owned());
        Some("Home".into())
    });
    assert!(view.apply(1, Some(frame(1, "mac").to_string().as_bytes())));
    let field = id(&ui, TEST_URL, 0);
    input(&mut ui, field, "A", 0);
    assert_eq!(calls.take(), ["A"]);
    input(&mut ui, field, "B", 1);
    assert_eq!(hint(&ui), None);
    input(&mut ui, field, "A", 1);
    assert!(calls.borrow().is_empty());
    input(&mut ui, field, "C", 2);
    assert_eq!(calls.take(), ["C"]);
    assert!(events.borrow().is_empty());
}

fn marks(ui: &mut Ui) -> Vec<(u32, u32)> {
    let mut commands = Commands::default();
    // SAFETY: Inspect the borrowed buffer before the next UI operation.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        assert!(commands.len > 0 && !commands.data.is_null());
        std::slice::from_raw_parts(commands.data, commands.len)
            .iter()
            .filter(|c| c.kind == 21 && c.op == 42)
            .map(|c| (c.id, c.index))
            .collect()
    }
}

#[test]
fn enabled_marks_follow_the_owner_and_consume_one_current_action() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, events) = mount();
        let mut old = None;
        for (revision, row, next) in [(1, 0, 0), (2, 1, 1)] {
            let mut data = frame(revision, style);
            data["canSave"] = json!(false);
            assert!(view.apply(revision, Some(data.to_string().as_bytes())));
            let boxes = [id(&ui, ENABLED, 0), id(&ui, ENABLED, 1)];
            let nodes = ui.inspect();
            for (index, check) in boxes.iter().enumerate() {
                let control = nodes.iter().find(|n| n.id == *check).unwrap();
                assert_eq!(control.kind, 21);
                assert!(control.text.is_empty());
                let picker = id(&ui, "Match", index);
                assert!(control.id < picker);
                assert_eq!(
                    control.parent,
                    nodes.iter().find(|n| n.id == picker).unwrap().parent
                );
            }
            assert_eq!(marks(&mut ui), [(boxes[0], 1), (boxes[1], 0)]);
            if let Some(previous) = old {
                click(&mut ui, previous);
            }
            assert!(events.borrow().is_empty());
            eidos::batch(|| {
                click(&mut ui, boxes[row]);
                click(&mut ui, boxes[row]);
                click(&mut ui, boxes[1 - row]);
            });
            assert_eq!(marks(&mut ui), [(boxes[row], next)]);
            assert_eq!(
                events.take(),
                [format!(
                    "1|{WINDOW}|{SESSION}|{revision}|enabled|{row}:{next}"
                )]
            );
            old = Some(boxes[row]);
        }
        assert!(view.apply(3, Some(frame(3, style).to_string().as_bytes())));
        let current = id(&ui, ENABLED, 0);
        eidos::batch(|| {
            assert!(view.apply(4, Some(unavailable(4, style).to_string().as_bytes())));
            click(&mut ui, current);
        });
        assert!(!ui.inspect().iter().any(|n| n.label == ENABLED));
        click(&mut ui, current);
        assert!(view.apply(5, Some(frame(5, style).to_string().as_bytes())));
        let last = id(&ui, ENABLED, 1);
        eidos::batch(|| {
            drop(view);
            click(&mut ui, last);
        });
        assert!(events.borrow().is_empty());
    }
}

#[test]
fn unchanged_pattern_composition_blocks_a_peer_checkbox_until_it_ends() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, events) = mount();
        assert!(view.apply(1, Some(frame(1, style).to_string().as_bytes())));
        let field = id(&ui, "Pattern", 0);
        let check = id(&ui, ENABLED, 1);
        let compose = |ui: &mut Ui, active: bool| {
            // SAFETY: Native composition state carries no text or borrowed payload.
            assert_eq!(
                unsafe { eidos_ui_event(ui, field, 14, Bytes::default(), u8::from(active)) },
                1
            );
        };
        eidos::batch(|| {
            compose(&mut ui, true);
            click(&mut ui, check);
        });
        click(&mut ui, check);
        assert!(!view.reveal(1));
        compose(&mut ui, false);
        assert!(view.reveal(1));
        assert!(events.borrow().is_empty());
        click(&mut ui, check);
        assert_eq!(
            events.take(),
            [format!("1|{WINDOW}|{SESSION}|1|enabled|1:1")]
        );
    }
}
