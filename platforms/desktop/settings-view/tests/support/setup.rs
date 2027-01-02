use super::*;
use aven_settings_view::setup::SetupBlocking;

const LABELS: [&str; 2] = ["Block ads", "Block trackers"];
const ABOUT: &str = "About blocking";
const DETAIL: &str = concat!(
    "Uses Aven’s filter lists across profiles. Site exceptions are kept. ",
    "Choices save at the end of setup."
);

fn view(ui: &mut Ui, output: Rc<RefCell<Vec<String>>>) -> SetupBlocking {
    let setup = SetupBlocking::mount(ui, WINDOW, SESSION, move |wire| {
        output
            .borrow_mut()
            .push(String::from_utf8(wire.to_vec()).unwrap())
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    setup
}

fn frame(revision: u64, style: &str, values: [bool; 2], enabled: bool) -> Value {
    json!({"version":1,"window":WINDOW,"session":SESSION,"revision":revision,
        "style":style,"ads":values[0],"trackers":values[1],"enabled":enabled})
}

fn shown(ui: &Ui, text: &str) -> bool {
    ui.inspect().iter().any(|n| n.text == text)
}

#[test]
fn setup_choices_are_independent_single_use_and_scoped_to_the_draft() {
    for (style, heading) in [
        ("mac", "Built-in protection"),
        ("windows", "Choose what to block"),
    ] {
        let mut ui = Ui::new("Getting Started", "space.aven.synthetic", 460., 400.);
        let events = Rc::new(RefCell::new(Vec::new()));
        let mut setup = view(&mut ui, events.clone());
        let mut old = None;
        for (index, values) in [[true, true], [false, true], [false, false], [true, false]]
            .into_iter()
            .enumerate()
        {
            let n = index as u64 + 1;
            batch(|| {
                assert!(setup.apply(
                    n,
                    Some(frame(n, style, values, true).to_string().as_bytes())
                ));
                if let Some(stale) = old {
                    toggle(&mut ui, stale, false);
                }
            });
            let ids = named_switches(&mut ui, heading, LABELS, values, [true, true]);
            let choice = index % 2;
            old = Some(ids[1 - choice]);
            assert!(toggle(&mut ui, ids[choice], !values[choice]));
            toggle(&mut ui, ids[1 - choice], !values[1 - choice]);
            let field = ["setupAds", "setupTrackers"][choice];
            let value = u8::from(!values[choice]);
            assert_eq!(
                events.take(),
                [format!("1|{WINDOW}|{SESSION}|{n}|{field}|{value}")]
            );
        }
        assert!(!setup.apply(
            4,
            Some(frame(4, style, [false, false], true).to_string().as_bytes())
        ));
        assert!(!ui.inspect().iter().any(|n| n.kind == 11));
        assert!(events.borrow().is_empty());
    }
}

#[test]
fn mac_explanation_tracks_local_disclosure_and_retires_on_clear() {
    let mut ui = Ui::new("Getting Started", "space.aven.synthetic", 460., 400.);
    let events = Rc::new(RefCell::new(Vec::new()));
    let mut setup = view(&mut ui, events.clone());
    let show = |setup: &mut SetupBlocking, n| {
        setup.apply(
            n,
            Some(frame(n, "mac", [n == 1, true], true).to_string().as_bytes()),
        )
    };
    assert!(show(&mut setup, 1));
    for text in [
        "A quieter page.",
        "Less cross-site tracking.",
        "\u{F186}",
        "\u{F0FF}",
    ] {
        assert!(shown(&ui, text));
    }
    let old = node(&ui, ABOUT);
    assert!(!shown(&ui, DETAIL));
    click(&mut ui, old);
    assert!(shown(&ui, DETAIL));
    batch(|| {
        assert!(show(&mut setup, 2));
        click(&mut ui, old);
    });
    assert!(shown(&ui, DETAIL));
    let current = node(&ui, ABOUT);
    click(&mut ui, current);
    assert!(!shown(&ui, DETAIL));
    click(&mut ui, current);
    assert!(!setup.apply(3, None));
    assert!(show(&mut setup, 4));
    assert!(!shown(&ui, DETAIL));
    assert!(events.borrow().is_empty());
}

#[test]
fn unavailable_windows_choices_keep_values_and_explain_why() {
    let mut ui = Ui::new("Getting Started", "space.aven.synthetic", 460., 400.);
    let events = Rc::new(RefCell::new(Vec::new()));
    let mut setup = view(&mut ui, events.clone());
    let unavailable = "Content blocking is unavailable in this build.";
    for (n, enabled) in [(1, false), (2, true)] {
        assert!(setup.apply(
            n,
            Some(
                frame(n, "windows", [true, false], enabled)
                    .to_string()
                    .as_bytes()
            )
        ));
        let ids = named_switches(
            &mut ui,
            "Choose what to block",
            LABELS,
            [true, false],
            [enabled; 2],
        );
        assert_eq!(shown(&ui, unavailable), !enabled);
        assert!(shown(
            &ui,
            "These settings apply to all profiles. Your site exceptions stay in place."
        ));
        assert!(shown(&ui, "Setup leaves diagnostic preferences unchanged."));
        assert!(!shown(&ui, ABOUT));
        if !enabled {
            assert!(!toggle(&mut ui, ids[0], false));
            assert!(!toggle(&mut ui, ids[1], true));
        }
    }
    assert!(events.borrow().is_empty());
}

#[test]
fn invalid_setup_frames_retire_the_switches() {
    let mut ui = Ui::new("Getting Started", "space.aven.synthetic", 460., 400.);
    let events = Rc::new(RefCell::new(Vec::new()));
    let mut setup = view(&mut ui, events.clone());
    for (i, (key, value)) in [
        ("enabled", json!(false)),
        ("ads", Value::Null),
        ("style", json!("other")),
        ("session", json!(WINDOW)),
        ("window", json!(SESSION)),
        ("diagnostics", json!({})),
        ("revision", json!(0)),
        ("version", json!(2)),
    ]
    .into_iter()
    .enumerate()
    {
        let n = i as u64 * 2 + 1;
        let mut draft = frame(n, "mac", [true, true], true);
        assert!(setup.apply(n, Some(draft.to_string().as_bytes())));
        let old = node(&ui, LABELS[0]);
        draft["revision"] = json!(n + 1);
        draft[key] = value;
        batch(|| {
            assert!(!setup.apply(n + 1, Some(draft.to_string().as_bytes())));
            toggle(&mut ui, old, false);
        });
        assert!(!toggle(&mut ui, old, false));
        assert!(!ui.inspect().iter().any(|n| n.kind == 11));
    }
    assert!(events.borrow().is_empty());
}
