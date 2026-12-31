//! Synchronous synthetic Settings exchange with the Swift owner. No native windows.
use aven_settings_view::header::{Choice, TransientSearch, WindowsHeader};
use eidos::{eidos_ui_event, Bytes, Ui};
use std::io::{self, BufRead, Read, Write};

fn line() -> String {
    let mut data = String::new();
    io::stdin().lock().take(32769).read_line(&mut data).unwrap();
    assert_eq!(data.pop(), Some('\n'));
    data
}

fn emit(event: &[u8]) {
    let mut out = io::stdout().lock();
    out.write_all(event).unwrap();
    out.write_all(b"\n").unwrap();
    out.flush().unwrap();
}

fn mac() {
    let window = line();
    let session = line();
    let mut view = TransientSearch::open(&window, &session, emit).unwrap();
    assert!(view.apply(1, Some(line().as_bytes())));
    assert!(view.suggestions().is_none());
    assert!(!view.back_available());
    let initial = view.stamp().unwrap();
    assert!(view.apply(2, Some(line().as_bytes())));
    let empty = view.suggestions().unwrap();
    assert_eq!(empty.empty_message(), Some("No matching settings"));
    assert!(!view.choose(&empty, Choice::Enter));
    assert!(view.apply(3, Some(line().as_bytes())));
    let choices = view.suggestions().unwrap();
    assert_eq!(choices.rows()[0], "Privacy");
    assert_eq!(choices.rows()[1], "Space VPN  ·  Privacy");
    assert!(view.choose(&choices, Choice::Pick(1)));
    assert!(!view.choose(&choices, Choice::Enter));

    let next = line();
    assert_ne!(next, session);
    let mut reopened = TransientSearch::open(&window, &next, emit).unwrap();
    assert!(reopened.apply(1, Some(line().as_bytes())));
    assert!(reopened.back_available());
    assert!(!reopened.back(&initial));
    assert!(!reopened.choose(&choices, Choice::Enter));
    let active = reopened.stamp().unwrap();
    assert!(reopened.back(&active));
    assert!(!reopened.back(&active));

    let mut general = TransientSearch::open(&window, &line(), emit).unwrap();
    assert!(general.apply(1, Some(line().as_bytes())));
    assert!(general.suggestions().is_none());
    assert!(general.apply(2, Some(line().as_bytes())));
    let group = general.suggestions().unwrap();
    assert_eq!(group.rows(), ["Tab switcher  ·  General"]);
    assert!(general.choose(&group, Choice::Enter));
    assert!(!general.choose(&group, Choice::Pick(0)));
}

fn windows() {
    let mut ui = Ui::new("Settings", "space.aven.component", 320., 48.);
    let mut view =
        WindowsHeader::mount(&mut ui, &line(), &line(), |name| name == "arrow.left", emit).unwrap();
    ui.on_snapshot(|_| Ok(()));
    assert!(view.apply(1, Some(line().as_bytes())));
    assert!(view.suggestions().is_none());
    assert!(view.apply(2, Some(line().as_bytes())));
    let empty = view.suggestions().unwrap();
    assert_eq!(empty.empty_message(), Some("No matching settings"));
    assert!(!view.choose(&empty, Choice::Enter));
    assert!(view.apply(3, Some(line().as_bytes())));
    let choices = view.suggestions().unwrap();
    assert_eq!(choices.rows()[0], "Privacy");
    assert!(view.choose(&choices, Choice::Enter));
    assert!(view.apply(4, Some(line().as_bytes())));
    assert!(!view.choose(&choices, Choice::Pick(0)));
    let back = ui
        .inspect()
        .into_iter()
        .find(|n| n.label == "Back")
        .unwrap()
        .id;
    // SAFETY: The synthetic root and empty payload outlive synchronous dispatch.
    let accepted = unsafe {
        eidos_ui_event(
            &mut ui,
            back,
            0,
            Bytes {
                data: b"".as_ptr(),
                len: 0,
            },
            0,
        )
    };
    assert_eq!(accepted, 1);

    assert!(view.apply(5, Some(line().as_bytes())));
    let unavailable = view.suggestions().unwrap();
    assert_eq!(unavailable.empty_message(), Some("No matching settings"));
    assert!(!view.choose(&unavailable, Choice::Enter));
    assert!(view.apply(6, Some(line().as_bytes())));
    let group = view.suggestions().unwrap();
    assert_eq!(group.rows(), ["Tab switcher  ·  General"]);
    assert!(view.choose(&group, Choice::Pick(0)));
    assert!(!view.choose(&group, Choice::Enter));
}

fn main() {
    mac();
    windows();
}
