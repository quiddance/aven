use aven_settings_view::quick_view::QuickView;
use eidos::{batch, eidos_ui_event, eidos_ui_updates, Bytes, Commands, Ui};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const CLOSE: &str = "Close Quick View";
const MAX: &str = "Maximize Quick View";
const SPLIT: &str = "Open in Split";
type Events = Rc<RefCell<Vec<String>>>;

fn mount() -> (Ui, QuickView, Events) {
    let mut ui = Ui::new("Preview", "space.aven.component", 36., 100.);
    let events = Events::default();
    let sink = events.clone();
    let view = QuickView::mount(&mut ui, SESSION, move |bytes| {
        sink.borrow_mut()
            .push(String::from_utf8(bytes.to_vec()).unwrap())
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, events)
}

fn frame(rev: u64, style: &str) -> Value {
    json!({"version":1,"session":SESSION,"revision":rev,"style":style,"interactive":true,
        "closeHint":CLOSE,"maximize":"enabled","split":style=="mac","highlighted":false})
}

fn apply(view: &mut QuickView, data: Value) -> bool {
    view.apply(
        data["revision"].as_u64().unwrap(),
        Some(data.to_string().as_bytes()),
    )
}

fn buttons(ui: &Ui, labels: &[&str]) -> Vec<u32> {
    let nodes = ui.inspect();
    let actions = nodes.iter().filter(|n| n.kind == 15).collect::<Vec<_>>();
    assert_eq!(
        actions.iter().map(|n| n.label.as_str()).collect::<Vec<_>>(),
        labels
    );
    actions.iter().map(|n| n.id).collect()
}

fn click(ui: &mut Ui, id: u32) -> bool {
    // SAFETY: The test owns the UI for this synchronous click.
    unsafe { eidos_ui_event(ui, id, 0, Bytes::default(), 0) == 1 }
}

#[test]
fn mac_highlight_uses_the_owner_hint_and_does_not_request_focus() {
    let (mut ui, mut view, events) = mount();
    let mut page = frame(1, "mac");
    let hint = "Press Escape again to close Quick View";
    page["highlighted"] = json!(true);
    page["closeHint"] = json!(hint);
    assert!(apply(&mut view, page));
    let ids = buttons(&ui, &[CLOSE, MAX, SPLIT]);
    let mut commands = Commands::default();
    // SAFETY: Inspect borrowed commands before the next UI operation.
    unsafe {
        assert_eq!(eidos_ui_updates(&mut ui, &mut commands), 1);
        assert!(commands.len > 0 && !commands.data.is_null());
        let updates = std::slice::from_raw_parts(commands.data, commands.len);
        assert!(!updates.iter().any(|c| c.op == 13));
        // The native fill uses 8-bit opacity, rounded from 0.35.
        let fills = updates
            .iter()
            .filter(|c| c.op == 87)
            .map(|c| (c.id, c.index))
            .collect::<Vec<_>>();
        assert_eq!(fills, [(ids[0], 89)]);
        let close = updates
            .iter()
            .rev()
            .find(|c| c.op == 5 && c.id == ids[0])
            .unwrap();
        assert_eq!(close.appearance.corner_radius, 6.);
        assert_ne!(close.appearance.mask & (1 << 16), 0); // Plain
        assert_eq!(close.appearance.mask & (1 << 15), 0); // Not prominent
        for (id, op, expected) in [
            (ids[0], 33, hint),
            (ids[0], 53, hint),
            (ids[1], 33, "Maximize into a New Tab"),
            (ids[2], 33, SPLIT),
        ] {
            let text = updates
                .iter()
                .find(|c| c.id == id && c.op == op)
                .unwrap()
                .text;
            assert!(!text.data.is_null());
            assert_eq!(
                std::slice::from_raw_parts(text.data, text.len),
                expected.as_bytes()
            );
        }
    }
    let mut layout = eidos::Frames::default();
    // SAFETY: Read the frames before another mutation. Button sizes are explicit.
    unsafe {
        assert_eq!(
            eidos::eidos_ui_layout(&mut ui, 36., 100., None, std::ptr::null_mut(), &mut layout),
            1
        );
        assert!(!layout.data.is_null() && layout.len > 0);
        let frames = std::slice::from_raw_parts(layout.data, layout.len);
        for (index, id) in ids.iter().enumerate() {
            let frame = frames.iter().find(|f| f.id == *id).unwrap();
            assert_eq!((frame.width, frame.height), (28., 28.));
            assert_eq!((frame.x, frame.y), (4., 4. + 32. * index as f32));
        }
    }
    batch(|| {
        assert!(click(&mut ui, ids[2]));
        click(&mut ui, ids[2]);
        click(&mut ui, ids[0]);
    });
    assert_eq!(events.take(), [format!("1|{SESSION}|1|split")]);
    buttons(&ui, &[]);
}

#[test]
fn disabled_hidden_and_noninteractive_actions_cannot_submit() {
    let (mut ui, mut view, events) = mount();
    let mut disabled = frame(1, "windows");
    disabled["maximize"] = json!("disabled");
    assert!(apply(&mut view, disabled));
    let ids = buttons(&ui, &[CLOSE, MAX]);
    assert!(!click(&mut ui, ids[1]));
    assert!(click(&mut ui, ids[0]));
    assert_eq!(events.take(), [format!("1|{SESSION}|1|close")]);
    for (rev, style) in [(2, "mac"), (3, "windows")] {
        let mut blocked = frame(rev, style);
        blocked["interactive"] = json!(false);
        blocked["split"] = json!(false);
        assert!(apply(&mut view, blocked));
        for id in buttons(&ui, &[CLOSE, MAX]) {
            assert!(!click(&mut ui, id));
        }
    }
    let mut hidden = frame(4, "windows");
    hidden["maximize"] = json!("hidden");
    assert!(apply(&mut view, hidden));
    buttons(&ui, &[CLOSE]);
    assert!(apply(&mut view, frame(5, "windows")));
    let ids = buttons(&ui, &[CLOSE, MAX]);
    assert!(click(&mut ui, ids[1]));
    assert_eq!(events.take(), [format!("1|{SESSION}|5|maximize")]);
}

#[test]
fn refresh_clear_and_drop_retire_actions_before_the_batch_flushes() {
    let (mut ui, mut view, events) = mount();
    assert!(apply(&mut view, frame(1, "mac")));
    let old = buttons(&ui, &[CLOSE, MAX, SPLIT]);
    batch(|| {
        assert!(apply(&mut view, frame(2, "mac")));
        for id in old {
            click(&mut ui, id);
        }
    });
    let live = buttons(&ui, &[CLOSE, MAX, SPLIT]);
    assert!(!view.apply(1, None));
    assert!(!view.apply(2, None));
    assert_eq!(buttons(&ui, &[CLOSE, MAX, SPLIT]), live);
    batch(|| {
        assert!(!view.apply(3, None));
        click(&mut ui, live[1]);
    });
    buttons(&ui, &[]);
    assert!(apply(&mut view, frame(4, "windows")));
    let last = buttons(&ui, &[CLOSE, MAX]);
    batch(|| {
        drop(view);
        click(&mut ui, last[0]);
    });
    buttons(&ui, &[]);
    assert!(events.borrow().is_empty());
}

#[test]
fn only_strict_bounded_host_frames_are_exposed() {
    let (ui, mut view, events) = mount();
    let mut rev = 0;
    for (style, key, value) in [
        ("mac", "version", json!(2)),
        ("mac", "session", json!(SESSION.to_lowercase())),
        ("mac", "revision", json!(0)),
        ("mac", "style", json!("unknown")),
        ("mac", "unexpected", json!(false)),
        ("mac", "closeHint", json!(" ")),
        ("mac", "closeHint", json!("x\n")),
        ("mac", "closeHint", json!("é".repeat(2049))),
        ("mac", "maximize", json!("disabled")),
        ("mac", "interactive", json!(false)),
        ("windows", "maximize", json!("unknown")),
        ("windows", "closeHint", json!("unexpected")),
        ("windows", "split", json!(true)),
        ("windows", "highlighted", json!(true)),
        ("windows", "interactive", Value::Null),
    ] {
        rev += 1;
        assert!(apply(&mut view, frame(rev, style)));
        rev += 1;
        let mut bad = frame(rev, style);
        bad[key] = value;
        assert!(!view.apply(rev, Some(bad.to_string().as_bytes())));
        buttons(&ui, &[]);
    }
    let mut exact = frame(rev + 1, "mac");
    exact["closeHint"] = json!("é".repeat(2048));
    let mut bytes = exact.to_string().into_bytes();
    bytes.resize(32 * 1024, b' ');
    assert!(view.apply(rev + 1, Some(&bytes)));
    exact["revision"] = json!(rev + 2);
    let mut bytes = exact.to_string().into_bytes();
    bytes.resize(32 * 1024 + 1, b' ');
    assert!(!view.apply(rev + 2, Some(&bytes)));
    buttons(&ui, &[]);
    assert!(events.borrow().is_empty());
}

#[test]
fn transitions_hide_the_whole_rail_but_not_an_unavailable_windows_promotion() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, events) = mount();
        for (revision, interactive) in [(1, false), (2, true), (3, false)] {
            let mut page = frame(revision, style);
            page["interactive"] = json!(interactive);
            page["split"] = json!(interactive && style == "mac");
            if style == "windows" {
                page["maximize"] = json!("disabled");
            }
            assert!(apply(&mut view, page));
            let labels: &[&str] = if interactive && style == "mac" {
                &[CLOSE, MAX, SPLIT]
            } else {
                &[CLOSE, MAX]
            };
            let ids = buttons(&ui, labels);
            let mut commands = Commands::default();
            // SAFETY: All updates are read before another operation on this owned UI.
            unsafe {
                assert_eq!(eidos_ui_updates(&mut ui, &mut commands), 1);
                assert!(commands.len > 0 && !commands.data.is_null());
                let updates = std::slice::from_raw_parts(commands.data, commands.len);
                assert!(!updates.iter().any(|c| c.op == 87));
                for &id in &ids {
                    let visibility = updates.iter().find(|c| c.op == 86 && c.id == id).unwrap();
                    assert_eq!(visibility.checked != 0, !interactive);
                }
            }
            if !interactive || style == "windows" {
                assert!(!click(&mut ui, ids[1]));
            }
        }
        assert!(events.borrow().is_empty());
    }
}
