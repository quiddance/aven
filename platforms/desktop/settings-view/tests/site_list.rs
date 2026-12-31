use aven_settings_view::site_list::{Platform, SiteList};
use eidos::{batch, eidos_ui_event, eidos_ui_scroll, Bytes, Ui};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const ID: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const MAC: &str = "Find a supported or custom site";
const WINDOWS: &str = "Search site transparency rules";
const LIST: &str = "Sites and custom transparency rules";

type Actions = Vec<(u64, Vec<u8>)>;

#[derive(Default)]
struct Events {
    edits: RefCell<Vec<u64>>,
    actions: RefCell<Actions>,
}
fn mount(platform: Platform) -> (Ui, SiteList, Rc<Events>) {
    let mut ui = Ui::new("Sites", "space.aven.component", 640., 480.);
    let events = Rc::new(Events::default());
    let edits = events.clone();
    let actions = events.clone();
    let view = SiteList::mount(
        &mut ui,
        SESSION,
        platform,
        move |n, text| {
            edits.edits.borrow_mut().push(n);
            text == "site"
        },
        move |n, data| actions.actions.borrow_mut().push((n, data.to_vec())),
    )
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, events)
}
fn frame(revision: u64, platform: &str) -> Value {
    json!({"version":1,"session":SESSION,"revision":revision,"platform":platform,
    "count":23,"current":true,"rows":[{"id":ID,"host":"example.test","badge":"custom"}]})
}
fn apply(view: &mut SiteList, generation: u64, data: Value) -> bool {
    view.apply(
        generation,
        data["revision"].as_u64().unwrap(),
        Some(&serde_json::to_vec(&data).unwrap()),
    )
}
fn node(ui: &Ui, title: &str) -> u32 {
    ui.inspect()
        .into_iter()
        .find(|n| n.label == title || n.text == title)
        .unwrap()
        .id
}
fn send(ui: &mut Ui, id: u32, input: Option<(&str, u8)>) {
    let (value, phase) = input.unwrap_or_default();
    // SAFETY: synchronous delivery on the owned test root with a live text buffer.
    unsafe {
        eidos_ui_event(
            ui,
            id,
            u32::from(input.is_some()),
            Bytes {
                data: value.as_ptr(),
                len: value.len(),
            },
            phase,
        );
    }
}
fn expect(events: &Events, generation: u64, revision: u64, suffix: &str) {
    assert_eq!(
        events.actions.take(),
        [(
            generation,
            format!("1|{SESSION}|{revision}|{suffix}").into_bytes()
        )]
    );
}

#[test]
fn committed_filter_revokes_all_old_targets_and_keeps_input() {
    for (platform, tag, label) in [
        (Platform::Mac, "mac", MAC),
        (Platform::Windows, "windows", WINDOWS),
    ] {
        let (mut ui, mut view, events) = mount(platform);
        assert!(apply(&mut view, 0, frame(1, tag)));
        let field = node(&ui, label);
        let old = if platform == Platform::Mac {
            node(&ui, "Edit transparency for example.test")
        } else {
            node(&ui, "example.test · Custom")
        };
        let list = node(&ui, LIST);
        send(&mut ui, field, Some(("si", 1)));
        assert!(events.edits.borrow().is_empty());
        batch(|| {
            send(&mut ui, field, Some(("site", 2)));
            send(&mut ui, old, None);
        });
        assert_eq!(events.edits.take(), [1]);
        assert!(events.actions.borrow().is_empty());
        let mut empty = frame(2, tag);
        empty["rows"] = json!([]);
        empty["current"] = json!(false);
        assert!(apply(&mut view, 1, empty));
        assert!(!apply(&mut view, 0, frame(3, tag)));
        assert_eq!(node(&ui, label), field);
        assert_eq!(node(&ui, LIST), list);
        node(&ui, "No sites found");
        assert!(ui
            .inspect()
            .iter()
            .all(|n| !n.text.starts_with("Edit Current Site")));
        let add = node(
            &ui,
            if tag == "mac" {
                "Add Site…"
            } else {
                "Add Site"
            },
        );
        send(&mut ui, add, None);
        send(&mut ui, add, None);
        expect(&events, 1, 2, "add");
        assert!(apply(&mut view, 1, frame(3, tag)));
        let current = node(
            &ui,
            if tag == "mac" {
                "Edit Current Site…"
            } else {
                "Edit Current Site"
            },
        );
        send(&mut ui, current, None);
        expect(&events, 1, 3, "current");
        send(&mut ui, field, Some(("refused", 0)));
        assert!(!apply(&mut view, 1, frame(4, tag)));
        assert!(ui.inspect().iter().all(|n| n.label != label));
    }
}

