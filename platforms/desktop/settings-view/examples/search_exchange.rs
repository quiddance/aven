//! Synchronous synthetic Settings exchange with the Swift owner. No native windows.
use aven_desktop_identity::Id;
use aven_settings_view::general::{GeneralPane, Heading, Sessions};
use aven_settings_view::header::{Choice, TransientSearch, WindowsHeader};
use eidos::{eidos_ui_event, Bytes, Ui};
#[path = "../tests/support/menus.rs"]
mod menus;
use std::io::{self, BufRead, Read, Write};
#[path = "../tests/support/reveal.rs"]
mod reveal;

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

// Synthetic layout callback. Search and preference groups have independent leases.
fn general_pane(window: &str) {
    let mut ui = Ui::new("General", "space.aven.component", 480., 240.);
    let id = || Id::try_from(line()).unwrap();
    let sessions = Sessions::new(id(), id(), id()).unwrap();
    let window = Id::try_from(window.to_owned()).unwrap();
    let mut pane = GeneralPane::mount(&mut ui, &window, sessions, |_| {}, emit);
    ui.on_snapshot(|_| Ok(()));
    let snapshot = |pane: &mut GeneralPane, revision| {
        let frames = [line(), line(), line()];
        assert!(pane.apply(revision, frames.each_ref().map(|s| s.as_bytes())));
    };
    snapshot(&mut pane, 1);
    let ids = menus::menus(&mut ui, [0, 1, 1]);
    let nodes = ui.inspect();
    let headings: Vec<_> = nodes
        .iter()
        .filter(|n| {
            matches!(
                n.text.as_str(),
                "Startup" | "Sidebar and address bar" | "Address bar" | "Tab switcher"
            )
        })
        .collect();
    assert_eq!(headings.len(), 3);
    assert!(reveal::requests(&mut ui).is_empty());
    for heading in &headings {
        emit(heading.text.as_bytes());
    }
    let index = line().parse::<usize>().unwrap();
    assert_eq!(headings[index].text, "Tab switcher");
    let heading = || {
        [Heading::Startup, Heading::Sidebar, Heading::Switcher]
            .into_iter()
            .nth(index)
            .unwrap()
    };
    assert!(pane.reveal(1, heading()));
    assert!(!pane.reveal(1, heading()));
    let target = reveal::target(&ui, "Tab switcher");
    assert_eq!(target.0, headings[index].id);
    assert_eq!(reveal::requests(&mut ui), [target]);
    assert!(reveal::requests(&mut ui).is_empty());
    assert!(menus::pick(&mut ui, ids[0], 1));
    snapshot(&mut pane, 2);
    let updated = menus::menus(&mut ui, [1, 1, 1]);
    assert!(!menus::pick(&mut ui, ids[0], 0));
    assert!(!pane.reveal(1, Heading::Switcher));
    assert!(reveal::requests(&mut ui).is_empty());
    emit(b"refreshed");
    assert!(line().is_empty());
    pane.clear(3);
    assert!(!menus::pick(&mut ui, updated[0], 0));
    assert!(!pane.reveal(2, Heading::Startup));
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.label.is_empty() && n.text.is_empty()));
    snapshot(&mut pane, 4);
    menus::menus(&mut ui, [1, 1, 1]);
    emit(b"restored");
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
    general_pane(&window);
}

fn windows() {
    let mut ui = Ui::new("Settings", "space.aven.component", 320., 48.);
    let window = line();
    let mut view =
        WindowsHeader::mount(&mut ui, &window, &line(), |name| name == "arrow.left", emit).unwrap();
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
    assert!(view.apply(7, Some(line().as_bytes())));
    assert!(view.suggestions().is_none());
    general_pane(&window);
}

fn main() {
    mac();
    windows();
}
