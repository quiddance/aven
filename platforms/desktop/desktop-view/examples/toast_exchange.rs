//! Synthetic regular notifications. Forward only the actual action emitted by Eidos.
use aven_desktop_view::toast::ToastView;
use aven_toolbar_view::Host;
use eidos::{eidos_ui_event, Bytes, Ui};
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

fn main() {
    let (host, open) = if std::env::args().nth(1).as_deref() == Some("--windows") {
        (Host::Windows, "Switch to new tab")
    } else {
        (Host::Mac, "Show opened tab")
    };
    let mut ui = Ui::new("Notifications", "space.aven.component", 440., 120.);
    let events = Rc::new(RefCell::new(Vec::new()));
    let output = events.clone();
    let mut view = ToastView::mount(&mut ui, &line(), host, move |event| {
        output.borrow_mut().push(event.to_vec());
        true
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    let mut last = None;
    let mut latest = 0;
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
        assert_eq!(click(&mut ui, id), 1);
        click(&mut ui, id);
        let payloads = events.take();
        assert_eq!(payloads.len(), 1);
        assert!(!payloads[0].contains(&b'\n'));
        let mut out = io::stdout().lock();
        out.write_all(&payloads[0]).unwrap();
        out.write_all(b"\n").unwrap();
        out.flush().unwrap();
        last = Some(id);
    }
}
