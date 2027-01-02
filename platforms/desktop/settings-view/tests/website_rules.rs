#[path = "support/menus.rs"]
pub mod menus;

use aven_settings_view::website_rules::WebsiteRules;
use eidos::{eidos_ui_event, eidos_ui_updates, Bytes, Commands, Ui};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const PICKER: &str = "Profile for b.example";
const REMOVE: &str = "Remove rule for b.example";
type Events = Rc<RefCell<Vec<String>>>;

fn mount(
    validate: impl Fn(u64, usize, &str) -> Option<u64> + 'static,
) -> (Ui, WebsiteRules, Events) {
    let mut ui = Ui::new("Settings", "space.aven.component", 580., 430.);
    let events = Events::default();
    let output = events.clone();
    let view = WebsiteRules::mount(&mut ui, WINDOW, SESSION, validate, move |bytes| {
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
        "draftProfile":1,"profiles":["Work|1","Work|1"],"rules":[{"host":"a.example","selected":0},{"host":"b.example","selected":1}]})
}

fn id(ui: &Ui, label: &str) -> u32 {
    ui.inspect()
        .iter()
        .find(|node| node.label == label)
        .unwrap_or_else(|| panic!("missing {label}"))
        .id
}

fn click(ui: &mut Ui, id: u32) {
    // SAFETY: the synthetic UI owns the synchronous event and no payload is read.
    unsafe {
        eidos_ui_event(ui, id, 0, Bytes::default(), 0);
    }
}

#[test]
fn duplicate_labels_preserve_selection_and_actions_are_scoped_and_single_use() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, events) = mount(|_, _, _| panic!("unexpected validation"));
        assert!(view.apply(1, Some(frame(1, style).to_string().as_bytes())));
        for text in [
            "Website Profiles",
            "Open a website with a specific profile in any Space. Rules match the exact host.",
            "a.example",
            "b.example",
        ] {
            assert!(ui.inspect().iter().any(|n| n.text == text));
        }
        let menu = id(&ui, PICKER);
        let remove = id(&ui, REMOVE);
        let done = id(&ui, "Done");
        menus::pick(&mut ui, menu, 2);
        menus::pick(&mut ui, menu, 1);
        assert!(events.borrow().is_empty());
        eidos::batch(|| {
            assert!(menus::pick(&mut ui, menu, 0));
            assert!(!view.reveal(1));
        });
        click(&mut ui, remove);
        click(&mut ui, done);
        assert_eq!(
            events.take(),
            [format!("1|{WINDOW}|{SESSION}|1|profile|1:0")]
        );

        assert!(view.apply(2, Some(frame(2, style).to_string().as_bytes())));
        assert!(view.reveal(2));
        assert!(!view.reveal(2));
        click(&mut ui, remove);
        click(&mut ui, done);
        menus::pick(&mut ui, menu, 1);
        assert!(events.borrow().is_empty());
        let current = id(&ui, REMOVE);
        click(&mut ui, current);
        click(&mut ui, current);
        assert_eq!(events.take(), [format!("1|{WINDOW}|{SESSION}|2|remove|1")]);

        let mut empty = frame(3, style);
        empty["rules"] = json!([]);
        assert!(view.apply(3, Some(empty.to_string().as_bytes())));
        assert!(ui
            .inspect()
            .iter()
            .any(|n| n.text == "No website profiles assigned"));
        assert!(!ui
            .inspect()
            .iter()
            .any(|n| n.label == PICKER || n.label == REMOVE));
        let done = id(&ui, "Done");
        click(&mut ui, done);
        click(&mut ui, done);
        assert_eq!(events.take(), [format!("1|{WINDOW}|{SESSION}|3|done|1")]);
    }
}

