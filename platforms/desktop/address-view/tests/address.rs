use aven_address_view::{AddressView, Host};
use eidos::{batch, eidos_ui_event, eidos_ui_updates, Bytes, Commands, Ui};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const FRAMES: &str = include_str!("fixtures/address-v1.jsonl");
type Events = Rc<RefCell<Vec<Vec<u8>>>>;

fn mount(host: Host) -> (Ui, AddressView, Events) {
    let mut ui = Ui::new("Address", "space.aven.component", 320., 44.);
    let events = Events::default();
    let sink = events.clone();
    let view = AddressView::mount(&mut ui, host, WINDOW, move |bytes| {
        sink.borrow_mut().push(bytes.to_vec())
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, events)
}

fn click(ui: &mut Ui, id: u32) {
    // SAFETY: the owned UI and empty event bytes live through this synchronous call.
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

fn button(ui: &Ui, name: &str) -> u32 {
    let nodes: Vec<_> = ui
        .inspect()
        .into_iter()
        .filter(|n| !n.label.is_empty())
        .collect();
    assert_eq!(nodes.len(), 1);
    assert_eq!(nodes[0].label, name);
    nodes[0].id
}

#[test]
fn host_names_visible_labels_and_exact_single_use_intents() {
    for host in [Host::Mac, Host::Windows] {
        let (mut ui, mut view, events) = mount(host);
        let mut retained = None;
        assert_eq!(FRAMES.lines().count(), 6);
        for (i, line) in FRAMES.lines().enumerate() {
            let f: Value = serde_json::from_str(line).unwrap();
            assert!(view.apply(i as u64 + 1, 1, Some(line.as_bytes())));
            let label = f["label"].as_str().unwrap();
            let hint = f["hint"].as_str().unwrap();
            let name = match host {
                Host::Mac => "Address bar".to_owned(),
                Host::Windows if hint.is_empty() => label.to_owned(),
                Host::Windows => format!("Not secure, {label}"),
            };
            let id = button(&ui, &name);
            assert_eq!(*retained.get_or_insert(id), id);
            let texts: Vec<_> = ui
                .inspect()
                .into_iter()
                .filter(|n| !n.text.is_empty())
                .map(|n| n.text)
                .collect();
            assert_eq!(texts, [label]);
            click(&mut ui, id);
            click(&mut ui, id);
            let token = f["token"].as_str().unwrap();
            let expected = format!("1|{WINDOW}|{token}|edit-current");
            assert_eq!(expected.len(), 88);
            assert_eq!(events.take(), [expected.as_bytes()]);
        }
    }
}

#[test]
fn changes_revoke_actions_even_during_a_batch() {
    let (mut ui, mut view, events) = mount(Host::Mac);
    let f: Vec<_> = FRAMES.lines().map(str::as_bytes).collect();
    assert!(view.apply(1, 1, Some(f[0])));
    let old = button(&ui, "Address bar");
    batch(|| {
        assert!(view.apply(2, 2, Some(f[1])));
        click(&mut ui, old);
    });
    let new = button(&ui, "Address bar");
    assert_ne!(old, new);
    click(&mut ui, old);
    batch(|| {
        assert!(!view.apply(3, 2, None));
        assert!(view.apply(4, 2, Some(f[2])));
        click(&mut ui, new);
    });
    let current = button(&ui, "Address bar");
    assert_ne!(new, current);
    batch(|| {
        drop(view);
        click(&mut ui, current);
    });
    assert!(events.borrow().is_empty());
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.text.is_empty() && n.label.is_empty()));
}

#[test]
fn stale_or_repeated_bindings_clear_and_require_a_new_frame() {
    let (mut ui, mut view, events) = mount(Host::Mac);
    assert!(AddressView::mount(&mut ui, Host::Mac, "invalid", |_| {}).is_none());
    let f: Vec<_> = FRAMES.lines().map(str::as_bytes).collect();
    assert!(!view.apply(0, 1, Some(f[0])));
    assert!(!view.apply(1, 0, Some(f[0])));
    assert!(view.apply(2, 2, Some(f[0])));
    let id = button(&ui, "Address bar");
    assert!(!view.apply(3, 2, Some(f[0])));
    assert!(!view.apply(3, 2, Some(f[1])));
    assert!(!view.apply(4, 1, Some(f[1])));
    click(&mut ui, id);
    assert!(events.borrow().is_empty());
    assert!(view.apply(5, 2, Some(f[1])));
    assert!(!view.apply(2, 2, Some(f[0])));
    assert!(ui.inspect().iter().all(|node| node.label.is_empty()));
}

