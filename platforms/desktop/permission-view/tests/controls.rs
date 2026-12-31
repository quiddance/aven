use aven_permission_view::{Host, PermissionView};
use eidos::{batch, eidos_ui_event, eidos_ui_updates, Bytes, Commands, Ui};
use std::{cell::RefCell, rc::Rc};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const HOSTS: [Host; 2] = [Host::Mac, Host::Windows];
const BLOCK: &str = "Don’t Allow";
const ONCE: &str = "Allow This Time";
const ALLOW: &str = "Allow";
type Events = Rc<RefCell<Vec<(u64, u64, String)>>>;

fn click(ui: &mut Ui, id: u32) -> i32 {
    // SAFETY: synchronous empty click on a synthetic tree owned by this thread.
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
        )
    }
}

fn mount(window: &str, host: Host) -> (Ui, PermissionView, Events) {
    let mut ui = Ui::new("Permission", "space.aven.component", 336., 320.);
    let events = Events::default();
    let output = events.clone();
    let view = PermissionView::mount(&mut ui, host, window, move |revision, opening, bytes| {
        output.borrow_mut().push((
            revision,
            opening,
            String::from_utf8(bytes.to_vec()).unwrap(),
        ));
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, events)
}

fn frame(i: usize) -> &'static str {
    include_str!("fixtures/permission-v1.jsonl")
        .lines()
        .nth(i)
        .unwrap()
}
fn node(ui: &Ui, name: &str) -> u32 {
    ui.inspect().iter().find(|n| n.text == name).unwrap().id
}
fn texts(ui: &Ui) -> Vec<String> {
    let mut nodes = ui.inspect();
    nodes.sort_by_key(|n| n.id);
    nodes
        .into_iter()
        .map(|n| n.text)
        .filter(|s| !s.is_empty())
        .collect()
}

#[test]
fn prompt_structure_and_availability() {
    for host in HOSTS {
        let (mut ui, mut view, events) = mount(WINDOW, host);
        assert!(view.apply(1, 1, frame(0).as_bytes()));
        let mut expected = vec![
            "https://request.test",
            "Embedded in https://frame.test",
            "Use your camera?",
        ];
        let mac = matches!(host, Host::Mac);
        expected.extend(if mac {
            [BLOCK, ONCE, ALLOW]
        } else {
            [ALLOW, ONCE, BLOCK]
        });
        assert_eq!(texts(&ui), expected);
        let parent = |name: &str| {
            ui.inspect()
                .iter()
                .find(|n| n.text == name)
                .unwrap()
                .parent
                .unwrap()
        };
        assert_eq!(parent(BLOCK), parent(ALLOW));
        assert_eq!(parent(ONCE), parent(ALLOW));
        assert_eq!(parent("Use your camera?") != parent(ALLOW), mac);
        for label in [ALLOW, ONCE, BLOCK] {
            let id = node(&ui, label);
            assert_eq!(click(&mut ui, id), 0);
        }
        assert!(events.borrow().is_empty());
        assert!(view.apply(2, 2, frame(2).as_bytes()));
        expected.remove(1);
        expected.remove(3);
        assert_eq!(texts(&ui), expected);
    }
}

#[test]
fn first_reply_consumes_every_choice_for_that_revision() {
    for host in HOSTS {
        for (label, action) in [(ALLOW, "allow"), (ONCE, "allow-once"), (BLOCK, "block")] {
            let (mut ui, mut view, events) = mount(WINDOW, host);
            assert!(view.apply(1, 1, frame(0).as_bytes()));
            let disabled = node(&ui, label);
            assert!(view.apply(2, 1, frame(1).as_bytes()));
            assert_eq!(click(&mut ui, disabled), 0);
            let id = node(&ui, label);
            assert_eq!(click(&mut ui, id), 1);
            for name in [ALLOW, ONCE, BLOCK] {
                let id = node(&ui, name);
                assert_eq!(click(&mut ui, id), 0);
            }
            assert_eq!(
                *events.borrow(),
                [(
                    2,
                    1,
                    format!("1|{WINDOW}|AAAAAAAA-BBBB-CCCC-DDDD-000000000012|{action}")
                )]
            );
            assert!(!view.apply(3, 1, frame(1).as_bytes()));
            assert!(view.apply(4, 2, frame(2).as_bytes()));
            let next = node(&ui, ALLOW);
            assert_eq!(click(&mut ui, next), 1);
            assert_eq!(
                events.borrow()[1],
                (
                    4,
                    2,
                    format!("1|{WINDOW}|AAAAAAAA-BBBB-CCCC-DDDD-000000000013|allow")
                )
            );
        }
    }
}

