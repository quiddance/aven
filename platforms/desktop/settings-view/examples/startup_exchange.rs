//! Headless synthetic exchange with the Swift preference owner.
#[path = "../tests/support/menus.rs"]
pub mod menus;
#[path = "../tests/support/startup.rs"]
mod startup;
use aven_settings_view::{sidebar::SidebarSettings, startup::Startup};
use eidos::Ui;
use startup::{switches, toggle};
use std::{
    cell::RefCell,
    io::{self, BufRead, Read, Write},
    rc::Rc,
};

fn line() -> String {
    let mut text = String::new();
    io::stdin().lock().take(4097).read_line(&mut text).unwrap();
    assert_eq!(text.pop(), Some('\n'));
    text
}
fn main() {
    let windows = match std::env::args().skip(1).collect::<Vec<_>>().as_slice() {
        [] => false,
        [flag] if flag == "--windows" => true,
        _ => panic!("expected optional --windows"),
    };
    let window = line();
    let session = line();
    let mut ui = Ui::new("Settings", "space.aven.component", 480., 300.);
    let events = Rc::new(RefCell::new(Vec::new()));
    let out = events.clone();
    let mut view = Startup::mount(&mut ui, &window, &session, move |e| {
        out.borrow_mut().push(e.to_vec())
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    let mut stdout = io::stdout().lock();
    let mut stale = None;
    for (revision, values, index, field) in [
        (1, [true, true], 0, "restore"),
        (2, [false, true], 1, "warn"),
    ] {
        assert!(view.apply(revision, Some(line().as_bytes())));
        let ids = switches(&mut ui, values, [true, true]);
        if let Some(old) = stale {
            assert!(!toggle(&mut ui, old, true));
        }
        assert!(events.borrow().is_empty());
        assert!(toggle(&mut ui, ids[index], false));
        assert!(!toggle(&mut ui, ids[index], true));
        let sent = events.take();
        assert_eq!(
            sent,
            [format!("1|{window}|{session}|{revision}|{field}|0").into_bytes()]
        );
        stdout.write_all(&sent[0]).unwrap();
        stdout.write_all(b"\n").unwrap();
        stdout.flush().unwrap();
        stale = Some(ids[index]);
    }
    assert!(view.apply(3, Some(line().as_bytes())));
    let ids = switches(&mut ui, [false, false], [!windows, true]);
    if windows {
        assert!(!toggle(&mut ui, ids[0], true));
    }
    assert!(!view.apply(4, None));
    assert!(!toggle(&mut ui, ids[1], true));
    assert!(events.borrow().is_empty());
    writeln!(stdout, "cleared").unwrap();
    stdout.flush().unwrap();

    // The same General pane can expose just one preference in a pinned Windows window.
    let session = line();
    let out = events.clone();
    let mut sidebar = SidebarSettings::mount(&mut ui, &window, &session, move |event| {
        out.borrow_mut().push(event.to_vec())
    })
    .unwrap();
    for revision in 1..=4 {
        if revision == 2 {
            assert!(line().is_empty());
            assert!(!sidebar.apply(revision, None));
            assert!(!sidebar.reveal(1));
            assert!(ui
                .inspect()
                .iter()
                .all(|n| n.label.is_empty() && n.text.is_empty()));
            continue;
        }
        assert!(sidebar.apply(revision, Some(line().as_bytes())));
        let nodes = ui.inspect();
        let label = match (windows, revision) {
            (true, 3) => "Address bar",
            (true, 4) => "Sidebar",
            _ => "Sidebar and address bar",
        };
        assert_eq!(nodes.iter().filter(|n| n.text == label).count(), 1);
        let choice = nodes.iter().find(|n| n.label == "Sidebar position");
        let url = nodes
            .iter()
            .find(|n| n.label == "Show full URL in the address bar");
        assert_eq!(choice.is_some(), !windows || revision != 3);
        assert_eq!(url.is_some(), !windows || revision != 4);
        assert!(events.borrow().is_empty());
        match revision {
            1 => assert!(menus::pick(&mut ui, choice.unwrap().id, 1)),
            3 => assert!(toggle(&mut ui, url.unwrap().id, true)),
            _ => {
                assert!(!sidebar.apply(5, None));
                assert!(!menus::pick(&mut ui, choice.unwrap().id, 0));
                assert!(events.borrow().is_empty());
                writeln!(stdout, "cleared").unwrap();
                break;
            }
        }
        let sent = events.take();
        assert_eq!(sent.len(), 1);
        stdout.write_all(&sent[0]).unwrap();
        stdout.write_all(b"\n").unwrap();
        stdout.flush().unwrap();
    }
}
