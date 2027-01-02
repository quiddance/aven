//! A disposable regular-window root. All input comes from the paired synthetic owner.
#[path = "../../settings-view/tests/support/native_menu.rs"]
mod native_menu;
#[path = "../../sidebar-view/tests/support/tab_menu.rs"]
pub mod tab_menu;
use aven_command_view::{EditorEvent, EditorInput, TabRequest};
use aven_desktop_view::{
    mount_window, mount_window_with_command_editor, mount_window_with_command_overlay,
    mount_window_with_page, mount_window_with_tab_icon, CommandOwner, CommandScope, CommandSource,
};
use aven_toolbar_view::Host;
use eidos::{eidos_ui_event, eidos_ui_snapshot, eidos_ui_updates, Bytes, Commands, Ui};
use std::io::{self, BufRead, Read, Write};

const FIELD: &str = "Find in page";
const QUERY: &str = "東京 / café";

fn line() -> String {
    let mut text = String::new();
    io::stdin()
        .lock()
        .take((1 << 20) + 1)
        .read_line(&mut text)
        .unwrap();
    assert_eq!(text.pop(), Some('\n'));
    text
}

fn bytes(value: &str) -> Bytes {
    Bytes {
        data: value.as_ptr(),
        len: value.len(),
    }
}

// Copy only host intent bytes. Never re-encode the event before Swift validates it.
fn drain(ui: &mut Ui) -> Vec<Vec<u8>> {
    updates(ui, None)
}

fn updates(ui: &mut Ui, expected_focus: Option<u32>) -> Vec<Vec<u8>> {
    let mut batch = Commands::default();
    let mut events = Vec::new();
    let mut focus = Vec::new();
    // SAFETY: command storage stays live until the next mutation of this owned UI.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut batch), 1);
        for i in 0..batch.len {
            let c = &*batch.data.add(i);
            if c.op == 13 {
                focus.push(c.id);
            }
            if c.op == 30 {
                assert!(c.text.len > 0 && c.text.len <= 1 << 20);
                events.push(std::slice::from_raw_parts(c.text.data, c.text.len).to_vec());
            }
        }
    }
    assert_eq!(focus, expected_focus.as_slice());
    events
}

fn frame(ui: &mut Ui) {
    present(ui, None);
}

fn present(ui: &mut Ui, expected_focus: Option<u32>) {
    let data = line();
    // SAFETY: the snapshot borrows the frame only during this synchronous call.
    assert_eq!(unsafe { eidos_ui_snapshot(ui, bytes(&data)) }, 1);
    assert!(updates(ui, expected_focus).is_empty());
    println!("ready");
    io::stdout().flush().unwrap();
}

fn node(ui: &Ui, label: &str) -> eidos::NodeSnapshot {
    let mut matches = ui.inspect().into_iter().filter(|n| n.label == label);
    let result = matches.next().unwrap();
    assert!(matches.next().is_none());
    result
}

fn dispatch(ui: &mut Ui, id: u32, kind: u32, text: &str, flags: u8) {
    // SAFETY: the synthetic root and text both outlive the event.
    assert_eq!(
        unsafe { eidos_ui_event(ui, id, kind, bytes(text), flags) },
        1
    );
}

fn event(ui: &mut Ui, id: u32, kind: u32, text: &str, flags: u8) {
    dispatch(ui, id, kind, text, flags);
    forward_one(ui);
}

fn forward_one(ui: &mut Ui) {
    forward(ui, 1);
}

fn forward(ui: &mut Ui, expected: usize) {
    let events = drain(ui);
    assert_eq!(events.len(), expected);
    let mut out = io::stdout().lock();
    if expected > 1 {
        assert!(events.iter().map(Vec::len).sum::<usize>() <= 1 << 20);
        writeln!(out, "{}", events.len()).unwrap();
    }
    for event in events {
        assert!(!event.contains(&b'\n'));
        out.write_all(&event).unwrap();
        out.write_all(b"\n").unwrap();
    }
    out.flush().unwrap();
}

