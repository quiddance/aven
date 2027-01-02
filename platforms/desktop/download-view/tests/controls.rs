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
    mount_rows(host, false)
}
fn mount_rows(host: Host, recent: bool) -> (Ui, DownloadView, Events) {
    let mut ui = Ui::new("Downloads", "space.aven.component", 360., 500.);
    let events = Events::default();
    let output = events.clone();
    let emit = move |revision, life, bytes: &[u8]| {
        output
            .borrow_mut()
            .push((revision, life, String::from_utf8(bytes.to_vec()).unwrap()));
    };
    let view = if recent {
        DownloadView::mount_recent(&mut ui, host, WINDOW, |_| true, emit)
    } else {
        DownloadView::mount(&mut ui, host, WINDOW, |_| true, emit)
    }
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

fn recent_payload(token: u64, count: u64) -> Vec<u8> {
    let rows: Vec<_> = (0..count)
        .map(|n| {
            serde_json::json!({
                "id":id(50+n), "title":format!("Row {n}"), "status":"Running", "running":true,
                "actions":[{"action":"pause","label":"Pause","name":format!("Pause {n}")}]
            })
        })
        .collect();
    serde_json::to_vec(&serde_json::json!({
        "version":1,"window":WINDOW,"token":id(token),"rows":rows
    }))
    .unwrap()
}

#[test]
fn recent_empty_message_requires_a_valid_current_empty_frame() {
    let empty = |ui: &Ui| ui.inspect().iter().any(|n| n.text == "No recent downloads");
    let (ui, mut view, _) = mount_rows(windows(), true);
    assert!(!empty(&ui));
    assert!(view.apply(1, 1, &recent_payload(11, 0)));
    assert!(empty(&ui));
    assert!(!view.apply(2, 1, b"{}"));
    assert!(!empty(&ui));
    assert!(view.apply(3, 1, &recent_payload(12, 0)));
    assert!(view.apply(4, 1, b""));
    assert!(!empty(&ui));
    assert!(!view.apply(5, 1, &recent_payload(13, 0)));
    assert!(!empty(&ui));
    assert!(view.apply(6, 2, &recent_payload(14, 0)));
    assert!(empty(&ui));
    drop(view);
    assert!(!empty(&ui));
    let (ui, mut regular, _) = mount(windows());
    assert!(regular.apply(1, 1, &recent_payload(11, 0)));
    assert!(!empty(&ui));
}

#[test]
fn recent_limits_reject_the_entire_frame_and_revoke_previous_choices() {
    for (host, limit) in [
        (windows(), 12),
        #[cfg(target_vendor = "apple")]
        (Host::Mac, 5),
    ] {
        let (mut ui, mut view, events) = mount_rows(host.clone(), true);
        assert!(view.apply(1, 1, &recent_payload(11, limit)));
        view.hover(1, Some(&id(50)));
        let old = button(&ui, "Pause 0");
        assert_eq!(
            ui.inspect()
                .iter()
                .filter(|n| n.text.starts_with("Row "))
                .count(),
            limit as usize
        );
        let excess = recent_payload(12, limit + 1);
        assert!(!view.apply(2, 1, &excess));
        assert!(!ui.inspect().iter().any(|n| n.text == "No recent downloads"
            || n.text.starts_with("Row ")
            || n.kind == 15));
        assert_eq!(click(&mut ui, old), 0);
        assert!(events.borrow().is_empty());
        let (_, mut regular, _) = mount(host);
        assert!(regular.apply(1, 1, &excess));
    }
}

#[test]
fn recent_windows_preserves_progress_and_single_use_scoped_actions() {
    let (mut ui, mut view, events) = mount_rows(windows(), true);
    assert!(view.apply(1, 2, &recent_payload(10, 0)));
    assert!(view.apply(2, 2, frame().as_bytes()));
    assert!(!ui.inspect().iter().any(|n| n.text == "No recent downloads"));
    let measured = button(&ui, "Example.txt");
    let paused = button(&ui, "Résumé.pdf");
    let initial = updates(&mut ui);
    assert!(initial.contains(&(measured, 0, 0.25)));
    assert!(initial.contains(&(paused, 2, 0.28)));
    let cancel = button(&ui, "Cancel Example.txt");
    assert_eq!(click(&mut ui, cancel), 1);
    assert_eq!(click(&mut ui, cancel), 0);
    assert_eq!(
        *events.borrow(),
        [(2, 2, format!("1|{WINDOW}|{}|{}|cancel", id(11), id(21)))]
    );
}

#[cfg(target_vendor = "apple")]
#[test]
fn recent_mac_playback_requires_current_hover() {
    let (mut ui, mut view, events) = mount_rows(Host::Mac, true);
    assert!(view.apply(1, 2, DATA.lines().nth(1).unwrap().as_bytes()));
    view.hover(1, Some(&id(31)));
    assert!(!ui.inspect().iter().any(|n| n.kind == 15));
    view.hover(2, Some(&id(31)));
    let resume = button(&ui, "Pause Download");
    assert_eq!(click(&mut ui, resume), 1);
    assert_eq!(
        *events.borrow(),
        [(1, 2, format!("1|{WINDOW}|{}|{}|resume", id(12), id(31)))]
    );
}

#[path = "../../settings-view/tests/support/menu_model.rs"]
mod menu_model;
#[path = "../../settings-view/tests/support/native_menu.rs"]
mod native_menu;
#[path = "../../settings-view/tests/support/owned.rs"]
mod owned;

fn library_frame(token: u64, count: u64) -> serde_json::Value {
    let mut frame: serde_json::Value =
        serde_json::from_slice(&recent_payload(token, count)).unwrap();
    for row in frame["rows"].as_array_mut().unwrap() {
        row["menu"] = serde_json::json!([
            {"action":"open","label":"Open","enabled":false},
            {"action":"copyFile","label":"Copy","enabled":true},
            {"action":"pause","label":"Pause","enabled":true},
            {"action":"remove","label":"Hide from Aven","enabled":true}
        ]);
    }
    frame
}

#[test]
fn shared_library_menu_preserves_rows_and_expires_native_presentations() {
    for host in [
        windows(),
        #[cfg(target_vendor = "apple")]
        Host::Mac,
    ] {
        let (mut ui, mut view, events) = mount(host);
        assert!(view.apply(1, 1, library_frame(11, 1).to_string().as_bytes()));
        let actions = button(&ui, "Actions for Row 0");
        let row = ui
            .inspect()
            .iter()
            .find(|n| n.id == actions)
            .unwrap()
            .parent
            .unwrap();
        menu_model::assert_menu(
            &mut ui,
            &[
                (1, 0, "Open"),
                (2, 1, "Copy"),
                (3, 1, "Pause"),
                (0, 0, ""),
                (4, 1, "Hide from Aven"),
            ],
        );
        let disabled = native_menu::open_button(&mut ui, row, 6);
        native_menu::invoke(&mut ui, &disabled, 1);
        assert!(events.borrow().is_empty());
        let stale = native_menu::open_button(&mut ui, actions, 0);
        assert!(view.apply(2, 1, library_frame(12, 1).to_string().as_bytes()));
        assert_eq!(actions, button(&ui, "Actions for Row 0"));
        native_menu::invoke(&mut ui, &stale, 2);
        assert!(events.borrow().is_empty());
        view.hover(1, Some(&id(50)));
        let pause = button(&ui, "Pause 0");
        let current = native_menu::open_button(&mut ui, row, 6);
        assert_eq!(stale[..8], current[..8]);
        native_menu::invoke(&mut ui, &current, 2);
        native_menu::invoke(&mut ui, &current, 2);
        click(&mut ui, pause);
        assert_eq!(
            events.take(),
            [(
                2,
                1,
                format!("1|{WINDOW}|{}|{}|menu.copyFile", id(12), id(50))
            )]
        );
        assert!(view.apply(3, 1, library_frame(13, 1).to_string().as_bytes()));
        let pending = native_menu::open_button(&mut ui, actions, 0);
        let pause = button(&ui, "Pause 0");
        batch(|| {
            assert_eq!(click(&mut ui, pause), 1);
            native_menu::invoke(&mut ui, &pending, 3);
        });
        assert_eq!(
            events.take(),
            [(3, 1, format!("1|{WINDOW}|{}|{}|pause", id(13), id(50)))]
        );
        assert!(view.apply(4, 1, library_frame(14, 1).to_string().as_bytes()));
        let pending = native_menu::open_button(&mut ui, actions, 0);
        assert!(view.apply(5, 1, &recent_payload(15, 1)));
        native_menu::invoke(&mut ui, &pending, 2);
        assert_eq!(click(&mut ui, actions), 0);
        assert!(events.borrow().is_empty());
    }
}

#[test]
fn library_menu_requires_strict_grants_and_reserved_slots() {
    use serde_json::json;
    let (mut ui, mut view, events) = mount(windows());
    assert!(view.apply(1, 1, library_frame(11, 16).to_string().as_bytes()));
    let actions = button(&ui, "Actions for Row 0");
    let stale = native_menu::open_button(&mut ui, actions, 0);
    assert!(!view.apply(2, 1, library_frame(12, 17).to_string().as_bytes()));
    native_menu::invoke(&mut ui, &stale, 2);
    assert!(events.borrow().is_empty());
    assert!(view.apply(3, 1, &recent_payload(13, 40)));
    let choice = json!({"action":"open","label":"Open","enabled":true});
    for (index, invalid) in [
        json!(null),
        json!([]),
        json!([choice, choice]),
        json!([["open", "Open", true]]),
        json!([{"action":"bogus","label":"Open","enabled":true}]),
        json!([{"action":"remove","label":"Hide","enabled":1}]),
        json!([{"action":"open","label":"Open","enabled":true,"extra":1}]),
        json!([{"action":"open","label":" ","enabled":true}]),
        json!([{"action":"open","label":"a\u{2028}b","enabled":true}]),
        json!([{"action":"open","label":"é".repeat(129),"enabled":true}]),
    ]
    .into_iter()
    .enumerate()
    {
        let mut payload = library_frame(14, 1);
        payload["rows"][0]["menu"] = invalid;
        assert!(!view.apply(index as u64 + 4, 1, payload.to_string().as_bytes()));
    }
    let (_, mut recent, _) = mount_rows(windows(), true);
    assert!(!recent.apply(1, 1, library_frame(11, 1).to_string().as_bytes()));
    let mut missing = DownloadView::mount(
        &mut ui,
        windows(),
        WINDOW,
        |key| key != "ellipsis",
        |_, _, _| {},
    )
    .unwrap();
    assert!(missing.apply(1, 1, frame().as_bytes()));
    assert!(!missing.apply(2, 1, library_frame(12, 1).to_string().as_bytes()));
}

fn reveal_frame(token: u64, compact: bool) -> serde_json::Value {
    let mut frame = library_frame(token, 1);
    let row = &mut frame["rows"][0];
    row["running"] = false.into();
    row["status"] = "Completed".into();
    let location = if compact { "Finder" } else { "File Explorer" };
    row["actions"] = serde_json::json!([{
        "action":"reveal","label":format!("Show in {location}"),"name":format!("Show Row 0 in {location}")
    }]);
    if compact {
        row.as_object_mut().unwrap().remove("menu");
    } else {
        row["menu"][2] =
            serde_json::json!({"action":"reveal","label":"Show in File Explorer","enabled":true});
    }
    frame
}

#[test]
fn windows_library_reveal_shares_menu_authority_and_renews_only_the_shortcut() {
    let (mut ui, mut view, events) = mount(windows());
    assert!(view.apply(1, 1, reveal_frame(11, false).to_string().as_bytes()));
    let more = button(&ui, "Actions for Row 0");
    let old = button(&ui, "Show Row 0 in File Explorer");
    assert!(ui.inspect().iter().any(|n| n.text == "\u{E838}"));
    assert!(view.apply(2, 1, reveal_frame(12, false).to_string().as_bytes()));
    assert_eq!(more, button(&ui, "Actions for Row 0"));
    assert_eq!(click(&mut ui, old), 0);
    let pending = native_menu::open_button(&mut ui, more, 0);
    let direct = button(&ui, "Show Row 0 in File Explorer");
    assert_eq!(click(&mut ui, direct), 1);
    native_menu::invoke(&mut ui, &pending, 3);
    assert_eq!(
        events.take(),
        [(2, 1, format!("1|{WINDOW}|{}|{}|reveal", id(12), id(50)))]
    );
}

#[cfg(target_vendor = "apple")]
#[test]
fn mac_reveal_requires_current_compact_hover() {
    let (mut ui, mut view, events) = mount_rows(Host::Mac, true);
    let frame = reveal_frame(11, true).to_string();
    assert!(view.apply(1, 1, frame.as_bytes()));
    let name = "Show Row 0 in Finder";
    assert!(!ui.inspect().iter().any(|n| n.label == name));
    view.hover(1, Some(&id(50)));
    let old = button(&ui, name);
    batch(|| {
        view.hover(1, None);
        click(&mut ui, old);
    });
    assert!(events.borrow().is_empty());
    assert_eq!(click(&mut ui, old), 0);
    view.hover(1, Some(&id(50)));
    let current = button(&ui, name);
    assert_eq!(click(&mut ui, current), 1);
    assert_eq!(
        events.take(),
        [(1, 1, format!("1|{WINDOW}|{}|{}|reveal", id(11), id(50)))]
    );
    let (_, mut regular, _) = mount(Host::Mac);
    assert!(!regular.apply(1, 1, frame.as_bytes()));
    assert!(!regular.apply(2, 1, reveal_frame(12, false).to_string().as_bytes()));
}

#[test]
fn direct_library_actions_reject_mismatches_but_allow_disabled_menu_only() {
    let (_, mut regular, _) = mount(windows());
    let compact = reveal_frame(11, true).to_string();
    assert!(!regular.apply(1, 1, compact.as_bytes()));
    let (_, mut recent, _) = mount_rows(windows(), true);
    assert!(!recent.apply(1, 1, compact.as_bytes()));
    let mut grant = reveal_frame(12, false);
    grant["rows"][0]["menu"][2]["enabled"] = false.into();
    assert!(!regular.apply(2, 1, grant.to_string().as_bytes()));
    grant["rows"][0]["actions"] = serde_json::json!([]);
    assert!(regular.apply(3, 1, grant.to_string().as_bytes()));
    let mut multiple = reveal_frame(13, false);
    let row = &mut multiple["rows"][0];
    row["menu"]
        .as_array_mut()
        .unwrap()
        .push(serde_json::json!({"action":"resume","label":"Resume","enabled":true}));
    row["actions"]
        .as_array_mut()
        .unwrap()
        .push(serde_json::json!({"action":"resume","label":"Resume","name":"Resume Row 0"}));
    assert!(!regular.apply(4, 1, multiple.to_string().as_bytes()));
    for (index, action) in ["pause", "resume", "cancel"].into_iter().enumerate() {
        let mut invalid = reveal_frame(13, false);
        invalid["rows"][0]["actions"][0]["action"] = action.into();
        if action == "cancel" {
            invalid["rows"][0]["menu"][2]["action"] = action.into();
        }
        assert!(!regular.apply(index as u64 + 5, 1, invalid.to_string().as_bytes()));
    }
}

#[test]
fn missing_magnifyingglass_only_rejects_frames_requiring_it() {
    for host in [
        windows(),
        #[cfg(target_vendor = "apple")]
        Host::Mac,
    ] {
        let mut ui = Ui::new("Downloads", "space.aven.component", 360., 400.);
        let compact = !matches!(host, Host::Windows { .. });
        let available = |key: &str| key != "magnifyingglass";
        let mut view = if compact {
            DownloadView::mount_recent(&mut ui, host, WINDOW, available, |_, _, _| {})
        } else {
            DownloadView::mount(&mut ui, host, WINDOW, available, |_, _, _| {})
        }
        .unwrap();
        assert!(view.apply(1, 1, &recent_payload(11, 1)));
        assert!(!view.apply(2, 1, reveal_frame(12, compact).to_string().as_bytes()));
    }
}

fn open_frame(token: u64, mac: bool) -> serde_json::Value {
    let mut frame = reveal_frame(token, true);
    let row = &mut frame["rows"][0];
    if mac {
        row["openName"] = "Row 0, Completed".into();
    } else {
        row["openName"] = "Open Row 0".into();
        row["actions"] = serde_json::json!([]);
    }
    frame
}

#[test]
fn compact_open_owns_title_and_status_and_expires_with_the_grant() {
    for host in [
        windows(),
        #[cfg(target_vendor = "apple")]
        Host::Mac,
    ] {
        let mac = !matches!(host, Host::Windows { .. });
        let label = if mac {
            "Row 0, Completed"
        } else {
            "Open Row 0"
        };
        let (mut ui, mut view, events) = mount_rows(host, true);
        let payload = |n| open_frame(n, mac).to_string();
        assert!(view.apply(1, 1, payload(11).as_bytes()));
        let old = button(&ui, label);
        let nodes = ui.inspect();
        for text in ["Row 0", "Completed"] {
            let matches: Vec<_> = nodes.iter().filter(|n| n.text == text).collect();
            assert_eq!(matches.len(), 1);
            let column = nodes
                .iter()
                .find(|n| Some(n.id) == matches[0].parent)
                .unwrap();
            assert_eq!(column.parent, Some(old));
        }
        batch(|| {
            assert!(view.apply(2, 1, payload(12).as_bytes()));
            click(&mut ui, old);
        });
        assert_eq!(click(&mut ui, old), 0);
        let open = button(&ui, label);
        view.hover(1, Some(&id(50)));
        assert_eq!(open, button(&ui, label));
        assert_eq!(click(&mut ui, open), 1);
        click(&mut ui, open);
        if mac {
            let reveal = button(&ui, "Show Row 0 in Finder");
            click(&mut ui, reveal);
        }
        assert_eq!(
            events.take(),
            [(2, 1, format!("1|{WINDOW}|{}|{}|open", id(12), id(50)))]
        );
        assert!(view.apply(3, 1, payload(13).as_bytes()));
        let pending = button(&ui, label);
        assert!(view.apply(4, 1, b""));
        assert_eq!(click(&mut ui, pending), 0);
        assert!(events.borrow().is_empty());
    }
}

#[cfg(target_vendor = "apple")]
#[test]
fn mac_reveal_consumes_open_and_withdrawal_restores_plain_content() {
    let (mut ui, mut view, events) = mount_rows(Host::Mac, true);
    assert!(view.apply(1, 1, open_frame(11, true).to_string().as_bytes()));
    view.hover(1, Some(&id(50)));
    let open = button(&ui, "Row 0, Completed");
    let show = button(&ui, "Show Row 0 in Finder");
    assert_eq!(click(&mut ui, show), 1);
    click(&mut ui, open);
    assert_eq!(
        events.take(),
        [(1, 1, format!("1|{WINDOW}|{}|{}|reveal", id(11), id(50)))]
    );
    assert!(view.apply(2, 1, reveal_frame(12, true).to_string().as_bytes()));
    assert!(ui.inspect().iter().any(|n| n.text == "Row 0"));
    assert_eq!(click(&mut ui, open), 0);
    assert!(events.borrow().is_empty());
}

#[test]
fn malformed_or_incompatible_compact_open_revokes_previous_target() {
    use serde_json::json;
    for host in [
        windows(),
        #[cfg(target_vendor = "apple")]
        Host::Mac,
    ] {
        let mac = !matches!(host, Host::Windows { .. });
        let good = open_frame(11, mac).to_string();
        let (_, mut regular, _) = mount(host.clone());
        assert!(!regular.apply(1, 1, good.as_bytes()));
        for (field, bad) in [
            ("openName", json!(null)),
            ("openName", json!(false)),
            ("openName", json!(" ")),
            ("openName", json!("Open other")),
            (
                "openName",
                open_frame(12, !mac)["rows"][0]["openName"].clone(),
            ),
            ("running", json!(true)),
            ("progress", json!(0.4)),
            (
                "menu",
                json!([{"action":"open","label":"Open","enabled":true}]),
            ),
            (
                "actions",
                json!([{"action":"resume","label":"Resume","name":"Resume Row 0"}]),
            ),
        ] {
            let (mut ui, mut view, events) = mount_rows(host.clone(), true);
            assert!(view.apply(1, 1, good.as_bytes()));
            let old = button(
                &ui,
                if mac {
                    "Row 0, Completed"
                } else {
                    "Open Row 0"
                },
            );
            let mut frame = open_frame(12, mac);
            frame["rows"][0][field] = bad;
            assert!(!view.apply(2, 1, frame.to_string().as_bytes()));
            assert_eq!(click(&mut ui, old), 0);
            assert!(events.borrow().is_empty());
        }
    }
}

#[test]
fn compact_open_tooltip_follows_the_windows_name_only() {
    for host in [
        windows(),
        #[cfg(target_vendor = "apple")]
        Host::Mac,
    ] {
        let mac = !matches!(host, Host::Windows { .. });
        let (mut ui, mut view, _) = mount_rows(host, true);
        for (revision, title) in [(1, "First"), (2, "Second")] {
            let data = open_frame(10 + revision, mac)
                .to_string()
                .replace("Row 0", title);
            assert!(view.apply(revision, 1, data.as_bytes()));
            let name = if mac {
                format!("{title}, Completed")
            } else {
                format!("Open {title}")
            };
            let open = button(&ui, &name);
            let mut commands = Commands::default();
            // SAFETY: inspect only this synthetic UI's current command batch.
            unsafe {
                assert_eq!(eidos_ui_updates(&mut ui, &mut commands), 1);
                let mut tooltip = None;
                for index in 0..commands.len {
                    let cmd = &*commands.data.add(index);
                    assert!(!matches!(cmd.op, 13 | 30));
                    if cmd.op == 33 && cmd.id == open {
                        assert!(tooltip.is_none() && cmd.text.len > 0 && !cmd.text.data.is_null());
                        tooltip = Some(std::slice::from_raw_parts(cmd.text.data, cmd.text.len));
                    }
                }
                assert_eq!(tooltip, (!mac).then_some(name.as_bytes()));
            }
        }
    }
}

fn aged_frame(token: u64, mac: bool) -> serde_json::Value {
    let mut frame = open_frame(token, mac);
    frame["rows"][0]["age"] = "Just now".into();
    frame["rows"][0]["site"] = "example.test".into();
    frame
}

#[test]
fn compact_age_replaces_only_visible_status_and_preserves_scoped_actions() {
    for host in [
        windows(),
        #[cfg(target_vendor = "apple")]
        Host::Mac,
    ] {
        let mac = !matches!(host, Host::Windows { .. });
        let (mut ui, mut view, events) = mount_rows(host, true);
        let name = if mac {
            "Row 0, Completed"
        } else {
            "Open Row 0"
        };
        assert!(view.apply(1, 1, aged_frame(11, mac).to_string().as_bytes()));
        let old = button(&ui, name);
        assert!(ui
            .inspect()
            .iter()
            .any(|n| n.text == "Just now · example.test"));
        assert!(!ui.inspect().iter().any(|n| n.text == "Completed"));
        let mut next = aged_frame(12, mac);
        next["rows"][0].as_object_mut().unwrap().remove("site");
        next["rows"][0]["age"] = "1 minute ago".into();
        assert!(view.apply(2, 1, next.to_string().as_bytes()));
        assert!(ui.inspect().iter().any(|n| n.text == "1 minute ago"));
        assert!(!ui.inspect().iter().any(|n| n.text.contains("example.test")));
        assert_eq!(click(&mut ui, old), 0);
        let open = button(&ui, name);
        if mac {
            view.hover(1, Some(&id(50)));
            let reveal = button(&ui, "Show Row 0 in Finder");
            assert_eq!(click(&mut ui, reveal), 1);
            click(&mut ui, open);
        } else {
            assert_eq!(click(&mut ui, open), 1);
        }
        let verb = if mac { "reveal" } else { "open" };
        assert_eq!(
            events.take(),
            [(2, 1, format!("1|{WINDOW}|{}|{}|{verb}", id(12), id(50)))]
        );
        assert!(view.apply(3, 1, open_frame(13, mac).to_string().as_bytes()));
        assert!(ui.inspect().iter().any(|n| n.text == "Completed"));
        assert!(view.apply(4, 1, b""));
        assert!(!ui.inspect().iter().any(|n| n.text == "Row 0"));
    }
}

#[test]
fn compact_age_never_grants_open_and_clears_sensitive_labels_on_rejection() {
    use serde_json::json;
    let mut frame = aged_frame(11, false);
    frame["rows"][0].as_object_mut().unwrap().remove("openName");
    let (_, mut regular, _) = mount(windows());
    assert!(!regular.apply(1, 1, frame.to_string().as_bytes()));
    let mut bad = vec![
        ("age", json!(null)),
        ("age", json!(123)),
        ("age", json!("  ")),
        ("age", json!("a\nb")),
        ("age", json!("a\u{2028}b")),
        ("age", json!("é".repeat(129))),
        ("site", json!(null)),
        ("site", json!(false)),
        ("site", json!("")),
        ("site", json!(format!("{}.test", "a".repeat(64)))),
        ("site", json!(format!("{}test", "abc.".repeat(63)))),
        ("running", json!(true)),
        ("progress", json!(0.5)),
        (
            "actions",
            json!([{"action":"resume","label":"Resume","name":"Resume Row 0"}]),
        ),
        (
            "menu",
            json!([{"action":"open","label":"Open","enabled":true}]),
        ),
    ];
    for site in [
        "https://example.test",
        "user@example.test",
        "example.test:23",
        "example.test/path",
        "example.test?key",
        "example.test#part",
        "local",
        "a..test",
        "-a.test",
        "a-.test",
        "a.test.",
        "a.123",
        "127.0.0.1",
        "a_b.test",
        "é.test",
        "a.test\n",
    ] {
        bad.push(("site", json!(site)));
    }
    for (key, value) in bad {
        let (ui, mut view, events) = mount_rows(windows(), true);
        assert!(view.apply(1, 1, frame.to_string().as_bytes()));
        assert!(ui
            .inspect()
            .iter()
            .any(|n| n.text == "Just now · example.test"));
        assert!(!ui.inspect().iter().any(|n| n.kind == 15));
        let mut next = frame.clone();
        next["token"] = id(12).into();
        next["rows"][0][key] = value;
        assert!(!view.apply(2, 1, next.to_string().as_bytes()));
        assert!(!ui.inspect().iter().any(|n| n.text.contains("example.test")));
        assert!(events.borrow().is_empty());
    }
    let (_, mut view, _) = mount_rows(windows(), true);
    frame["rows"][0].as_object_mut().unwrap().remove("age");
    assert!(!view.apply(1, 1, frame.to_string().as_bytes()));
}

#[path = "support/filter.rs"]
mod filter;
