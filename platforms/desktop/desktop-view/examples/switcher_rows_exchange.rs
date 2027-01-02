//! Headless peer for the owner's two identical synthetic rows.
#[path = "../tests/support/recent.rs"]
mod recent;
use aven_desktop_view::switcher::RecentTabs;
use eidos::Ui;
use serde::Deserialize;
use std::{
    cell::RefCell,
    io::{self, BufRead, Read, Write},
    rc::Rc,
};

// Only this synthetic peer derives the mount scope from stdin.
#[derive(Deserialize)]
struct Sample {
    window: String,
    session: String,
    revision: u64,
    selected: usize,
}

fn main() {
    let mut line = String::new();
    io::stdin()
        .lock()
        .take((1 << 20) + 1)
        .read_line(&mut line)
        .unwrap();
    assert_eq!(line.pop(), Some('\n'));
    let Sample {
        window,
        session,
        revision,
        selected,
    } = serde_json::from_str(&line).unwrap();
    let mut ui = Ui::new("Recent Tabs", "space.aven.component", 440., 300.);
    let events = Rc::new(RefCell::new(Vec::new()));
    let output = events.clone();
    let mut view = RecentTabs::mount(&mut ui, &window, &session, move |event| {
        output.borrow_mut().push(event.to_vec())
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    assert!(view.apply(revision, Some(line.as_bytes())));
    let ids = recent::rows(&mut ui, selected);
    assert!(events.borrow().is_empty());
    assert_eq!(recent::click(&mut ui, ids[1]), 1);
    recent::click(&mut ui, ids[1]);
    let events = events.take();
    assert_eq!(
        events,
        [format!("1|{window}|{session}|{revision}|pick|1").into_bytes()]
    );
    let mut out = io::stdout().lock();
    out.write_all(&events[0]).unwrap();
    out.write_all(b"\n").unwrap();
    out.flush().unwrap();
}