fn journey() {
    let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
    mount_window(&mut ui, line()).unwrap();
    frame(&mut ui);
    let field = node(&ui, FIELD);
    assert!(field.text.is_empty());
    for button in ["Find Next", "Find Previous"] {
        let id = node(&ui, button).id;
        // SAFETY: this test owns the field and dispatches on the creating thread.
        unsafe { eidos_ui_event(&mut ui, id, 0, bytes(""), 0) };
        assert!(drain(&mut ui).is_empty());
    }
    event(&mut ui, field.id, 1, QUERY, 0);
    for (index, count) in ["1 of 3", "2 of 3", "1 of 3", "2 of 3", "1 of 3"]
        .iter()
        .enumerate()
    {
        frame(&mut ui);
        let current = node(&ui, FIELD);
        assert_eq!(current.id, field.id);
        assert_eq!(current.text, QUERY);
        assert!(ui.inspect().iter().any(|n| n.text == *count));
        let next = node(&ui, "Find Next");
        let previous = node(&ui, "Find Previous");
        match index {
            0 => event(&mut ui, next.id, 0, "", 0),
            1 => event(&mut ui, current.id, 3, "", 1),
            2 => event(&mut ui, current.id, 3, "", 0),
            3 => event(&mut ui, previous.id, 0, "", 0),
            _ => event(&mut ui, next.id, 0, "", 0),
        }
    }
    frame(&mut ui);
    assert!(!ui.inspect().iter().any(|n| n.label == FIELD));
    // SAFETY: the UI is live, the intentionally obsolete node ID must be rejected.
    assert_eq!(
        unsafe { eidos_ui_event(&mut ui, field.id, 1, bytes("late"), 0) },
        0
    );
    assert!(drain(&mut ui).is_empty());
    frame(&mut ui);
    let replacement = node(&ui, FIELD);
    assert_ne!(replacement.id, field.id);
    assert_eq!(replacement.text, QUERY);
    frame(&mut ui);
    assert!(ui.inspect().iter().any(|n| n.text == "0 of 0"));
    let close = node(&ui, "Close Find");
    event(&mut ui, close.id, 0, "", 0);
    frame(&mut ui);
    assert!(!ui.inspect().iter().any(|n| n.label == FIELD));
}

fn combined_window(host: Host, address: &str) {
    let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
    mount_window_with_page(&mut ui, line(), host).unwrap();
    let slot = ui.inspect().iter().find(|n| n.kind == 9).unwrap().id;
    let mut retained = None;
    for action in [address, "Back", "Forward", "Stop", "Reload"] {
        frame(&mut ui);
        let field = node(&ui, FIELD);
        let editor = node(&ui, address);
        let command = node(&ui, "New Document");
        assert_eq!(field.text, QUERY);
        let ids = (field.id, editor.id, command.id);
        assert_eq!(*retained.get_or_insert(ids), ids);
        let id = if action == address {
            editor.id
        } else {
            ui.inspect().iter().find(|n| n.text == action).unwrap().id
        };
        event(&mut ui, id, 0, "", 0);
        // One click consumes both slots, without retiring the command opening.
        // SAFETY: Synchronous input to this owned root and an empty borrowed payload.
        unsafe { eidos_ui_event(&mut ui, editor.id, 0, bytes(""), 0) };
        assert!(drain(&mut ui).is_empty());
    }
    let (_, editor, command) = retained.unwrap();
    event(&mut ui, command, 0, "", 0);
    present(&mut ui, Some(slot));
    assert!(!ui.inspect().iter().any(|n| n.id == command));
    frame(&mut ui);
    assert_eq!(node(&ui, address).id, editor);
    frame(&mut ui);
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.label.is_empty() && n.text.is_empty()));
    // SAFETY: The root is live and the retired address ID must be rejected.
    assert_eq!(
        unsafe { eidos_ui_event(&mut ui, editor, 0, bytes(""), 0) },
        0
    );
    assert!(drain(&mut ui).is_empty());
}

