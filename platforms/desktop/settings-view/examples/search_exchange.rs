//! Synchronous synthetic Settings exchange with the Swift owner. No native windows.
use aven_settings_view::header::{Choice, TransientSearch, WindowsHeader};
use aven_settings_view::{startup::Startup, switcher::Switcher};
use eidos::{eidos_ui_event, style, Bytes, Ui};
use serde_json::json;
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
    let first = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
    let second = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
    let mut groups = None;
    ui.scroll(style! {height:120}, |ui| {
        groups = Some((
            Startup::mount(ui, window, first, |_| panic!("unexpected edit")).unwrap(),
            Switcher::mount(ui, window, second, |_| panic!("unexpected edit")).unwrap(),
        ));
    });
    let (mut startup, mut switcher) = groups.unwrap();
    ui.on_snapshot(|_| Ok(()));
    let start = json!({"version":1,"window":window,"session":first,"revision":1,
        "restore":true,"warn":true,"canRestore":true,"canWarn":true});
    let tabs = json!({"version":1,"window":window,"session":second,"revision":1,
        "layout":"list","count":5,"scope":"allSpaces"});
    assert!(startup.apply(1, Some(start.to_string().as_bytes())));
    assert!(switcher.apply(1, Some(tabs.to_string().as_bytes())));
    let nodes = ui.inspect();
    let headings: Vec<_> = nodes
        .iter()
        .filter(|n| matches!(n.text.as_str(), "Startup" | "Tab switcher"))
        .collect();
    assert_eq!(headings.len(), 2);
    assert!(reveal::requests(&mut ui).is_empty());
    for heading in &headings {
        emit(heading.text.as_bytes());
    }
    let index = line().parse::<usize>().unwrap();
    assert_eq!(headings[index].text, "Tab switcher");
    assert!(switcher.reveal(1));
    assert!(!switcher.reveal(1));
    let target = reveal::target(&ui, "Tab switcher");
    assert_eq!(target.0, headings[index].id);
    assert_eq!(reveal::requests(&mut ui), [target]);
    assert!(reveal::requests(&mut ui).is_empty());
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
