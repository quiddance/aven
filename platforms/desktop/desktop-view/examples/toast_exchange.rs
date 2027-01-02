//! Synthetic regular notifications. Forward only the actual action emitted by Eidos.
use aven_desktop_view::toast::ToastView;
use aven_toolbar_view::Host;
use eidos::{eidos_ui_event, eidos_ui_focus, Bytes, Ui};
use std::{
    cell::RefCell,
    io::{self, BufRead, Read, Write},
    rc::Rc,
};

fn line() -> String {
    let mut text = String::new();
    io::stdin()
        .lock()
        .take((1 << 20) + 1)
        .read_line(&mut text)
        .unwrap();
    assert_eq!(text.pop(), Some('\n'));
    text
}

fn click(ui: &mut Ui, id: u32) -> i32 {
    // SAFETY: dispatch synchronously to this test's live root with an empty payload.
    unsafe { eidos_ui_event(ui, id, 0, Bytes::default(), 0) }
}

fn focus(ui: &mut Ui, id: u32) {
    let data = [1u32, 0, id]
        .into_iter()
        .flat_map(u32::to_le_bytes)
        .collect::<Vec<_>>();
    let bytes = Bytes {
        data: data.as_ptr(),
        len: data.len(),
    };
    // SAFETY: The complete focus snapshot lives through the synchronous call.
    assert_eq!(unsafe { eidos_ui_focus(ui, bytes) }, 1);
}

fn main() {
    let (host, open) = if std::env::args().nth(1).as_deref() == Some("--windows") {
        (Host::Windows, "Switch to new tab")
    } else {
        (Host::Mac, "Show opened tab")
    };
    let mut ui = Ui::new("Notifications", "space.aven.component", 440., 120.);
    let events = Rc::new(RefCell::new(Vec::new()));
    let output = events.clone();
    let presence = events.clone();
    let mut view = ToastView::mount(
        &mut ui,
        &line(),
        host,
        move |event| {
            output.borrow_mut().push(event.to_vec());
            true
        },
        move |event| presence.borrow_mut().push(event.to_vec()),
    )
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    let mut last = None;
    let mut latest = 0;
    let mut opened = 0;
    for actionable in [
        Some(false),
        None,
        Some(true),
        Some(true),
        Some(true),
        None,
        Some(false),
    ] {
        let input = line();
        let Some(actionable) = actionable else {
            let clear: u64 = input.parse().unwrap();
            assert!(clear > latest);
            latest = clear;
            view.apply(clear, None);
            assert_eq!(click(&mut ui, last.unwrap()), 0);
            assert!(events.borrow().is_empty());
            assert!(ui
                .inspect()
                .iter()
                .all(|n| n.text.is_empty() && n.label.is_empty()));
            continue;
        };
        let frame: serde_json::Value = serde_json::from_str(&input).unwrap();
        let revision = frame["revision"].as_u64().unwrap();
        assert!(revision > latest);
        latest = revision;
        assert!(view.apply(revision, Some(input.as_bytes())));
        let nodes = ui.inspect();
        assert_eq!(nodes.iter().any(|n| n.label == open), actionable);
        let message = if actionable {
            "Opened café"
        } else {
            "Link copied"
        };
        assert!(nodes.iter().any(|n| n.text == message));
        if let Some(id) = last {
            assert_eq!(click(&mut ui, id), 0);
        }
        assert!(events.borrow().is_empty());
        let target = if actionable {
            open
        } else {
            "Dismiss notification"
        };
        let id = nodes.iter().find(|n| n.label == target).unwrap().id;
        if actionable {
            opened += 1;
        }
        // Hold the second actionable notification across a pointer exit,
        // then release keyboard focus before activating the original button.
        let check_presence = actionable && opened == 2;
        if check_presence {
            let panel = nodes
                .iter()
                .find(|n| n.label == "Dismiss notification")
                .unwrap()
                .parent
                .unwrap();
            let hover = |ui: &mut Ui, inside: bool| {
                // SAFETY: Synchronous event on this root with an empty payload.
                let ok =
                    unsafe { eidos_ui_event(ui, panel, 13, Bytes::default(), u8::from(inside)) };
                assert_eq!(ok, 1);
            };
            hover(&mut ui, true);
            focus(&mut ui, id);
            hover(&mut ui, false);
            focus(&mut ui, 0);
        }
        assert_eq!(click(&mut ui, id), 1);
        click(&mut ui, id);
        let payloads = events.take();
        assert_eq!(payloads.len(), if check_presence { 5 } else { 1 });
        if check_presence {
            let window = frame["window"].as_str().unwrap();
            let token = frame["token"].as_str().unwrap();
            for (payload, flags) in payloads.iter().zip(["1|0", "1|1", "0|1", "0|0"]) {
                assert_eq!(
                    payload,
                    format!("1|{window}|{revision}|{token}|hold|{flags}").as_bytes()
                );
            }
        }
        let mut out = io::stdout().lock();
        for payload in payloads {
            assert!(!payload.contains(&b'\n'));
            out.write_all(&payload).unwrap();
            out.write_all(b"\n").unwrap();
        }
        out.flush().unwrap();
        last = Some(id);
    }
}
