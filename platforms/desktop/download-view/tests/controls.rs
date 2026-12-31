use aven_download_view::{DownloadView, Host};
use eidos::{batch, eidos_ui_event, eidos_ui_updates, signal, Bytes, Commands, Ui};
use std::{cell::RefCell, rc::Rc};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const DATA: &str = include_str!("fixtures/download-v1.jsonl");
type Events = Rc<RefCell<Vec<(u64, u64, String)>>>;
fn id(n: u64) -> String {
    format!("AAAAAAAA-BBBB-CCCC-DDDD-{n:012}")
}
fn frame() -> &'static str {
    DATA.lines().next().unwrap()
}
fn windows() -> Host {
    Host::Windows {
        animations_enabled: signal(true),
    }
}
fn mount(host: Host) -> (Ui, DownloadView, Events) {
    let mut ui = Ui::new("Downloads", "space.aven.component", 360., 500.);
    let events = Events::default();
    let output = events.clone();
    let view = DownloadView::mount(
        &mut ui,
        host,
        WINDOW,
        |_| true,
        move |revision, life, bytes| {
            output
                .borrow_mut()
                .push((revision, life, String::from_utf8(bytes.to_vec()).unwrap()));
        },
    )
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, events)
}
fn button(ui: &Ui, name: &str) -> u32 {
    ui.inspect().iter().find(|n| n.label == name).unwrap().id
}
fn click(ui: &mut Ui, id: u32) -> i32 {
    // SAFETY: empty event borrowed during a synchronous call on the synthetic root.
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
        )
    }
}
fn updates(ui: &mut Ui) -> Vec<(u32, u32, f64)> {
    let mut commands = Commands::default();
    let mut result = vec![];
    // SAFETY: copy progress options from this owned batch before another UI call.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        for index in 0..commands.len {
            let c = &*commands.data.add(index);
            let p = c.native_extension.properties;
            if p.len == 12 {
                let bytes = std::slice::from_raw_parts(p.data, p.len);
                result.push((
                    c.id,
                    u32::from_le_bytes(bytes[..4].try_into().unwrap()),
                    f64::from_le_bytes(bytes[4..].try_into().unwrap()),
                ));
            }
        }
    }
    result
}

#[test]
fn retained_windows_progress_tracks_amount_pause_and_motion() {
    let motion = signal(true);
    let (mut ui, mut view, _) = mount(Host::Windows {
        animations_enabled: motion.clone(),
    });
    assert!(view.apply(1, 1, frame().as_bytes()));
    let first = button(&ui, "Example.txt");
    let paused = button(&ui, "Résumé.pdf");
    let initial = updates(&mut ui);
    assert_eq!(initial.len(), 2);
    assert!(initial.contains(&(first, 0, 0.25)));
    assert!(initial.contains(&(paused, 2, 0.28)));
    let next = frame().replace(&id(11), &id(12)).replace("0.25", "0.75");
    assert!(view.apply(2, 1, next.as_bytes()));
    assert_eq!(updates(&mut ui), [(first, 0, 0.75)]);
    let unknown = next
        .replace(&id(12), &id(13))
        .replace(",\"progress\":0.75", "")
        .replace("Downloading · 2 transfers", "Downloading · Size unknown");
    assert!(view.apply(3, 1, unknown.as_bytes()));
    assert_eq!(updates(&mut ui), [(first, 3, 0.)]);
    assert!(ui
        .inspect()
        .iter()
        .any(|n| n.text == "Downloading · Size unknown"));
    motion.set(false);
    assert_eq!(updates(&mut ui), [(first, 2, 0.28)]);
    motion.set(true);
    assert_eq!(updates(&mut ui), [(first, 3, 0.)]);
}

#[test]
fn exact_transfer_intents_are_single_use() {
    for (name, row, action) in [
        ("Pause Example.txt", 21, "pause"),
        ("Cancel Example.txt", 21, "cancel"),
        ("Resume Résumé.pdf", 22, "resume"),
        ("Resume Interrupted.zip", 23, "resume"),
    ] {
        let (mut ui, mut view, events) = mount(windows());
        assert!(view.apply(1, 1, frame().as_bytes()));
        let pause = button(&ui, "Pause Example.txt");
        let cancel = button(&ui, "Cancel Example.txt");
        assert!(pause < cancel);
        assert_eq!(ui.inspect().iter().filter(|n| n.kind == 15).count(), 5);
        let target = button(&ui, name);
        assert_eq!(click(&mut ui, target), 1);
        assert_eq!(click(&mut ui, target), 0);
        assert_eq!(click(&mut ui, cancel), 0);
        assert_eq!(
            *events.borrow(),
            [(1, 1, format!("1|{WINDOW}|{}|{}|{action}", id(11), id(row)))]
        );
        assert!(!view.apply(2, 1, frame().as_bytes()));
    }
}

#[cfg(target_vendor = "apple")]
#[test]
fn mac_hover_preserves_interrupted_label_and_resume_target() {
    let (mut ui, mut view, events) = mount(Host::Mac);
    let mac = DATA.lines().nth(1).unwrap();
    assert!(view.apply(1, 1, mac.as_bytes()));
    assert!(!ui.inspect().iter().any(|n| n.kind == 15));
    view.hover(1, Some(&id(31)));
    let old = button(&ui, "Pause Download");
    view.hover(1, None);
    assert_eq!(click(&mut ui, old), 0);
    view.hover(1, Some(&id(31)));
    let live = button(&ui, "Pause Download");
    assert!(ui.inspect().iter().any(|n| n.text == "required:play.fill"));
    assert_eq!(click(&mut ui, live), 1);
    assert_eq!(
        *events.borrow(),
        [(1, 1, format!("1|{WINDOW}|{}|{}|resume", id(12), id(31)))]
    );
    assert!(!view.apply(2, 1, frame().as_bytes()));
}