#[test]
fn queued_click_cannot_cross_refresh_replacement_clear_or_drop() {
    for host in HOSTS {
        let (mut ui, mut view, events) = mount(WINDOW, host);
        assert!(view.apply(1, 1, frame(1).as_bytes()));
        let first = node(&ui, ONCE);
        batch(|| {
            assert!(view.apply(2, 1, frame(1).replace("000012", "000018").as_bytes()));
            click(&mut ui, first);
        });
        assert_eq!(click(&mut ui, first), 0);
        let second = node(&ui, ALLOW);
        assert!(view.apply(3, 2, frame(2).as_bytes()));
        assert_eq!(click(&mut ui, second), 0);
        let third = node(&ui, ALLOW);
        assert!(view.apply(4, 2, b""));
        assert!(texts(&ui).is_empty());
        assert_eq!(click(&mut ui, third), 0);
        let fresh = frame(2).replace("000013", "000019");
        assert!(!view.apply(5, 2, fresh.as_bytes()));
        assert!(view.apply(6, 3, fresh.as_bytes()));
        let live = node(&ui, BLOCK);
        drop(view);
        assert_eq!(click(&mut ui, live), 0);
        assert!(events.borrow().is_empty());
    }
}

#[test]
fn malformed_or_replayed_payload_revokes_live_choices() {
    let f = frame(1);
    for bad in [
        f.to_string(),
        f.replace("000001\"", "000005\""),
        f.replace("000012", "00001a"),
        f.replace("version\":1", "version\":2"),
        f.replace("Allow This Time", " "),
        f.replace("\"Allow This Time\"", "null"),
        f.replace("Embedded", "\\u0001"),
        f.replace("camera", &"z".repeat(1 << 20)),
        f.replace("true", "true,\"extra\":1"),
        f.replace("true", "true,\"version\":1"),
        "[]".into(),
    ] {
        let (mut ui, mut view, events) = mount(WINDOW, Host::Windows);
        assert!(view.apply(1, 1, f.as_bytes()));
        let id = node(&ui, BLOCK);
        let payload = if bad == f {
            bad
        } else {
            bad.replace("000012", "000015")
        };
        assert!(!view.apply(2, 1, payload.as_bytes()));
        assert!(texts(&ui).is_empty());
        assert_eq!(click(&mut ui, id), 0);
        assert!(events.borrow().is_empty());
        assert!(!view.apply(2, 2, frame(2).as_bytes()));
        assert!(view.apply(3, 2, frame(2).as_bytes()));
        assert!(!view.apply(4, 1, frame(0).as_bytes()));
        assert!(texts(&ui).is_empty());
    }
}