#[test]
fn invalid_replacements_retire_old_rows_and_reject_replay() {
    let (mut ui, mut view, events) = mount(|_, _, _| panic!("unexpected validation"));
    let rules = |count: usize| {
        Value::Array(
            (0..count)
                .map(|i| json!({"host":format!("{i:04}.example"),"selected":0}))
                .collect(),
        )
    };
    let mut revision = 0;
    for (key, value) in [
        ("window", json!(SESSION)),
        ("session", json!(WINDOW)),
        ("revision", json!(0)),
        ("version", json!(2)),
        ("style", json!("linux")),
        ("extra", json!(true)),
        ("draftProfile", Value::Null),
        ("draftProfile", json!(2)),
        ("draftProfile", json!(-1)),
        ("draftProfile", json!("0")),
        ("rules", Value::Null),
        ("rules", json!([["a", 0]])),
        ("rules", json!([{"host":"a","selected":2}])),
        ("rules", json!([{"host":"a","selected":-1}])),
        ("rules", json!([{"host":"a","selected":0,"extra":1}])),
        ("rules", json!([{"host":" ","selected":0}])),
        ("rules", json!([{"host":"a\n","selected":0}])),
        (
            "rules",
            json!([{"host":"a","selected":0},{"host":"a","selected":1}]),
        ),
        (
            "rules",
            json!([{"host":"b","selected":0},{"host":"a","selected":1}]),
        ),
        ("rules", rules(4097)),
        ("profiles", json!([])),
        ("profiles", json!(["a", "\t"])),
        ("profiles", json!(["a", " "])),
        ("profiles", json!(["a", "é".repeat(2049)])),
        ("profiles", json!(vec!["a"; 4097])),
        ("profiles", json!(vec!["a".repeat(4000); 259])),
    ] {
        revision += 1;
        assert!(view.apply(
            revision,
            Some(frame(revision, "mac").to_string().as_bytes())
        ));
        let remove = id(&ui, REMOVE);
        let menu = id(&ui, PICKER);
        revision += 1;
        let mut bad = frame(revision, "mac");
        bad[key] = value;
        assert!(
            !view.apply(revision, Some(bad.to_string().as_bytes())),
            "{key}"
        );
        click(&mut ui, remove);
        menus::pick(&mut ui, menu, 0);
        assert!(!ui.inspect().iter().any(|n| n.label == "Done"));
        assert!(!view.apply(
            revision,
            Some(frame(revision, "mac").to_string().as_bytes())
        ));
    }
    revision += 1;
    let mut large = frame(revision, "mac");
    large["profiles"] = json!(vec!["a".repeat(4096); 128]);
    // Fifteen rows would fit without the additional draft menu.
    large["rules"] = rules(15);
    assert!(!view.apply(revision, Some(large.to_string().as_bytes())));
    revision += 1;
    let mut oversized = frame(revision, "mac").to_string();
    oversized.push_str(&" ".repeat(1 << 20));
    assert!(!view.apply(revision, Some(oversized.as_bytes())));
    assert!(events.borrow().is_empty());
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

fn submit(ui: &mut Ui, id: u32) {
    // SAFETY: Return takes no payload and the UI is live throughout dispatch.
    unsafe {
        eidos_ui_event(ui, id, 3, Bytes::default(), 0);
    }
}

#[test]
fn draft_validation_tracks_commits_and_profile_without_replacing_the_field() {
    for style in ["mac", "windows"] {
        let log = Rc::new(RefCell::new(Vec::new()));
        let calls = log.clone();
        let (mut ui, mut view, events) = mount(move |revision, index, host| {
            calls.borrow_mut().push((revision, index, host.to_owned()));
            match host {
                "zero" => Some(0),
                "approved.example" => Some(81 + index as u64),
                _ => None,
            }
        });
        assert!(view.apply(1, Some(frame(1, style).to_string().as_bytes())));
        let field = id(&ui, "Website host");
        let picker = id(&ui, "Profile");
        let add = id(&ui, "Add");
        submit(&mut ui, field);
        click(&mut ui, add);
        input(&mut ui, field, "marked", 1);
        assert!(log.borrow().is_empty());
        input(&mut ui, field, "approved.example", 2);
        assert_eq!(log.take(), [(1, 1, "approved.example".to_owned())]);

        // An unchanged commit is deduplicated by Eidos. It must not lose the approval.
        input(&mut ui, field, "approved.example", 0);
        assert!(log.borrow().is_empty());
        // A pending local selection must never submit the old token.
        eidos::batch(|| {
            assert!(menus::pick(&mut ui, picker, 0));
            submit(&mut ui, field);
            click(&mut ui, add);
        });
        assert_eq!(log.take(), [(1, 0, "approved.example".to_owned())]);
        input(&mut ui, field, "other", 1);
        submit(&mut ui, field);
        click(&mut ui, add);
        assert!(log.borrow().is_empty());
        input(&mut ui, field, "invalid", 2);
        submit(&mut ui, field);
        click(&mut ui, add);
        input(&mut ui, field, "zero", 0);
        submit(&mut ui, field);
        click(&mut ui, add);
        assert!(events.borrow().is_empty());
        input(&mut ui, field, "approved.example", 0);
        assert_eq!(id(&ui, "Website host"), field);
        assert_eq!(id(&ui, "Profile"), picker);
        assert_eq!(id(&ui, "Add"), add);
        input(&mut ui, field, "approved.example", 0);
        click(&mut ui, add);
        submit(&mut ui, field);
        assert_eq!(events.take(), [format!("1|{WINDOW}|{SESSION}|1|add|81")]);

        log.take();
        assert!(view.apply(2, Some(frame(2, style).to_string().as_bytes())));
        click(&mut ui, add);
        submit(&mut ui, field);
        input(&mut ui, field, "approved.example", 0);
        menus::pick(&mut ui, picker, 1);
        assert!(log.borrow().is_empty());
        let field = id(&ui, "Website host");
        let add = id(&ui, "Add");
        input(&mut ui, field, "approved.example", 0);
        assert_eq!(log.take(), [(2, 1, "approved.example".to_owned())]);
        submit(&mut ui, field);
        click(&mut ui, add);
        assert_eq!(events.take(), [format!("1|{WINDOW}|{SESSION}|2|add|82")]);
    }
}

#[test]
fn pending_edits_and_missing_draft_revoke_prior_approval() {
    let (mut ui, mut view, events) = mount(|_, _, host| (host == "valid").then_some(9));
    assert!(view.apply(1, Some(frame(1, "mac").to_string().as_bytes())));
    let field = id(&ui, "Website host");
    let add = id(&ui, "Add");
    input(&mut ui, field, "valid", 0);
    eidos::batch(|| {
        input(&mut ui, field, "other", 0);
        submit(&mut ui, field);
        click(&mut ui, add);
    });
    input(&mut ui, field, "valid", 0);
    let mut missing = frame(2, "mac");
    missing.as_object_mut().unwrap().remove("draftProfile");
    assert!(!view.apply(2, Some(missing.to_string().as_bytes())));
    submit(&mut ui, field);
    click(&mut ui, add);
    assert!(events.borrow().is_empty());
}

#[test]
fn separate_placeholder_and_platform_ellipsis_keep_the_full_host() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, events) = mount(|_, _, _| panic!("placeholder is not a draft"));
        let host = format!("{}.{}.example", "a".repeat(60), "b".repeat(60));
        let mut data = frame(1, style);
        data["rules"] = json!([{"host":host,"selected":1}]);
        assert!(view.apply(1, Some(data.to_string().as_bytes())));
        let field = id(&ui, "Website host");
        let nodes = ui.inspect();
        assert!(nodes.iter().any(|n| n.id == field && n.text.is_empty()));
        let label = nodes
            .iter()
            .find(|n| n.kind == 2 && n.text == host)
            .unwrap()
            .id;
        assert_ne!(
            id(&ui, &format!("Profile for {host}")),
            id(&ui, &format!("Remove rule for {host}"))
        );
        let mut commands = Commands::default();
        // SAFETY: All native text buffers are inspected before the next UI mutation.
        unsafe {
            assert_eq!(eidos_ui_updates(&mut ui, &mut commands), 1);
            assert!(commands.len > 0 && !commands.data.is_null());
            let updates = std::slice::from_raw_parts(commands.data, commands.len);
            let text = |id, op| {
                updates.iter().find(|c| c.id == id && c.op == op).map(|c| {
                    assert!(!c.text.data.is_null());
                    std::slice::from_raw_parts(c.text.data, c.text.len)
                })
            };
            assert_eq!(text(field, 69), Some("example.com".as_bytes()));
            assert_eq!(
                text(label, 33),
                (style == "windows").then_some(host.as_bytes())
            );
            let mask = updates
                .iter()
                .rev()
                .find(|c| c.id == label && c.op == 5)
                .unwrap()
                .appearance
                .mask;
            // The middle mode includes the constrained measurement flag.
            assert_ne!(mask & (1 << 24), 0);
            assert_eq!(mask & (1 << 31) != 0, style == "mac");
        }
        assert!(events.borrow().is_empty());
    }
}