#[test]
fn queued_click_cannot_retarget_on_refresh_selection_clear_or_drop() {
    let (mut ui, mut view, events) = mount(windows());
    let payload = |n| frame().replace(&id(11), &id(n));
    assert!(view.apply(1, 1, frame().as_bytes()));
    let old = button(&ui, "Pause Example.txt");
    batch(|| {
        assert!(view.apply(2, 1, payload(12).as_bytes()));
        click(&mut ui, old);
    });
    assert_eq!(click(&mut ui, old), 0);
    let second = button(&ui, "Pause Example.txt");
    let progress = button(&ui, "Example.txt");
    assert!(view.apply(3, 2, payload(13).as_bytes()));
    assert_ne!(progress, button(&ui, "Example.txt"));
    assert_eq!(click(&mut ui, second), 0);
    let third = button(&ui, "Resume Résumé.pdf");
    assert!(view.apply(4, 2, b""));
    assert_eq!(click(&mut ui, third), 0);
    assert!(!view.apply(5, 2, payload(14).as_bytes()));
    assert!(view.apply(6, 3, payload(14).as_bytes()));
    let live = button(&ui, "Pause Example.txt");
    drop(view);
    assert_eq!(click(&mut ui, live), 0);
    assert!(events.borrow().is_empty());
}

#[test]
fn malformed_and_foreign_inputs_revoke_current_choices() {
    let f = frame().replace(&id(11), &id(12));
    for bad in [
        f.replace(WINDOW, &id(5)),
        f.replace(&id(21), &id(22)),
        f.replace("0.25", "null"),
        f.replace("0.25", "1.1"),
        f.replace("pause", "open"),
        f.replace("cancel", "pause"),
        f.replace("Example.txt", "\\n"),
        f.replace("\"title\":", "\"path\":\"\",\"title\":"),
        f.replace("Completed", &"x".repeat(1 << 20)),
    ] {
        let (mut ui, mut view, events) = mount(windows());
        assert!(view.apply(1, 1, frame().as_bytes()));
        let old = button(&ui, "Pause Example.txt");
        assert!(!view.apply(2, 1, bad.as_bytes()));
        assert_eq!(click(&mut ui, old), 0);
        assert!(!view.apply(2, 1, f.as_bytes()));
        assert!(events.borrow().is_empty());
    }
}

#[test]
fn missing_icon_rejects_mount() {
    let mut ui = Ui::new("Downloads", "space.aven.component", 360., 500.);
    assert!(DownloadView::mount(
        &mut ui,
        windows(),
        WINDOW,
        |name| name != "xmark",
        |_, _, _| {}
    )
    .is_none());
}

#[cfg(target_vendor = "apple")]
#[test]
fn mac_amount_becomes_unknown_then_disappears_on_completion() {
    let (mut ui, mut view, _) = mount(Host::Mac);
    let mut data: serde_json::Value = serde_json::from_str(DATA.lines().nth(1).unwrap()).unwrap();
    let row = &mut data["rows"][0];
    row["status"] = "Downloading".into();
    row["running"] = true.into();
    row["progress"] = 0.5.into();
    row["actions"][0]["action"] = "pause".into();
    assert!(view.apply(1, 1, &serde_json::to_vec(&data).unwrap()));
    let progress = button(&ui, "Interrupted.zip");
    assert_eq!(updates(&mut ui), [(progress, 0, 0.5)]);
    view.hover(1, Some(&id(31)));
    assert!(ui.inspect().iter().any(|n| n.text == "required:pause.fill"));
    data["token"] = id(13).into();
    data["rows"][0].as_object_mut().unwrap().remove("progress");
    assert!(view.apply(2, 1, &serde_json::to_vec(&data).unwrap()));
    assert_eq!(updates(&mut ui), [(progress, 1, 0.)]);
    data["token"] = id(14).into();
    let row = &mut data["rows"][0];
    row["running"] = false.into();
    row["status"] = "Document".into();
    row["actions"] = serde_json::json!([]);
    assert!(view.apply(3, 1, &serde_json::to_vec(&data).unwrap()));
    assert!(!ui
        .inspect()
        .iter()
        .any(|n| n.id == progress || n.kind == 15));
}

#[test]
fn long_progress_stream_still_rejects_stale_revisions_and_duplicate_tokens() {
    let (mut ui, mut view, events) = mount(windows());
    assert!(view.apply(1, 1, frame().as_bytes()));
    let old = button(&ui, "Pause Example.txt");
    let payload = |rev: u64| {
        format!(
            r#"{{"version":1,"window":"{WINDOW}","token":"AAAAAAAA-BBBB-CCCC-EEEE-{rev:012}","rows":[]}}"#
        )
    };
    batch(|| {
        for rev in 2..=36_001 {
            assert!(view.apply(rev, 1, payload(rev).as_bytes()));
        }
    });
    assert!(!view.apply(2, 1, payload(2).as_bytes()));
    assert!(!view.apply(36_002, 1, payload(36_001).as_bytes()));
    assert_eq!(click(&mut ui, old), 0);
    assert!(events.borrow().is_empty());
}
