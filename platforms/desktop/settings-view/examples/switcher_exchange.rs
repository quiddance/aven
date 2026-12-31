//! Synthetic Swift peer. One window and session followed by four owner frames.
#[path = "../tests/support/menus.rs"]
mod menus;
use aven_settings_view::switcher::Switcher;
use eidos::Ui;
use menus::{menus, pick};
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
    let mut ui = Ui::new("Settings", "space.aven.component", 480., 300.);
    let events = Rc::new(RefCell::new(Vec::new()));
    let output = events.clone();
    let mut view = Switcher::mount(&mut ui, &line(), &line(), move |event| {
        output.borrow_mut().push(event.to_vec())
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    let mut previous = None;
    let mut out = io::stdout().lock();
    for (revision, selected, choice) in [
        (1, [0, 1, 1], Some((0, 1))),
        (2, [1, 1, 1], Some((1, 2))),
        (3, [1, 2, 1], Some((2, 0))),
        (4, [1, 2, 0], None),
    ] {
        assert!(view.apply(revision, Some(line().as_bytes())));
        let ids = menus(&mut ui, selected);
        if let Some(id) = previous {
            assert!(!pick(&mut ui, id, 0));
        }
        assert!(events.borrow().is_empty());
        if let Some((menu, key)) = choice {
            assert!(pick(&mut ui, ids[menu], key));
            assert!(pick(&mut ui, ids[menu], selected[menu]));
            let changes = events.take();
            assert_eq!(changes.len(), 1);
            out.write_all(&changes[0]).unwrap();
            out.write_all(b"\n").unwrap();
            out.flush().unwrap();
            previous = Some(ids[menu]);
        } else {
            assert!(!view.apply(5, None));
            assert!(!pick(&mut ui, ids[0], 0));
            assert!(events.borrow().is_empty());
            writeln!(out, "cleared").unwrap();
            out.flush().unwrap();
        }
    }
}
