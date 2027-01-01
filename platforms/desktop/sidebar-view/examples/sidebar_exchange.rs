//! Synchronous, headless peer for the disposable Swift sidebar owner.
use aven_sidebar_view::{
    footer::{Platform, Space},
    heading::{Heading, HeadingView},
    SidebarView,
};
use eidos::{eidos_ui_event, Bytes, Ui};
use std::io::{self, BufRead, Read, Write};

fn line() -> String {
    let mut line = String::new();
    io::stdin()
        .lock()
        .take((1 << 20) + 1)
        .read_line(&mut line)
        .unwrap();
    assert_eq!(line.pop(), Some('\n'));
    line
}

fn node(ui: &Ui, label: &str) -> u32 {
    let mut matches = ui.inspect().into_iter().filter(|n| n.label == label);
    let id = matches.next().unwrap().id;
    assert!(matches.next().is_none());
    id
}

fn click(ui: &mut Ui, id: u32) -> i32 {
    let empty = Bytes {
        data: b"".as_ptr(),
        len: 0,
    };
    // SAFETY: the live UI and empty payload outlive this synchronous synthetic click.
    unsafe { eidos_ui_event(ui, id, 0, empty, 0) }
}

fn send(data: &[u8]) {
    let mut out = io::stdout().lock();
    out.write_all(data).unwrap();
    out.write_all(b"\n").unwrap();
    out.flush().unwrap();
}

fn main() {
    let window = line();
    let space = line();
    let mut ui = Ui::new("Sidebar", "space.aven.component", 320., 720.);
    let heading = HeadingView::mount(&mut ui, |toggle| send(&toggle.wire()));
    let view = SidebarView::mount(&mut ui, |intent| send(&intent.wire()));
    ui.on_snapshot(|_| Ok(()));
    let apply = || {
        let token = line();
        let frame = line();
        view.apply(&window, &space, Some((&token, frame.as_bytes())))
    };
    assert!(apply());
    let pin = node(&ui, "Loaded");
    for label in [
        "Regular",
        "Split View, Left",
        "Folder Notes, Collapsed",
        "New Tab",
        "Loaded",
    ] {
        let id = node(&ui, label);
        assert_eq!(click(&mut ui, id), 1);
    }
    assert!(apply());
    assert_eq!(click(&mut ui, pin), 0);
    assert!(ui.inspect().iter().all(|n| n.label != "Loaded"));
    let new_tab = node(&ui, "New Tab");
    assert_eq!(click(&mut ui, new_tab), 1);
    assert!(line().is_empty());
    assert!(!view.apply(&window, &space, None));
    assert_eq!(click(&mut ui, new_tab), 0);
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.label.is_empty() && n.text.is_empty()));
    let window = line();
    let mut previous = None;
    for platform in [Platform::Mac, Platform::Windows] {
        for collapsed in [false, true] {
            let header = Heading {
                window: window.clone(),
                presentation: line(),
                platform,
                space: Space {
                    id: space.clone(),
                    label: "Example".into(),
                    icon: "\u{F04D}".into(),
                },
                collapsed,
                enabled: true,
            };
            let bytes = line();
            assert!(view.apply_with_heading(
                &heading,
                &window,
                &space,
                Some((header, bytes.as_bytes()))
            ));
            if let Some(stale) = previous {
                assert_eq!(click(&mut ui, stale), 0);
            }
            assert_eq!(
                ui.inspect()
                    .iter()
                    .any(|n| n.label == "Folder Notes, Collapsed"),
                !collapsed
            );
            let disclosure = node(&ui, "Example");
            assert_eq!(click(&mut ui, disclosure), 1);
            previous = Some(disclosure);
        }
    }
    assert!(line().is_empty());
    assert!(!view.apply_with_heading(&heading, &window, &space, None));
    assert_eq!(click(&mut ui, previous.unwrap()), 0);
    assert_eq!(click(&mut ui, new_tab), 0);
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.label.is_empty() && n.text.is_empty()));
    println!("cleared");
}
