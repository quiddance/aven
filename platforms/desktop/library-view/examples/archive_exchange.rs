//! In-memory exchange with the Swift Library owner. No native window or restore.
use aven_library_view::ArchiveView;
use eidos::{eidos_ui_event, Bytes, Ui};
use std::cell::RefCell;
use std::io::{self, BufRead, Read, Write};
use std::rc::Rc;

fn line() -> String {
    let mut data = String::new();
    io::stdin().lock().take(4097).read_line(&mut data).unwrap();
    assert_eq!(data.pop(), Some('\n'));
    data
}

fn click(ui: &mut Ui, id: u32) {
    // SAFETY: the local root and empty payload live throughout synchronous dispatch.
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

fn main() {
    let session = line();
    let mut ui = Ui::new("Archive", "space.aven.component", 480., 600.);
    let events = Rc::new(RefCell::new(Vec::new()));
    let output = events.clone();
    let mut view = ArchiveView::mount(&mut ui, &session, move |intent| {
        output.borrow_mut().push(intent.wire());
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));

    let mut previous = None;
    for revision in 1..=3 {
        let frame = line();
        assert!(view.apply(
            revision,
            Some(frame.as_bytes()),
            "No Archived Tabs",
            |seconds| {
                if seconds == 1700000000. {
                    "earlier"
                } else {
                    assert_eq!(seconds, 1700000002.);
                    "recent"
                }
                .into()
            }
        ));
        let nodes = ui.inspect();
        let row = |age: &str| {
            let label = format!("Restore Report, archive.invalid · {age}");
            nodes.iter().find(|node| node.label == label).unwrap().id
        };
        let ids = [row("earlier"), row("recent")];
        assert_ne!(ids[0], ids[1]);
        if let Some(old) = previous.replace(ids) {
            assert_eq!(ids, old);
        }
        let selected = usize::from(revision == 3);
        for index in [selected, selected, 1 - selected] {
            click(&mut ui, ids[index]);
        }
        let sent = events.take();
        if revision == 2 {
            assert!(sent.is_empty());
            continue;
        }
        let [event] = sent.as_slice() else {
            panic!("Expected one selection")
        };
        let mut out = io::stdout().lock();
        out.write_all(event).unwrap();
        out.write_all(b"\n").unwrap();
        out.flush().unwrap();
    }
}
