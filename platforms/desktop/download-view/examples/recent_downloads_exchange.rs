//! Two synthetic owner configurations drive compact and Library lists. No native transfer or file access.
#[path = "../../settings-view/tests/support/menu_model.rs"]
mod menu_model;
#[path = "../../settings-view/tests/support/native_menu.rs"]
mod native_menu;
use aven_download_view::{DownloadView, Host};
use eidos::{eidos_ui_event, signal, Bytes, Ui};
use std::{
    cell::RefCell,
    io::{self, Write},
    rc::Rc,
};

fn read() -> (u64, u64, String) {
    let mut line = String::new();
    assert!(io::stdin().read_line(&mut line).unwrap() > 0);
    let mut parts = line.strip_suffix('\n').unwrap().splitn(3, ' ');
    (
        parts.next().unwrap().parse().unwrap(),
        parts.next().unwrap().parse().unwrap(),
        parts.next().unwrap().into(),
    )
}

fn click(ui: &mut Ui, id: u32) -> bool {
    // SAFETY: Empty synchronous event on this thread's synthetic root.
    unsafe { eidos_ui_event(ui, id, 0, Bytes::default(), 0) == 1 }
}

fn main() {
    let first = read();
    let frame: serde_json::Value = serde_json::from_str(&first.2).unwrap();
    let window = frame["window"].as_str().unwrap();
    let row = frame["rows"][0]["id"].as_str().unwrap();
    let windows = std::env::args().any(|argument| argument == "--windows");
    let host = if windows {
        Host::Windows {
            animations_enabled: signal(true),
        }
    } else {
        #[cfg(target_vendor = "apple")]
        {
            Host::Mac
        }
        #[cfg(not(target_vendor = "apple"))]
        {
            panic!("Use --windows outside Apple hosts")
        }
    };
    let sent = Rc::new(RefCell::new(None));
    let record = || {
        let output = sent.clone();
        move |rev, life, bytes: &[u8]| {
            assert!(output.replace(Some((rev, life, bytes.to_vec()))).is_none());
        }
    };
    let compact = |window: &str| {
        let mut ui = Ui::new("Recent Downloads", "space.aven.component", 360., 400.);
        let panel =
            DownloadView::mount_recent(&mut ui, host.clone(), window, |_| true, record()).unwrap();
        ui.on_snapshot(|_| Ok(()));
        (ui, panel)
    };
    let (mut ui, mut panel) = compact(window);
    let mut last = None;
    let mut next = Some(first);
    for action in ["Pause", "Resume"] {
        let (revision, lifetime, bytes) = next.take().unwrap_or_else(read);
        assert!(panel.apply(revision, lifetime, bytes.as_bytes()));
        if !windows {
            panel.hover(lifetime, Some(row));
        }
        if let Some(id) = last {
            assert!(!click(&mut ui, id));
        }
        let label = format!(
            "{action} {}",
            if windows { "Example.txt" } else { "Download" }
        );
        let button = ui.inspect().into_iter().find(|n| n.label == label).unwrap();
        assert!(click(&mut ui, button.id));
        let live: serde_json::Value = serde_json::from_str(&bytes).unwrap();
        let token = live["token"].as_str().unwrap();
        let expected = format!("1|{window}|{token}|{row}|{}", action.to_lowercase());
        let (rev, life, data) = sent.take().unwrap();
        assert_eq!((rev, life), (revision, lifetime));
        assert_eq!(data, expected.as_bytes());
        let mut out = io::stdout().lock();
        out.write_all(&data).unwrap();
        out.write_all(b"\n").unwrap();
        out.flush().unwrap();
        last = Some(button.id);
    }
    for empty in [false, true, false] {
        let (revision, lifetime, bytes) = read();
        assert_eq!(bytes.is_empty(), !empty);
        assert!(panel.apply(revision, lifetime, bytes.as_bytes()));
        let nodes = ui.inspect();
        assert_eq!(nodes.iter().any(|n| n.text == "No recent downloads"), empty);
        assert!(!nodes.iter().any(|n| n.text == "Example.txt"));
        assert!(!click(&mut ui, last.unwrap()));
    }
    assert!(sent.take().is_none());
    println!("dismissed");
    io::stdout().flush().unwrap();

    let (revision, lifetime, bytes) = read();
    let regular: serde_json::Value = serde_json::from_str(&bytes).unwrap();
    let window = regular["window"].as_str().unwrap();
    let mut library = Ui::new("Downloads", "space.aven.component", 360., 400.);
    let mut downloads =
        DownloadView::mount(&mut library, host.clone(), window, |_| true, record()).unwrap();
    library.on_snapshot(|_| Ok(()));
    assert!(downloads.apply(revision, lifetime, bytes.as_bytes()));
    let expected: &[(u32, u32, &str)] = if windows {
        &[
            (1, 1, "Open"),
            (2, 1, "Copy File"),
            (3, 1, "Show in File Explorer"),
            (4, 1, "Copy Download Link"),
            (0, 0, ""),
            (5, 1, "Hide from Aven"),
        ]
    } else {
        &[
            (1, 1, "Open Document"),
            (2, 1, "Copy Document"),
            (3, 1, "Preview"),
            (4, 1, "Show in Finder"),
            (5, 1, "Copy Download Link"),
            (0, 0, ""),
            (6, 1, "Hide from Aven"),
        ]
    };
    menu_model::assert_menu(&mut library, expected);
    let actions = library
        .inspect()
        .into_iter()
        .find(|n| n.label == "Actions for Example.txt")
        .unwrap();
    let menu = native_menu::open_button(&mut library, actions.id, 0);
    native_menu::invoke(&mut library, &menu, 2);
    let (rev, life, data) = sent.take().unwrap();
    assert_eq!((rev, life), (revision, lifetime));
    let token = regular["token"].as_str().unwrap();
    let target = regular["rows"][0]["id"].as_str().unwrap();
    assert_eq!(
        data,
        format!("1|{window}|{token}|{target}|menu.copyFile").as_bytes()
    );
    println!("{}", String::from_utf8(data).unwrap());
    io::stdout().flush().unwrap();

    let (revision, lifetime, bytes) = read();
    let reveal: serde_json::Value = serde_json::from_str(&bytes).unwrap();
    let window = reveal["window"].as_str().unwrap();
    let token = reveal["token"].as_str().unwrap();
    let row = reveal["rows"][0]["id"].as_str().unwrap();
    let (mut ui, mut view) = if windows {
        (library, downloads)
    } else {
        compact(window)
    };
    assert!(view.apply(revision, lifetime, bytes.as_bytes()));
    let name = if windows {
        "Show Example.txt in File Explorer"
    } else {
        assert!(!ui
            .inspect()
            .iter()
            .any(|n| n.label == "Show Example.txt in Finder"));
        view.hover(lifetime, Some(row));
        "Show Example.txt in Finder"
    };
    let button = ui.inspect().into_iter().find(|n| n.label == name).unwrap();
    assert!(click(&mut ui, button.id));
    let (rev, life, data) = sent.take().unwrap();
    assert_eq!((rev, life), (revision, lifetime));
    assert_eq!(data, format!("1|{window}|{token}|{row}|reveal").as_bytes());
    println!("{}", String::from_utf8(data).unwrap());
    io::stdout().flush().unwrap();

    let (revision, lifetime, bytes) = read();
    let open: serde_json::Value = serde_json::from_str(&bytes).unwrap();
    let window = open["window"].as_str().unwrap();
    let token = open["token"].as_str().unwrap();
    let row = open["rows"][0]["id"].as_str().unwrap();
    let (mut ui, mut view) = compact(window);
    assert!(view.apply(revision, lifetime, bytes.as_bytes()));
    let label = if windows {
        "Open Example.txt"
    } else {
        "Example.txt, Document"
    };
    let nodes = ui.inspect();
    assert!(nodes.iter().any(|n| n.text == "Just now · example.test"));
    let target = nodes.iter().find(|n| n.label == label).unwrap();
    assert!(click(&mut ui, target.id));
    let (rev, life, data) = sent.take().unwrap();
    assert_eq!((rev, life), (revision, lifetime));
    assert_eq!(data, format!("1|{window}|{token}|{row}|open").as_bytes());
    println!("{}", String::from_utf8(data).unwrap());
    io::stdout().flush().unwrap();

    let (revision, lifetime, bytes) = read();
    let regular: serde_json::Value = serde_json::from_str(&bytes).unwrap();
    let window = regular["window"].as_str().unwrap();
    let token = regular["token"].as_str().unwrap();
    let mut library = Ui::new("Downloads", "space.aven.component", 360., 400.);
    let mut field = None;
    let mut downloads = DownloadView::mount_with_filter(
        &mut library,
        host,
        window,
        |_| true,
        signal(false),
        |ui| {
            field = aven_library_view::LibraryField::mount(
                ui,
                token,
                aven_library_view::LibraryField::header_label(
                    aven_library_view::RailSection::Downloads,
                    !windows,
                )
                .unwrap(),
                "Example",
                false,
                |generation, text, clear| generation == 1 && clear && text.is_empty(),
            );
        },
        record(),
    )
    .unwrap();
    library.on_snapshot(|_| Ok(()));
    assert!(downloads.apply(revision, lifetime, bytes.as_bytes()));
    let search = |ui: &Ui, cleared: bool| {
        let input = ui
            .inspect()
            .into_iter()
            .find(|n| {
                n.label
                    == if windows {
                        "Search Downloads"
                    } else {
                        "Search Downloads…"
                    }
            })
            .unwrap();
        assert_eq!(input.text, if cleared { "" } else { "Example" });
        assert_eq!(
            field.as_ref().unwrap().generation(),
            Some(u64::from(cleared))
        );
        input.id
    };
    let original = search(&library, false);
    let button = library
        .inspect()
        .into_iter()
        .find(|n| n.label == "Filter Downloads")
        .unwrap();
    let menu = native_menu::open_button(&mut library, button.id, 0);
    native_menu::invoke(&mut library, &menu, 1);
    assert_eq!(search(&library, false), original);
    let (rev, life, data) = sent.take().unwrap();
    assert_eq!((rev, life), (revision, lifetime));
    assert_eq!(data, format!("1|{window}|{token}|filter|reset").as_bytes());
    println!("{}", String::from_utf8(data).unwrap());
    for (next, action, verb, empty) in [
        (2, 10, "kind.1", None),
        (3, 1, "reset", Some("No Matches")),
        (4, 6, "status.2", Some("No Downloads Yet")),
    ] {
        if next == 4 {
            let clear = library
                .inspect()
                .into_iter()
                .find(|n| n.label == "Clear Search")
                .unwrap();
            assert!(click(&mut library, clear.id));
            assert_eq!(search(&library, true), original);
            println!("clear");
        }
        io::stdout().flush().unwrap();
        let (revision, lifetime, bytes) = read();
        assert_eq!((revision, lifetime), (next, next));
        let frame: serde_json::Value = serde_json::from_str(&bytes).unwrap();
        let token = frame["token"].as_str().unwrap();
        assert!(downloads.apply(revision, lifetime, bytes.as_bytes()));
        assert_eq!(search(&library, next == 4), original);
        let nodes = library.inspect();
        if let Some(message) = empty {
            assert!(nodes.iter().any(|n| n.text == message));
            assert!(!nodes.iter().any(|n| n.text == "Example.txt"));
        } else {
            for (index, title) in ["Example.txt", "Next.txt", "Older.txt"]
                .into_iter()
                .enumerate()
            {
                assert!(nodes.iter().any(|n| n.text == title));
                let day = frame["rows"][index].get("day");
                assert_eq!(day.is_some(), index != 1);
                if let Some(day) = day {
                    let day = day.as_str().unwrap();
                    assert!(!day.is_empty() && nodes.iter().any(|n| n.text == day));
                }
            }
        }
        let menu = native_menu::open_button(&mut library, button.id, 0);
        native_menu::invoke(&mut library, &menu, action);
        let (rev, life, data) = sent.take().unwrap();
        assert_eq!((rev, life), (revision, lifetime));
        assert_eq!(data, format!("1|{window}|{token}|filter|{verb}").as_bytes());
        println!("{}", String::from_utf8(data).unwrap());
    }
}