fn rename_in_window(ui: &mut Ui, host: Host, address: &str, ids: (u32, u32)) {
    let draft = "  Reading 東京  ";
    let mut field = None;
    for retry in [false, true] {
        if retry && matches!(host, Host::Mac) {
            break;
        }
        let data = line();
        // SAFETY: the owner frame outlives this synchronous snapshot.
        assert_eq!(unsafe { eidos_ui_snapshot(ui, bytes(&data)) }, 1);
        let editor = node(ui, "Rename Background");
        assert_eq!(*field.get_or_insert(editor.id), editor.id);
        assert_eq!(editor.text, if retry { draft } else { "Background" });
        assert!(updates(ui, (!retry).then_some(editor.id)).is_empty());
        assert_eq!(node(ui, FIELD).text, QUERY);
        assert_eq!((node(ui, FIELD).id, node(ui, address).id), ids);
        println!("ready");
        io::stdout().flush().unwrap();
        if !retry {
            let data = [
                1u32.to_le_bytes(),
                editor.id.to_le_bytes(),
                0u32.to_le_bytes(),
            ]
            .concat();
            let focus = Bytes {
                data: data.as_ptr(),
                len: data.len(),
            };
            // SAFETY: the field and focus bytes stay live through dispatch.
            unsafe {
                assert_eq!(eidos::eidos_ui_focus(ui, focus), 1);
                assert_eq!(eidos_ui_event(ui, editor.id, 1, bytes(draft), 0), 1);
            }
            assert!(drain(ui).is_empty());
        }
        event(ui, editor.id, 3, "", 0);
    }
}

fn icon_in_window(ui: &mut Ui, host: Host, address: &str, ids: (u32, u32)) {
    let windows = matches!(host, Host::Windows);
    for retry in [false, true] {
        if retry && !windows {
            break;
        }
        let data = line();
        // SAFETY: the owned snapshot stays live during synchronous validation.
        assert_eq!(unsafe { eidos_ui_snapshot(ui, bytes(&data)) }, 1);
        let field = node(ui, "Emoji");
        assert!(updates(ui, windows.then_some(field.id)).is_empty());
        assert_eq!((node(ui, FIELD).id, node(ui, address).id), ids);
        assert_eq!(node(ui, FIELD).text, QUERY);
        println!("ready");
        io::stdout().flush().unwrap();
        if !retry {
            let tile = node(ui, if windows { "Home" } else { "🏠" });
            // SAFETY: dispatch to the current synthetic icon grid.
            assert_eq!(unsafe { eidos_ui_event(ui, tile.id, 0, bytes(""), 0) }, 1);
            assert!(drain(ui).is_empty());
        }
        let action = if retry { "Cancel" } else { "Save" };
        let button = ui
            .inspect()
            .into_iter()
            .find(|n| n.kind == 3 && n.text == action)
            .unwrap();
        event(ui, button.id, 0, "", 0);
    }
}

fn row_menu(host: Host, address: &str) {
    let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
    let _editor =
        mount_window_with_tab_icon(&mut ui, line(), host, |window, session, revision, draft| {
            println!("{window}|{session}|{revision}|{draft}");
            io::stdout().flush().unwrap();
            true
        }, str::to_owned, |root,session,revision,preset,emoji| {
            println!("{}", serde_json::json!({"root":root,"session":session,"revision":revision,"preset":preset,"emoji":emoji}));
            io::stdout().flush().unwrap();
            let ticket = line().parse::<u64>().unwrap();
            (ticket != 0).then_some(ticket)
        })
        .unwrap();
    let name = line();
    let mut retained = None;
    // Mac starts with clean and exact links. Windows offers Copy Link after Split.
    // Split precedes Duplicate on Mac and follows Show in New Window on Windows.
    // Mac lists folders before Move to. Windows places them after Pin and Add to Essentials.
    // Mac groups Rename with Icon and Mute. Windows places Rename before placement Pin.
    // Skip the checked No Website Rule and current Space.
    let order: &[u32] = match host {
        Host::Mac => &[6, 7, 8, 10, 11, 15, 16, 17, 12, 13, 1, 2, 3, 4, 5],
        Host::Windows => &[3, 1, 2, 8, 9, 11, 12, 14, 16, 17, 15, 4, 5, 13, 6],
    };
    for (index, &item) in order.iter().enumerate() {
        frame(&mut ui);
        let field = node(&ui, FIELD);
        assert_eq!(field.text, QUERY);
        let ids = (field.id, node(&ui, address).id);
        assert_eq!(*retained.get_or_insert(ids), ids);
        let _heading = node(&ui, &name);
        let row = node(&ui, "Background");
        let menu = tab_menu::open(&mut ui, row.id);
        tab_menu::invoke(&mut ui, &menu, item);
        forward_one(&mut ui);
        assert_eq!(node(&ui, "Background").label, "Background");
        assert_eq!(node(&ui, FIELD).id, field.id);
        if index == 12 {
            icon_in_window(&mut ui, host, address, ids);
        } else if index == 13 {
            rename_in_window(&mut ui, host, address, ids);
        }
    }
    frame(&mut ui);
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.label != "Background" && n.label != FIELD));
}