#[test]
fn malformed_input_revokes_live_content() {
    let start = FRAMES.lines().next().unwrap();
    let valid = FRAMES.lines().nth(1).unwrap();
    let f: Value = serde_json::from_str(valid).unwrap();
    let mut invalid = vec![
        vec![255],
        vec![b' '; (1 << 20) + 1],
        valid.replacen('{', r#"{"version":1,"#, 1).into_bytes(),
        serde_json::to_vec(&json!([1, WINDOW, f["token"], f["label"], ""])).unwrap(),
    ];
    for (key, value) in [
        ("version", json!(2)),
        ("token", json!("bad")),
        ("window", json!(f["token"])),
        ("window", json!(WINDOW.to_lowercase())),
        ("label", json!("")),
        ("label", json!("  ")),
        ("label", json!("x\u{0085}")),
        ("label", json!("x\0")),
        ("hint", json!("untrusted")),
        ("url", json!("extra")),
    ] {
        let mut bad = f.clone();
        bad[key] = value;
        invalid.push(serde_json::to_vec(&bad).unwrap());
    }
    for bytes in invalid {
        let (mut ui, mut view, events) = mount(Host::Windows);
        assert!(view.apply(1, 1, Some(start.as_bytes())));
        let old = button(&ui, "Search or Enter URL…");
        assert!(!view.apply(2, 1, Some(&bytes)));
        assert!(ui
            .inspect()
            .iter()
            .all(|n| n.label.is_empty() && n.text.is_empty()));
        click(&mut ui, old);
        assert!(events.borrow().is_empty());
        assert!(ui.inspect().iter().all(|node| node.label.is_empty()));
        assert!(view.apply(3, 1, Some(valid.as_bytes())));
    }
}

#[test]
fn retained_click_never_crosses_pending_refresh() {
    let (mut ui, mut view, events) = mount(Host::Mac);
    let f: Vec<_> = FRAMES.lines().map(str::as_bytes).collect();
    assert!(view.apply(1, 1, Some(f[0])));
    let id = button(&ui, "Address bar");
    batch(|| {
        assert!(view.apply(2, 1, Some(f[1])));
        click(&mut ui, id);
    });
    assert!(events.borrow().is_empty());
    assert_eq!(button(&ui, "Address bar"), id);
    click(&mut ui, id);
    assert_eq!(
        events.take(),
        [format!("1|{WINDOW}|AAAAAAAA-BBBB-CCCC-DDDD-000000000012|edit-current").as_bytes()]
    );
}

#[test]
fn retained_buttons_set_and_clear_the_native_warning() {
    let frames: Vec<_> = FRAMES.lines().collect();
    for host in [Host::Mac, Host::Windows] {
        let (mut ui, mut view, _) = mount(host);
        let mut retained = None;
        let normal = match host {
            Host::Mac => "",
            Host::Windows => "Open Location",
        };
        for (i, hint) in ["Connection is not secure", normal].iter().enumerate() {
            assert!(view.apply(1 + i as u64, 1, Some(frames[2 + i].as_bytes())));
            let id = ui
                .inspect()
                .into_iter()
                .find(|n| !n.label.is_empty())
                .unwrap()
                .id;
            assert_eq!(*retained.get_or_insert(id), id);
            let mut commands = Commands::default();
            let mut found = false;
            let mut tooltip = false;
            // SAFETY: the root owns the batch until the next update. No borrowed bytes escape.
            unsafe {
                assert_eq!(eidos_ui_updates(&mut ui, &mut commands), 1);
                for index in 0..commands.len {
                    let cmd = &*commands.data.add(index);
                    if cmd.op == 33 && cmd.id == id {
                        // EIDOS_SET_TOOLTIP always uses the displayed label on Windows.
                        let label = ["https://example.test/path", "http.test"][i];
                        assert!(!tooltip);
                        assert_eq!(cmd.text.len, label.len());
                        assert_eq!(
                            std::slice::from_raw_parts(cmd.text.data, cmd.text.len),
                            label.as_bytes()
                        );
                        tooltip = true;
                    }
                    if cmd.op == 52 && cmd.id == id {
                        // EIDOS_SET_BUTTON_HINT, independent of the accessible name.
                        assert!(!found);
                        assert_eq!(cmd.text.len, hint.len());
                        if cmd.text.len != 0 {
                            assert_eq!(
                                std::slice::from_raw_parts(cmd.text.data, cmd.text.len),
                                hint.as_bytes()
                            );
                        }
                        found = true;
                    }
                }
            }
            assert!(found);
            assert_eq!(tooltip, matches!(host, Host::Windows));
        }
    }
}
