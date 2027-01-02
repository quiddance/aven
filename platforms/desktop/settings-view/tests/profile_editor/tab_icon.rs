use super::*;

fn editor(mac: bool) -> (Ui, ProfileEditor, Log, Log) {
    let mut ui = Ui::new("Tab", "space.aven.component", 350., 540.);
    let calls = Log::default();
    let events = Log::default();
    let log = calls.clone();
    let output = events.clone();
    let editor = ProfileEditor::mount_tab_icon(
        &mut ui,
        SESSION,
        move |raw| {
            if mac {
                raw.chars().take(1).collect()
            } else {
                raw.into()
            }
        },
        move |revision, preset, text| {
            let mut log = log.borrow_mut();
            log.push(format!("{revision}:{preset}:{text}"));
            (!matches!(text, "ab" | " ") && (!mac || !text.is_empty())).then_some(log.len() as u64)
        },
        move |bytes| {
            output
                .borrow_mut()
                .push(String::from_utf8(bytes.to_vec()).unwrap())
        },
    )
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, editor, calls, events)
}

fn page(style: &str, revision: u64, selected: i32, emoji: &str) -> Value {
    json!({"version":1,"session":SESSION,"revision":revision,"style":style,
        "failed":revision>1,"icons":{"selected":selected,"emoji":emoji}})
}

fn click(ui: &mut Ui, label: &str) {
    let button = id(ui, label);
    event(ui, button, 0, "", 0);
}

#[test]
fn mac_icon_grid_replaces_preedit_and_website_immediately_dismisses() {
    let (mut ui, mut view, calls, events) = editor(true);
    assert!(view.apply(
        1,
        Some(page("mac", 1, -1, "house.fill").to_string().as_bytes())
    ));
    assert!(ui.inspect().iter().any(|n| n.text == "Change Icon"));
    assert!(!ui
        .inspect()
        .iter()
        .any(|n| n.label == "Name" || n.label == "Home"));
    let tiles: Vec<_> = ui
        .inspect()
        .into_iter()
        .filter(|n| n.kind == 15)
        .map(|n| n.label)
        .collect();
    assert_eq!(tiles.len(), 18);
    let field = id(&ui, "Emoji");
    let tile = id(&ui, "💻");
    eidos::batch(|| {
        event(&mut ui, field, 1, "marked", 1);
        event(&mut ui, tile, 0, "", 0);
        event(&mut ui, field, 1, "late", 2);
        event(&mut ui, field, 3, "", 0);
    });
    assert!(events.borrow().is_empty());
    assert!(ui
        .inspect()
        .iter()
        .any(|n| n.label == "Emoji" && n.text == "💻"));
    let fresh = id(&ui, "Emoji");
    event(&mut ui, fresh, 1, "🌏x", 0);
    event(&mut ui, fresh, 1, "", 0);
    click(&mut ui, "Save");
    assert_eq!(
        calls.take(),
        ["1:-1:house.fill", "1:-1:💻", "1:-1:🌏", "1:-1:"]
    );
    assert!(events.borrow().is_empty());
    click(&mut ui, "Use Website Icon");
    event(&mut ui, tile, 0, "", 0);
    assert_eq!(events.take(), [format!("1|{SESSION}|1|website")]);
    assert!(calls.borrow().is_empty());
    assert!(!view.apply(2, Some(page("mac", 2, -1, "").to_string().as_bytes())));
}

#[test]
fn windows_stages_website_then_retries_only_the_submitted_icon() {
    for retry in [-1, -2] {
        let (mut ui, mut view, calls, events) = editor(false);
        assert!(view.apply(1, Some(page("windows", 1, -1, "📚").to_string().as_bytes())));
        click(&mut ui, "Home");
        click(&mut ui, "Use Website Icon");
        assert_eq!(calls.take(), ["1:-1:📚", "1:1:", "1:-2:"]);
        assert!(events.borrow().is_empty());
        let old = id(&ui, "Emoji");
        click(&mut ui, "Save");
        assert_eq!(events.take(), [format!("1|{SESSION}|1|save|3")]);
        assert_eq!(
            view.apply(
                2,
                Some(page("windows", 2, retry, "").to_string().as_bytes())
            ),
            retry == -2
        );
        event(&mut ui, old, 1, "stale", 0);
        if retry == -2 {
            assert!(ui
                .inspect()
                .iter()
                .any(|n| n.text == "The change was not applied. Please try again."));
            assert_eq!(calls.take(), ["2:-2:"]);
            click(&mut ui, "Cancel");
            assert_eq!(events.take(), [format!("1|{SESSION}|2|cancel")]);
        }
        assert!(events.borrow().is_empty());
        assert!(calls.borrow().is_empty());
    }
}