fn toggle_heading(host: Host, address: &str) {
    let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
    mount_window_with_page(&mut ui, line(), host).unwrap();
    let name = line();
    let mut retained = None;
    let mut last = None;
    for (visible, pins) in [(true, true), (true, false), (false, true)] {
        frame(&mut ui);
        assert_eq!(
            ui.inspect()
                .iter()
                .any(|n| n.label == "Folder Notes, Collapsed"),
            pins
        );
        let field = node(&ui, FIELD);
        assert_eq!(field.text, QUERY);
        let ids = (field.id, node(&ui, address).id);
        assert_eq!(*retained.get_or_insert(ids), ids);
        if let Some(id) = last {
            // SAFETY: stale input to this live synthetic root must be ignored.
            assert_eq!(unsafe { eidos_ui_event(&mut ui, id, 0, bytes(""), 0) }, 0);
            assert!(drain(&mut ui).is_empty());
        }
        if visible {
            let id = node(&ui, &name).id;
            event(&mut ui, id, 0, "", 0);
            last = Some(id);
        } else {
            assert!(ui.inspect().iter().all(|n| n.label != name));
        }
    }
    frame(&mut ui);
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.label.is_empty() && n.text.is_empty()));
}

fn empty_browser(host: Host, title: &str) {
    let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
    mount_window_with_command_overlay(&mut ui, line(), host).unwrap();
    for _ in 0..3 {
        frame(&mut ui);
        let id = node(&ui, title).id;
        event(&mut ui, id, 0, "", 0);
        // SAFETY: the owned root is live through the second click and overlay.
        unsafe { eidos_ui_event(&mut ui, id, 0, bytes(""), 0) };
        assert!(drain(&mut ui).is_empty());
        frame(&mut ui);
        assert!(ui.inspect().iter().all(|n| n.label != title));
        // SAFETY: a removed button must not dismiss or reopen the command bar.
        assert_eq!(unsafe { eidos_ui_event(&mut ui, id, 0, bytes(""), 0) }, 0);
        assert!(drain(&mut ui).is_empty());
        let shield = ui.inspect().into_iter().find(|n| n.kind == 22).unwrap();
        event(&mut ui, shield.id, 0, "", 0);
    }
    frame(&mut ui);
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.label != title && n.kind != 22));
    frame(&mut ui);
}

fn dismiss_twice(host: Host) {
    let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
    mount_window_with_command_overlay(&mut ui, line(), host).unwrap();
    for _ in 0..2 {
        frame(&mut ui);
        let command = node(&ui, "New Document").id;
        frame(&mut ui);
        assert_eq!(node(&ui, "New Document").id, command);
        let ids: Vec<_> = ui
            .inspect()
            .into_iter()
            .filter(|n| n.kind == 22)
            .map(|n| n.id)
            .collect();
        assert_eq!(ids.len(), 1);
        event(&mut ui, ids[0], 0, "", 0);
        // SAFETY: only this peer dispatches to its own root, before the owner closes it.
        unsafe { eidos_ui_event(&mut ui, ids[0], 0, bytes(""), 0) };
        assert!(drain(&mut ui).is_empty());
        frame(&mut ui);
        assert!(ui.inspect().iter().all(|n| n.id != command));
    }
    frame(&mut ui);
}

const EDITOR: &str = "Command query";
const DRAFTS: [&str; 2] = ["café", "café 東京"];

struct Owner;

impl CommandOwner for Owner {
    fn seed(&self, _: &CommandScope, opening: u64) -> Option<(String, String)> {
        assert_eq!(opening, 1);
        Some((EDITOR.into(), String::new()))
    }

    fn event(&self, source: CommandSource<'_>, event: EditorEvent) {
        let EditorInput::Edit(text) = event.input else {
            panic!("command fired with pending results")
        };
        assert_eq!(text, DRAFTS[event.generation as usize - 1]);
        assert_eq!(source.scope.session, &*event.session);
        println!(
            "{}|{}|{}|{}|{}",
            event.session, source.opening, source.root_revision, event.revision, event.generation
        );
        io::stdout().flush().unwrap();
    }

    fn tab(&self, _: CommandSource<'_>, _: TabRequest) -> bool {
        panic!("unexpected Tab")
    }
}