#[test]
fn token_history_and_retirement_are_window_local() {
    let other = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
    let (mut ui, mut view, events) = mount(WINDOW, Host::Windows);
    let (mut peer_ui, mut peer, peer_events) = mount(other, Host::Windows);
    let data = frame(1);
    let foreign = data.replace(WINDOW, other);
    assert!(!view.apply(1, 1, foreign.as_bytes()));
    assert!(!peer.apply(1, 1, data.as_bytes()));
    assert!(view.apply(2, 1, data.as_bytes()));
    assert!(peer.apply(2, 1, foreign.as_bytes()));
    let stale = node(&ui, ALLOW);
    assert!(view.apply(3, 2, frame(2).as_bytes()));
    assert!(!view.apply(4, 3, data.as_bytes()));
    assert_eq!(click(&mut ui, stale), 0);
    assert!(events.borrow().is_empty());
    let live = node(&peer_ui, ONCE);
    assert_eq!(click(&mut peer_ui, live), 1);
    assert_eq!(
        *peer_events.borrow(),
        [(
            2,
            1,
            format!("1|{other}|AAAAAAAA-BBBB-CCCC-DDDD-000000000012|allow-once")
        )]
    );
}

#[test]
fn only_the_mac_origin_is_a_heading() {
    for host in HOSTS {
        let (mut ui, mut view, _) = mount(WINDOW, host);
        assert!(view.apply(1, 1, frame(0).as_bytes()));
        let origin = node(&ui, "https://request.test");
        let mut commands = Commands::default();
        let mut headings = Vec::new();
        // SAFETY: the command buffer remains borrowed until the next call on this UI.
        unsafe {
            assert_eq!(eidos_ui_updates(&mut ui, &mut commands), 1);
            for i in 0..commands.len {
                let cmd = &*commands.data.add(i);
                if cmd.op == 54 {
                    headings.push((cmd.id, cmd.index));
                }
            }
        }
        if matches!(host, Host::Mac) {
            assert_eq!(headings, [(origin, 2)]);
        } else {
            assert!(headings.is_empty());
        }
    }
}

#[test]
fn dropped_reply_does_not_block_in_flight_refresh() {
    for host in HOSTS {
        let (mut ui, mut view, events) = mount(WINDOW, host);
        assert!(view.apply(1, 1, frame(1).as_bytes()));
        let old = node(&ui, ONCE);
        let pending = frame(1).replace("000012", "000021");
        assert_eq!(click(&mut ui, old), 1);
        assert_eq!(click(&mut ui, old), 0);
        assert!(view.apply(2, 1, pending.as_bytes()));
        assert_eq!(click(&mut ui, old), 0);
        let fresh = node(&ui, ONCE);
        assert_eq!(click(&mut ui, fresh), 1);
        assert_eq!(click(&mut ui, fresh), 0);
        assert_eq!(
            *events.borrow(),
            [
                (
                    1,
                    1,
                    format!("1|{WINDOW}|AAAAAAAA-BBBB-CCCC-DDDD-000000000012|allow-once")
                ),
                (
                    2,
                    1,
                    format!("1|{WINDOW}|AAAAAAAA-BBBB-CCCC-DDDD-000000000021|allow-once")
                ),
            ]
        );
        assert!(!view.apply(3, 1, frame(1).as_bytes()));
        assert!(!view.apply(4, 1, pending.as_bytes()));
    }
}

#[test]
fn multiline_request_preserves_only_permitted_breaks() {
    let (ui, mut view, _) = mount(WINDOW, Host::Windows);
    assert!(view.apply(4, 3, frame(3).as_bytes()));
    assert_eq!(
        texts(&ui)[1],
        "Embedded in https://frame.test\nPermission applies to https://frame.test"
    );
    assert_eq!(texts(&ui)[2], "Use your camera?\nUse your microphone?");
    for (index, (field, escape)) in [
        ("message", r"\r"),
        ("message", r"\t"),
        ("message", r"\u0085"),
        ("origin", r"\n"),
        ("embedding", r"\r"),
        ("allow", r"\n"),
        ("once", r"\n"),
        ("block", r"\n"),
    ]
    .into_iter()
    .enumerate()
    {
        let prefix = format!("\"{field}\":\"");
        let bad = frame(1).replace(&prefix, &format!("{prefix}{escape}"));
        assert_ne!(bad, frame(1));
        assert!(!view.apply(5 + index as u64, 3, bad.as_bytes()));
    }
}