fn composition(ui: &mut Ui, field: u32, active: bool) {
    // SAFETY: This synchronous IME state notification carries no payload.
    assert_eq!(
        unsafe { eidos_ui_event(ui, field, 14, Bytes::default(), u8::from(active)) },
        1
    );
}

fn assert_add_enabled(ui: &mut Ui, add: u32, expected: bool) {
    let mut commands = Commands::default();
    // SAFETY: The command buffer is borrowed only for this synchronous check.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        assert!(commands.len > 0 && !commands.data.is_null());
        let last = std::slice::from_raw_parts(commands.data, commands.len)
            .iter()
            .rev()
            .find(|c| c.id == add && c.op == 5 && c.appearance.mask & (1 << 7) != 0)
            .unwrap();
        assert_eq!(last.appearance.enabled != 0, expected);
    }
}

#[test]
fn unchanged_composition_suspends_add_and_return_until_commit_or_cancel() {
    for style in ["mac", "windows"] {
        for commit in [false, true] {
            let calls = Rc::new(RefCell::new(Vec::new()));
            let log = calls.clone();
            let (mut ui, mut view, events) = mount(move |revision, index, host| {
                log.borrow_mut().push((revision, index, host.to_owned()));
                Some(42)
            });
            assert!(view.apply(1, Some(frame(1, style).to_string().as_bytes())));
            let field = id(&ui, "Website host");
            let add = id(&ui, "Add");
            input(&mut ui, field, "approved.example", 0);
            assert_add_enabled(&mut ui, add, true);
            eidos::batch(|| {
                composition(&mut ui, field, true);
                click(&mut ui, add);
                submit(&mut ui, field);
            });
            assert_add_enabled(&mut ui, add, false);
            input(&mut ui, field, "approved.example", 1);
            click(&mut ui, add);
            submit(&mut ui, field);
            assert!(events.borrow().is_empty());
            if commit {
                input(&mut ui, field, "approved.example", 2);
            } else {
                composition(&mut ui, field, false);
            }
            assert_add_enabled(&mut ui, add, true);
            assert_eq!(field, id(&ui, "Website host"));
            assert_eq!(calls.take(), [(1, 1, "approved.example".to_string())]);
            assert!(events.borrow().is_empty());
            if commit {
                submit(&mut ui, field);
            } else {
                click(&mut ui, add);
            }
            assert_eq!(events.take(), [format!("1|{WINDOW}|{SESSION}|1|add|42")]);
            click(&mut ui, add);
            submit(&mut ui, field);
            assert!(events.borrow().is_empty());
        }
    }
}