fn edit_then_dismiss(host: Host) {
    let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
    mount_window_with_command_editor(&mut ui, line(), host, Owner).unwrap();
    let first = line();
    // SAFETY: inspect the initial focus target after applying our owned frame.
    assert_eq!(unsafe { eidos_ui_snapshot(&mut ui, bytes(&first)) }, 1);
    let field = node(&ui, EDITOR).id;
    assert!(updates(&mut ui, Some(field)).is_empty());
    println!("ready");
    io::stdout().flush().unwrap();
    for (index, text) in DRAFTS.iter().enumerate() {
        if index != 0 {
            frame(&mut ui);
            let retained = node(&ui, EDITOR);
            assert_eq!(retained.id, field);
            assert_eq!(retained.text, DRAFTS[index - 1]);
        }
        // SAFETY: both events are synchronous and refer to the same owned field.
        unsafe {
            assert_eq!(eidos_ui_event(&mut ui, field, 1, bytes(text), 0), 1);
            eidos_ui_event(&mut ui, field, 3, bytes(""), 0);
        }
        assert!(drain(&mut ui).is_empty());
    }
    let shield = ui.inspect().into_iter().find(|n| n.kind == 22).unwrap();
    event(&mut ui, shield.id, 0, "", 0);
    frame(&mut ui);
    assert!(ui.inspect().iter().all(|n| n.id != field && n.kind != 22));
    frame(&mut ui);
}

#[path = "../tests/support/decoration_updates.rs"]
mod decoration_updates;

fn decorated_sidebar(host: Host, address: &str) {
    let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
    mount_window_with_page(&mut ui, line(), host).unwrap();
    let mut retained = None;
    for decorated in [true, false, true] {
        let data = line();
        // SAFETY: this owned snapshot stays valid through synchronous application.
        assert_eq!(unsafe { eidos_ui_snapshot(&mut ui, bytes(&data)) }, 1);
        let ids = ["New Tab", "Essential Mail", FIELD, address].map(|name| node(&ui, name).id);
        assert_eq!(*retained.get_or_insert(ids), ids);
        assert_eq!(node(&ui, FIELD).text, QUERY);
        decoration_updates::check(&mut ui, host, ids[0], decorated, decorated);
        println!("ready");
        io::stdout().flush().unwrap();
    }
    event(&mut ui, retained.unwrap()[0], 0, "", 0);
    frame(&mut ui);
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.label.is_empty() && n.text.is_empty()));
}

fn folder_menu(host: Host, address: &str) {
    let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
    mount_window_with_page(&mut ui, line(), host).unwrap();
    let mut retained = None;
    for _ in 0..2 {
        frame(&mut ui);
        let ids = ["New Tab", "Essential Mail", FIELD, address].map(|name| node(&ui, name).id);
        let page = ui.inspect().into_iter().find(|n| n.kind == 9).unwrap().id;
        assert_eq!(*retained.get_or_insert((ids, page)), (ids, page));
        assert_eq!(node(&ui, FIELD).text, QUERY);
        assert!(ui.inspect().iter().any(|n| n.kind == 2 && n.text == "2"));
    }
    let target = node(&ui, "Folder Parent › Source, Expanded").id;
    let pending = tab_menu::open(&mut ui, target);
    // New Subfolder, Rename and Change Icon in host order, Top Level,
    // then the two destinations with the same display name.
    tab_menu::invoke(&mut ui, &pending, 6);
    tab_menu::invoke(&mut ui, &pending, 7);
    forward_one(&mut ui);
    frame(&mut ui);
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.label.is_empty() && n.text.is_empty()));
}

