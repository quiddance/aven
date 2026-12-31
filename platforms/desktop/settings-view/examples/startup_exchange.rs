//! Headless synthetic exchange with the Swift preference owner.
#[path = "../tests/support/startup.rs"]
mod startup;
use aven_settings_view::startup::Startup;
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
}
