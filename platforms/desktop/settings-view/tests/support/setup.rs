use super::*;
use aven_settings_view::setup::SetupBlocking;

const LABELS: [&str; 2] = ["Block ads", "Block trackers"];
const ABOUT: &str = "About blocking";
const DETAIL: &str = concat!(
    "Uses Aven’s filter lists across profiles. Site exceptions are kept. ",
    "Choices save at the end of setup."
);

fn view(ui: &mut Ui, output: Rc<RefCell<Vec<String>>>) -> SetupBlocking {
    with_width(ui, output, eidos::signal(460.))
}

fn with_width(
    ui: &mut Ui,
    output: Rc<RefCell<Vec<String>>>,
    width: eidos::Signal<f32>,
) -> SetupBlocking {
    let setup = SetupBlocking::mount(ui, WINDOW, SESSION, width, move |wire| {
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

#[path = "layout.rs"]
mod layout;

#[test]
fn windows_moves_the_same_switches_at_the_measured_row_breakpoint() {
    let mut ui = Ui::new("Getting Started", "space.aven.synthetic", 740., 500.);
    let events = Rc::new(RefCell::new(Vec::new()));
    let width = eidos::signal(400.);
    let panel = width.clone();
    let mut setup = None;
    ui.column(eidos::style! {}, |ui| {
        setup = Some(with_width(ui, events.clone(), width.clone()));
    })
    .style(move || eidos::style! {width:panel.get()});
    let mut setup = setup.unwrap();
    assert!(setup.apply(
        1,
        Some(
            frame(1, "windows", [true, false], true)
                .to_string()
                .as_bytes()
        )
    ));
    let nodes = ui.inspect();
    let controls = LABELS.map(|name| node(&ui, name));
    let labels = LABELS.map(|name| nodes.iter().find(|n| n.text == name).unwrap().id);
    let mut bounds = std::collections::HashMap::new();
    for size in [400., 419., 420., 421., 419.] {
        width.set(size);
        layout::layout(&mut ui, 740., 500., &mut bounds);
        assert_eq!(LABELS.map(|name| node(&ui, name)), controls);
        for (label, control) in labels.into_iter().zip(controls) {
            let label = bounds[&label];
            let control = bounds[&control];
            if size < 420. {
                assert_eq!(label.x, control.x);
                assert_eq!(
                    label.y + label.height + 8.,
                    control.y,
                    "{size} {label:?} {control:?}"
                );
            } else {
                assert_eq!(label.y, control.y);
                assert!(label.x + label.width + 16. <= control.x);
                assert_eq!(control.x + control.width + 16., size);
            }
        }
    }
    assert!(events.borrow().is_empty());
    assert!(toggle(&mut ui, controls[1], true));
    assert_eq!(
        events.take(),
        [format!("1|{WINDOW}|{SESSION}|1|setupTrackers|1")]
    );
}

#[path = "setup_search.rs"]
mod engines;

fn engine_frame(revision: u64, style: &str, selected: usize) -> Value {
    let choices = engines::ENGINES.map(|(name, keyword)| json!({"name":name,"keyword":keyword}));
    json!({"version":1,"window":WINDOW,"session":SESSION,"revision":revision,
        "style":style,"engines":choices,"selected":selected})
}

#[test]
fn setup_search_changes_only_the_issued_draft_and_preserves_mac_disclosure() {
    for style in ["mac", "windows"] {
        let windows = style == "windows";
        let mut ui = Ui::new("Getting Started", "space.aven.synthetic", 460., 400.);
        let events = Rc::new(RefCell::new(Vec::new()));
        let output = events.clone();
        let mut view =
            aven_settings_view::setup::SetupSearch::mount(&mut ui, WINDOW, SESSION, move |wire| {
                output.borrow_mut().push(wire.to_vec())
            })
            .unwrap();
        ui.on_snapshot(|_| Ok(()));
        let detail = concat!(
            "Applies to your current profile and profiles created during onboarding. ",
            "Save and Continue saves search and blocking choices. Change them anytime in Settings."
        );
        assert!(view.apply(1, Some(engine_frame(1, style, 0).to_string().as_bytes())));
        let bing = engines::verify(&mut ui, windows, 0);
        let original = ui
            .inspect()
            .iter()
            .find(|n| n.text.starts_with("DuckDuckGo"))
            .unwrap()
            .id;
        click(&mut ui, original);
        if !windows {
            let about = node(&ui, "Where this applies");
            assert!(!shown(&ui, detail));
            click(&mut ui, about);
            assert!(shown(&ui, detail));
        }
        assert!(events.borrow().is_empty());
        click(&mut ui, bing);
        click(&mut ui, original);
        assert_eq!(
            events.take(),
            [format!("1|{WINDOW}|{SESSION}|1|setupSearch|2").into_bytes()]
        );
        batch(|| {
            assert!(view.apply(2, Some(engine_frame(2, style, 2).to_string().as_bytes())));
            click(&mut ui, original);
        });
        let current = engines::verify(&mut ui, windows, 2);
        assert_ne!(current, bing);
        assert_eq!(shown(&ui, detail), !windows);
        click(&mut ui, current);
        assert!(events.borrow().is_empty());
        assert!(!view.apply(2, Some(engine_frame(2, style, 0).to_string().as_bytes())));
        assert!(ui.inspect().iter().all(|n| n.kind != 20));
        assert!(view.apply(3, Some(engine_frame(3, style, 0).to_string().as_bytes())));
        assert!(!shown(&ui, detail));
        let retired = engines::verify(&mut ui, windows, 0);
        drop(view);
        click(&mut ui, retired);
        assert!(events.borrow().is_empty());
    }
}

#[test]
fn setup_search_rejects_invalid_catalogs_and_foreign_grants() {
    let mut ui = Ui::new("Getting Started", "space.aven.synthetic", 460., 400.);
    let mut view = aven_settings_view::setup::SetupSearch::mount(&mut ui, WINDOW, SESSION, |_| {
        panic!("unexpected selection")
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    for (index, (field, value)) in [
        ("selected", json!(5)),
        ("selected", json!(-1)),
        ("style", json!("other")),
        ("session", json!(WINDOW)),
        ("window", json!(SESSION)),
        ("version", json!(2)),
        ("revision", json!(0)),
        ("extra", json!(true)),
        ("engines", json!([])),
        ("engines", json!([["One", "one.invalid"]])),
        (
            "engines",
            json!([{"name":"One","keyword":"a"},{"name":"One","keyword":"b"}]),
        ),
        (
            "engines",
            json!([{"name":"One","keyword":"a"},{"name":"Two","keyword":"a"}]),
        ),
        ("engines", json!([{"name":"","keyword":"a"}])),
        ("engines", json!([{"name":"One","keyword":"a b"}])),
        ("engines", json!([{"name":"One","keyword":"a","other":1}])),
    ]
    .into_iter()
    .enumerate()
    {
        let revision = index as u64 * 2 + 1;
        assert!(view.apply(
            revision,
            Some(engine_frame(revision, "mac", 0).to_string().as_bytes())
        ));
        let old = engines::verify(&mut ui, false, 0);
        let mut data = engine_frame(revision + 1, "mac", 0);
        data[field] = value;
        batch(|| {
            assert!(!view.apply(revision + 1, Some(data.to_string().as_bytes())));
            click(&mut ui, old);
        });
        assert!(ui.inspect().iter().all(|n| n.kind != 20));
    }
}

#[test]
fn setup_search_attributes_the_choice_to_the_supplied_order() {
    let mut ui = Ui::new("Getting Started", "space.aven.synthetic", 460., 400.);
    let events = Rc::new(RefCell::new(Vec::new()));
    let output = events.clone();
    let mut view =
        aven_settings_view::setup::SetupSearch::mount(&mut ui, WINDOW, SESSION, move |wire| {
            output.borrow_mut().push(wire.to_vec())
        })
        .unwrap();
    ui.on_snapshot(|_| Ok(()));
    let mut owner = engine_frame(1, "windows", 1);
    owner["engines"] = json!([
        {"name":"First","keyword":"one.invalid"},
        {"name":"Second","keyword":"two.invalid"}
    ]);
    assert!(view.apply(1, Some(owner.to_string().as_bytes())));
    let id = ui
        .inspect()
        .iter()
        .find(|n| n.text == "First  ·  one.invalid")
        .unwrap()
        .id;
    click(&mut ui, id);
    assert_eq!(
        events.take(),
        [format!("1|{WINDOW}|{SESSION}|1|setupSearch|0").into_bytes()]
    );
    assert!(!view.apply(2, None));
    click(&mut ui, id);
    assert!(events.borrow().is_empty());
}