#[test]
fn tab_icon_save_uses_only_committed_current_ticket() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, calls, events) = editor(style == "mac");
        assert!(view.apply(1, Some(page(style, 1, -1, "").to_string().as_bytes())));
        let field = id(&ui, "Emoji");
        event(&mut ui, field, 1, "🌏", 0);
        event(&mut ui, field, 14, "", 1);
        click(&mut ui, "Save");
        event(&mut ui, field, 3, "", 0);
        assert!(events.borrow().is_empty());
        event(&mut ui, field, 14, "", 0);
        event(&mut ui, field, 3, "", 0);
        click(&mut ui, "Save");
        assert_eq!(calls.take(), ["1:-1:", "1:-1:🌏"]);
        assert_eq!(events.take(), [format!("1|{SESSION}|1|save|2")]);
    }
}

#[test]
fn tab_icon_frames_require_a_bounded_unambiguous_opening() {
    let mut extra = page("windows", 1, 0, "");
    extra["name"] = json!("Other");
    let mut missing = page("mac", 1, -1, "");
    missing["icons"] = json!({"selected":-1});
    for frame in [
        extra,
        missing,
        page("mac", 1, -1, "many"),
        page("mac", 1, 0, ""),
        page("windows", 1, 84, ""),
        page("windows", 1, -2, ""),
        page("windows", 1, 1, "a"),
        page("windows", 1, -1, "\n"),
        page("windows", 1, -1, &"x".repeat(16385)),
        page("windows", 2, 0, ""),
    ] {
        let (_ui, mut view, calls, events) = editor(frame["style"] == "mac");
        assert!(!view.apply(
            frame["revision"].as_u64().unwrap(),
            Some(frame.to_string().as_bytes())
        ));
        assert!(calls.borrow().is_empty() && events.borrow().is_empty());
    }
}

#[test]
fn windows_invalid_attempt_reports_feedback_and_correction_uses_a_fresh_ticket() {
    let (mut ui, mut view, _, events) = editor(false);
    let invalid = "Choose an icon, enter one emoji or use the website icon.";
    let failed = "The change was not applied. Please try again.";
    let shows = |ui: &Ui, message: &str| ui.inspect().iter().any(|n| n.text == message);
    assert!(view.apply(1, Some(page("windows", 1, 1, "").to_string().as_bytes())));
    click(&mut ui, "Save");
    assert_eq!(events.take(), [format!("1|{SESSION}|1|save|1")]);
    assert!(view.apply(2, Some(page("windows", 2, 1, "").to_string().as_bytes())));
    assert!(shows(&ui, failed));
    let field = id(&ui, "Emoji");
    for text in ["ab", " "] {
        event(&mut ui, field, 1, text, 0);
        assert!(!shows(&ui, failed) && !shows(&ui, invalid));
        event(&mut ui, field, 14, "", 1);
        click(&mut ui, "Save");
        event(&mut ui, field, 3, "", 0);
        assert!(!shows(&ui, invalid));
        event(&mut ui, field, 14, "", 0);
        if text == "ab" {
            click(&mut ui, "Save");
        } else {
            event(&mut ui, field, 3, "", 0);
        }
        assert!(shows(&ui, invalid));
        assert!(events.borrow().is_empty());
    }
    event(&mut ui, field, 1, "🌏", 0);
    assert!(!shows(&ui, invalid));
    click(&mut ui, "Save");
    assert_eq!(events.take(), [format!("1|{SESSION}|2|save|5")]);
}
