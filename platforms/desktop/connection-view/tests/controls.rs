use aven_connection_view::{ConnectionView, Host, SYMBOLS};
use eidos::{batch, eidos_ui_event, eidos_ui_updates, Bytes, Commands, Ui};
use serde_json::Value;
use std::{cell::RefCell, rc::Rc};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const DATA: &str = include_str!("fixtures/connection-v1.jsonl");
type Events = Rc<RefCell<Vec<Vec<u8>>>>;

fn mount(host: Host) -> (Ui, ConnectionView, Events) {
    let mut ui = Ui::new("Connection", "space.aven.component", 28., 28.);
    let events = Events::default();
    let output = events.clone();
    let view = ConnectionView::mount(
        &mut ui,
        host,
        WINDOW,
        |key| SYMBOLS.contains(&key),
        move |bytes| output.borrow_mut().push(bytes.to_vec()),
    )
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, events)
}

fn click(ui: &mut Ui, id: u32) {
    // SAFETY: UI and empty event bytes live throughout this synchronous call.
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

fn frame(i: usize) -> &'static [u8] {
    DATA.lines().nth(i).unwrap().as_bytes()
}

fn id(ui: &Ui) -> u32 {
    ui.inspect().into_iter().find(|n| n.kind == 15).unwrap().id
}

fn check_frame(host: Host, mac: bool) {
    let (mut ui, mut view, events) = mount(host);
    for (i, line) in DATA.lines().enumerate() {
        let data: Value = serde_json::from_str(line).unwrap();
        let inspect = data["inspect"].as_bool().unwrap();
        let title = data["title"].as_str().unwrap();
        let detail = data["detail"].as_str().unwrap();
        let symbol = data["symbol"].as_str().unwrap();
        assert!(view.apply(i as u64 + 1, 1, Some(line.as_bytes())));
        let nodes = ui.inspect();
        assert_eq!(
            nodes.iter().filter(|n| n.kind == 15).count(),
            usize::from(inspect)
        );
        let icon = nodes
            .iter()
            .find(|n| n.kind == if mac { 16 } else { 2 })
            .unwrap();
        if mac {
            assert_eq!(icon.text, format!("required:{symbol}"));
        }
        let control = if inspect { id(&ui) } else { icon.id };
        if inspect || mac {
            assert!(nodes.iter().any(|n| n.id == control && n.label == title));
        }
        let expected_tip = [title, detail, if inspect { "View Certificate" } else { "" }]
            .into_iter()
            .filter(|s| !s.is_empty())
            .collect::<Vec<_>>()
            .join("\n");
        let value = if mac { detail } else { "" };
        let hint = match (mac, inspect) {
            (true, true) => "Inspect this site's certificate".to_owned(),
            (true, false) => String::new(),
            (false, true) => format!("{detail} View Certificate").trim().to_owned(),
            (false, false) => detail.to_owned(),
        };
        let mut commands = Commands::default();
        let mut seen = Vec::new();
        let mut fixed_icons = Vec::new();
        // SAFETY: no further UI call until all borrowed commands have been checked.
        unsafe {
            assert_eq!(eidos_ui_updates(&mut ui, &mut commands), 1);
            for i in 0..commands.len {
                let cmd = &*commands.data.add(i);
                if cmd.op == 55 {
                    fixed_icons.push(cmd.id);
                }
                if cmd.id != control {
                    continue;
                }
                let (text, label) = match cmd.op {
                    33 => (expected_tip.as_str(), ""),
                    47 => (title, ""),
                    53 => (value, hint.as_str()),
                    _ => continue,
                };
                seen.push(cmd.op);
                for (bytes, expected) in [(cmd.text, text), (cmd.label, label)] {
                    assert_eq!(bytes.len, expected.len());
                    if bytes.len > 0 {
                        assert_eq!(
                            std::slice::from_raw_parts(bytes.data, bytes.len),
                            expected.as_bytes()
                        );
                    }
                }
            }
        }
        assert!(seen.contains(&33) && seen.contains(&53));
        if !inspect && !mac {
            assert!(seen.contains(&47));
            assert_eq!(fixed_icons, [icon.id]);
        } else {
            assert!(fixed_icons.is_empty());
        }
        click(&mut ui, control);
        click(&mut ui, control);
        if inspect {
            let token = data["token"].as_str().unwrap();
            assert_eq!(
                events.take(),
                [format!("1|{WINDOW}|{token}|certificate").as_bytes()]
            );
        } else {
            assert!(events.borrow().is_empty());
        }
    }
}

#[test]
fn windows_text_and_button_help() {
    check_frame(Host::Windows, false);
}

#[cfg(target_vendor = "apple")]
#[test]
fn mac_templates_value_and_inspection_hint() {
    use aven_connection_view::MacColors;
    use eidos::{signal, Color};
    check_frame(
        Host::Mac(signal(MacColors {
            green: Color(1),
            orange: Color(2),
            red: Color(3),
            secondary: Color(4),
        })),
        true,
    );
}

#[test]
fn missing_resources_or_bad_owner_prevent_mount() {
    let mut ui = Ui::new("Connection", "space.aven.component", 28., 28.);
    for missing in SYMBOLS {
        assert!(ConnectionView::mount(
            &mut ui,
            Host::Windows,
            WINDOW,
            |key| key != missing,
            |_| {}
        )
        .is_none());
    }
    assert!(ConnectionView::mount(&mut ui, Host::Windows, "bad", |_| true, |_| {}).is_none());
}

#[test]
fn stale_replaced_and_retired_actions_never_inspect() {
    let (mut ui, mut view, events) = mount(Host::Windows);
    assert!(view.apply(1, 1, Some(frame(0))));
    let old = id(&ui);
    let refresh = DATA
        .lines()
        .next()
        .unwrap()
        .replace("000000000011", "000000000090");
    batch(|| {
        assert!(view.apply(2, 1, Some(refresh.as_bytes())));
        click(&mut ui, old);
    });
    let refreshed = id(&ui);
    assert_ne!(refreshed, old);
    click(&mut ui, old);
    assert!(events.borrow().is_empty());
    let replacement = refresh.replace("000000000090", "000000000091");
    assert!(view.apply(3, 2, Some(replacement.as_bytes())));
    let new = id(&ui);
    assert_ne!(refreshed, new);
    click(&mut ui, refreshed);
    assert_ne!(old, new);
    click(&mut ui, old);
    assert!(!view.apply(4, 2, Some(replacement.as_bytes())));
    click(&mut ui, new);
    assert!(!view.apply(5, 1, Some(frame(2))));
    assert!(!view.apply(5, 2, Some(frame(2))));
    assert!(view.apply(6, 2, Some(frame(2))));
    let live = id(&ui);
    batch(|| {
        assert!(view.apply(7, 2, Some(frame(1))));
        click(&mut ui, live);
    });
    assert!(view.apply(8, 2, Some(frame(3))));
    let before = id(&ui);
    assert!(!view.apply(9, 2, None));
    click(&mut ui, before);
    assert!(view.apply(10, 3, Some(frame(4))));
    let last = id(&ui);
    batch(|| {
        drop(view);
        click(&mut ui, last);
    });
    assert!(events.borrow().is_empty());
}