fn sidebar_artwork(host: Host, address: &str) {
    use aven_desktop_view::{mount_window_with_artwork, ArtworkTarget};
    let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
    let artwork = mount_window_with_artwork(&mut ui, line(), host).unwrap();
    frame(&mut ui);
    let controls = |ui: &Ui| {
        assert_eq!(node(ui, FIELD).text, QUERY);
        assert!(ui.inspect().iter().any(|n| n.kind == 2 && n.text == "2"));
        [
            "Essential Mail",
            "Pinned",
            "Regular, Active",
            FIELD,
            address,
        ]
        .map(|s| node(ui, s).id)
    };
    let original = controls(&ui);
    let page = ui.inspect().into_iter().find(|n| n.kind == 9).unwrap().id;
    let mut retired = None;
    for tile in [true, false, false] {
        let raw = line();
        let metadata: serde_json::Value = serde_json::from_str(&raw).unwrap();
        let image: Vec<u8> = serde_json::from_str(&line()).unwrap();
        let tab = metadata["tab"].as_str().unwrap();
        let token = metadata["presentation"].as_str().unwrap();
        let target = if tile {
            ArtworkTarget::Essential(tab)
        } else {
            ArtworkTarget::Row(tab)
        };
        assert!(artwork.apply(1, token, target, 1, Some((raw.as_bytes(), &image))));
        retired = Some((metadata, raw));
    }
    assert_eq!(controls(&ui), original);
    assert_eq!(
        ui.inspect()
            .iter()
            .filter(|n| n.kind == 9 && n.id != page)
            .count(),
        1
    );
    assert!(ui.inspect().iter().filter(|n| n.text == "\u{F0F0}").count() >= 2);
    assert!(drain(&mut ui).is_empty());
    frame(&mut ui);
    let (metadata, raw) = retired.unwrap();
    assert!(!artwork.apply(
        1,
        metadata["presentation"].as_str().unwrap(),
        ArtworkTarget::Row(metadata["tab"].as_str().unwrap()),
        1,
        Some((raw.as_bytes(), &[]))
    ));
    assert_eq!(controls(&ui), original);
    assert!(ui.inspect().iter().all(|n| n.kind != 9 || n.id == page));
    event(&mut ui, original[2], 0, "", 0);
    frame(&mut ui);
}

fn find_batches(host: Host, address: &str) {
    let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
    mount_window_with_page(&mut ui, line(), host).unwrap();
    let controls = |ui: &Ui| {
        [FIELD, "Find Previous", "Find Next", "Close Find", address].map(|label| node(ui, label).id)
    };
    frame(&mut ui);
    let ids = controls(&ui);
    let [field, previous, next, close, _] = ids;
    assert_eq!(node(&ui, FIELD).text, "seed");
    // Copy both actual intents in one drain, before any reply can refresh the field.
    for (pair, query) in [
        ([(field, 1, "東京"), (next, 0, "")], "東京"),
        ([(previous, 0, ""), (field, 1, "café")], "café"),
    ] {
        for (id, kind, text) in pair {
            dispatch(&mut ui, id, kind, text, 0);
        }
        forward(&mut ui, 2);
        frame(&mut ui);
        assert_eq!(controls(&ui), ids);
        assert_eq!(node(&ui, FIELD).text, query);
    }
    dispatch(&mut ui, close, 0, "", 0);
    dispatch(&mut ui, close, 0, "", 0);
    forward(&mut ui, 2);
    frame(&mut ui);
    assert!(ui
        .inspect()
        .iter()
        .all(|n| ![field, previous, next, close].contains(&n.id)));
}

fn footer(host: Host, address: &str) {
    let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
    mount_window_with_page(&mut ui, line(), host).unwrap();
    let mut retained = None;
    let outer = match host {
        Host::Mac => "View Library",
        Host::Windows => "Downloads",
    };
    for label in [outer, "Space Home", "Create New"] {
        frame(&mut ui);
        let page = ui.inspect().into_iter().find(|n| n.kind == 9).unwrap().id;
        let controls = [node(&ui, FIELD).id, node(&ui, address).id, page];
        assert_eq!(*retained.get_or_insert(controls), controls);
        assert_eq!(node(&ui, FIELD).text, QUERY);
        node(&ui, "Space Work");
        let button = node(&ui, label).id;
        event(&mut ui, button, 0, "", 0);
        assert!(ui.inspect().iter().all(|n| n.label != label));
    }
    frame(&mut ui);
}