#[test]
fn windows_selects_before_edit_and_retired_buttons_cannot_retarget() {
    let (mut ui, mut view, events) = mount(Platform::Windows);
    assert!(apply(&mut view, 0, frame(1, "windows")));
    let edit = node(&ui, "Edit Selected Site");
    send(&mut ui, edit, None);
    let row = node(&ui, "example.test · Custom");
    send(&mut ui, row, None);
    expect(&events, 0, 1, &format!("select|{ID}"));
    let mut selected = frame(2, "windows");
    selected["selected"] = json!(ID);
    assert!(apply(&mut view, 0, selected));
    send(&mut ui, edit, None);
    send(&mut ui, row, None);
    assert!(events.actions.borrow().is_empty());
    let next = node(&ui, "Edit Selected Site");
    send(&mut ui, next, None);
    expect(&events, 0, 2, &format!("edit|{ID}"));
    node(&ui, "23 supported sites");
}

#[test]
fn mac_virtual_rows_are_bounded_and_activate_directly() {
    let (mut ui, mut view, events) = mount(Platform::Mac);
    let mut data = frame(1, "mac");
    data["rows"]=Value::Array((0..2000).map(|n|{
        let badge=["css","hidden","off","none"][n%4];
        json!({"id":format!("AAAAAAAA-BBBB-CCCC-DDDD-{n:012}"),"host":format!("site{n:04}.test"),"badge":badge})
    }).collect());
    assert!(apply(&mut view, 0, data));
    for text in [
        "Custom CSS",
        "Hidden elements",
        "Off",
        "23 supported sites · Zen Internet styles (MIT)",
    ] {
        node(&ui, text);
    }
    let list = node(&ui, LIST);
    let old = node(&ui, "Edit transparency for site0002.test");
    let mounted = |ui: &Ui| {
        ui.inspect()
            .into_iter()
            .filter(|n| n.label.starts_with("Edit transparency for "))
            .count()
    };
    assert!(mounted(&ui) < 32);
    // SAFETY: this test owns the live UI and list on the current thread.
    unsafe {
        assert_eq!(eidos_ui_scroll(&mut ui, list, 48000., 420., 300.), 1);
    }
    assert!(mounted(&ui) < 32);
    send(&mut ui, old, None);
    let row = node(&ui, "Edit transparency for site1000.test");
    send(&mut ui, row, None);
    expect(&events, 0, 1, "edit|AAAAAAAA-BBBB-CCCC-DDDD-000000001000");
}

#[test]
fn denial_and_invalid_rows_are_terminal() {
    for case in 0..10 {
        let (mut ui, mut view, _) = mount(Platform::Windows);
        assert!(apply(&mut view, 0, frame(1, "windows")));
        let mut bad = frame(2, "windows");
        match case {
            0 => bad["rows"][0]["badge"] = json!("css"),
            1 => bad["rows"][0]["host"] = json!("https://example.test"),
            2 => bad["selected"] = json!(SESSION),
            3 => bad["rows"] = json!([bad["rows"][0], bad["rows"][0]]),
            4 => bad["platform"] = json!("mac"),
            5 => bad["selected"] = Value::Null,
            6 => bad["rows"][0]["extra"] = json!(true),
            7 => bad["session"] = json!(ID),
            9 => bad["rows"][0] = json!([ID, "example.test", "none"]),
            _ => {}
        }
        if case == 8 {
            assert!(!view.apply(0, 2, None));
        } else {
            assert!(!apply(&mut view, 0, bad));
        }
        assert!(!apply(&mut view, 0, frame(3, "windows")));
        assert!(ui
            .inspect()
            .iter()
            .all(|n| n.label != WINDOWS && n.label != LIST));
    }
}

#[test]
fn older_denial_preserves_current_actions_but_current_denial_always_retires() {
    let (mut ui, mut view, events) = mount(Platform::Mac);
    assert!(apply(&mut view, 0, frame(1, "mac")));
    let field = node(&ui, MAC);
    send(&mut ui, field, Some(("site", 0)));
    assert!(apply(&mut view, 1, frame(2, "mac")));
    let row = node(&ui, "Edit transparency for example.test");
    assert!(!view.apply(0, 3, None));
    send(&mut ui, row, None);
    expect(&events, 1, 2, &format!("edit|{ID}"));
    assert!(apply(&mut view, 1, frame(3, "mac")));
    assert!(!view.apply(1, 1, None));
    assert!(!apply(&mut view, 1, frame(4, "mac")));
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.label != MAC && n.label != LIST));
}