fn library_drawer(host: Host, address: &str, downloads: bool) {
    let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
    let mac = matches!(host, Host::Mac);
    let edit = |revision: u64, opening: &str, generation: u64, text: &str, clear: bool| {
        assert_eq!(text, if clear { "" } else { "absent" });
        let kind = if clear { "clear" } else { "edit" };
        println!("{revision}|{opening}|{generation}|{kind}");
        io::stdout().flush().unwrap();
        line() == "accepted"
    };
    use aven_library_view::RailSection::{Archived, Downloads};
    let section = if downloads {
        use aven_download_view::Host as DownloadHost;
        let placement = match host {
            #[cfg(target_vendor = "apple")]
            Host::Mac => DownloadHost::Mac,
            #[cfg(not(target_vendor = "apple"))]
            Host::Mac => panic!("Mac templates require the Apple host"),
            Host::Windows => DownloadHost::Windows {
                animations_enabled: eidos::signal(false),
            },
        };
        aven_desktop_view::mount_window_with_downloads(
            &mut ui,
            line(),
            placement,
            edit,
            eidos::signal(false),
            |_| true,
        )
        .unwrap();
        Downloads
    } else {
        aven_desktop_view::mount_window_with_archive(&mut ui, line(), host, edit, |_| {
            "recent".into()
        })
        .unwrap();
        Archived
    };
    let retained = |ui: &Ui| {
        let page = ui.inspect().into_iter().find(|n| n.kind == 9).unwrap().id;
        assert_eq!(node(ui, FIELD).text, QUERY);
        (page, node(ui, FIELD).id, node(ui, address).id)
    };
    frame(&mut ui);
    let original = retained(&ui);
    let prompt = aven_library_view::LibraryField::header_label(section, mac).unwrap();
    let restore = "Restore 東京, archive.invalid · recent";
    let mut editor = None;
    for step in 0..if downloads { 5 } else { 4 } {
        frame(&mut ui);
        assert_eq!(retained(&ui), original);
        let field = node(&ui, prompt);
        assert_eq!(*editor.get_or_insert(field.id), field.id);
        assert_eq!(field.text, if step == 1 { "absent" } else { "" });
        match step {
            0 => {
                node(
                    &ui,
                    if downloads {
                        "Actions for Example.txt"
                    } else {
                        restore
                    },
                );
                dispatch(&mut ui, field.id, 1, "absent", 0);
                assert!(drain(&mut ui).is_empty());
            }
            1 => {
                let empty = if mac && !downloads {
                    "No Archived Tabs"
                } else {
                    "No Matches"
                };
                assert!(ui.inspect().iter().any(|n| n.text == empty));
                let clear = node(&ui, "Clear Search").id;
                dispatch(&mut ui, clear, 0, "", 0);
                assert!(updates(&mut ui, Some(field.id)).is_empty());
            }
            2 | 3 if downloads => {
                let button = node(
                    &ui,
                    if step == 2 {
                        "Filter Downloads"
                    } else {
                        "Actions for Example.txt"
                    },
                )
                .id;
                let menu = native_menu::open_button(&mut ui, button, 0);
                native_menu::invoke(&mut ui, &menu, 1);
                forward_one(&mut ui);
                continue;
            }
            _ => {
                let button = node(
                    &ui,
                    if step == 2 {
                        restore
                    } else {
                        "Back to Browser"
                    },
                )
                .id;
                event(&mut ui, button, 0, "", 0);
                continue;
            }
        }
        println!("applied");
        io::stdout().flush().unwrap();
    }
    frame(&mut ui);
    assert_eq!(retained(&ui), original);
    assert!(ui.inspect().iter().all(|n| n.label != prompt));
    frame(&mut ui);
}

fn main() {
    journey();
    journey();
    combined_window(Host::Mac, "Address bar");
    combined_window(Host::Windows, "example.test");
    toggle_heading(Host::Mac, "Address bar");
    toggle_heading(Host::Windows, "example.test");
    row_menu(Host::Mac, "Address bar");
    row_menu(Host::Windows, "example.test");
    empty_browser(Host::Mac, "Search or enter a URL (⌘T)");
    empty_browser(Host::Windows, "Search or enter a URL");
    dismiss_twice(Host::Mac);
    dismiss_twice(Host::Windows);
    edit_then_dismiss(Host::Mac);
    edit_then_dismiss(Host::Windows);
    decorated_sidebar(Host::Mac, "Address bar");
    decorated_sidebar(Host::Windows, "example.test");
    folder_menu(Host::Mac, "Address bar");
    folder_menu(Host::Windows, "example.test");
    sidebar_artwork(Host::Mac, "Address bar");
    sidebar_artwork(Host::Windows, "example.test");
    find_batches(Host::Mac, "Address bar");
    find_batches(Host::Windows, "example.test");
    footer(Host::Mac, "Address bar");
    footer(Host::Windows, "example.test");
    for downloads in [false, true] {
        library_drawer(Host::Mac, "Address bar", downloads);
        library_drawer(Host::Windows, "example.test", downloads);
    }
}
