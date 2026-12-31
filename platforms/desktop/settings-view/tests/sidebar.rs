#[path = "support/menus.rs"]
pub mod menus;
#[path = "support/reveal.rs"]
mod reveal;
#[path = "support/startup.rs"]
pub mod startup;

use aven_settings_view::sidebar::SidebarSettings;
use eidos::{style, Ui};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const POSITION: &str = "Sidebar position";
const URL: &str = "Show full URL in the address bar";
type Events = Rc<RefCell<Vec<String>>>;

fn mount() -> (Ui, SidebarSettings, Events) {
    let mut ui = Ui::new("Settings", "space.aven.component", 480., 300.);
    let events = Events::default();
    let output = events.clone();
    let mut group = None;
    ui.scroll(style! {height:120}, |ui| {
        group = SidebarSettings::mount(ui, WINDOW, SESSION, move |bytes| {
            output
                .borrow_mut()
                .push(String::from_utf8(bytes.to_vec()).unwrap())
        });
    });
    ui.on_snapshot(|_| Ok(()));
    (ui, group.unwrap(), events)
}

fn frame(revision: u64) -> Value {
    json!({"version":1,"window":WINDOW,"session":SESSION,"revision":revision,"position":"left","fullURL":false})
}

fn id(ui: &Ui, label: &str) -> Option<u32> {
    ui.inspect()
        .iter()
        .find(|node| node.label == label)
        .map(|node| node.id)
}

#[test]
fn available_controls_determine_heading_and_one_shot_reveal() {
    let (mut ui, mut group, events) = mount();
    for (revision, heading, missing) in [
        (1, "Sidebar and address bar", ""),
        (2, "Sidebar", "fullURL"),
        (3, "Address bar", "position"),
    ] {
        let mut f = frame(revision);
        f.as_object_mut().unwrap().remove(missing);
        assert!(group.apply(revision, Some(f.to_string().as_bytes())));
        let target = reveal::target(&ui, heading);
        for (label, present) in [
            (POSITION, missing != "position"),
            (URL, missing != "fullURL"),
        ] {
            assert_eq!(id(&ui, label).is_some(), present);
            assert_eq!(ui.inspect().iter().any(|n| n.text == label), present);
        }
        assert!(!group.reveal(revision - 1));
        assert!(group.reveal(revision));
        assert!(!group.reveal(revision));
        assert_eq!(reveal::requests(&mut ui), [target]);
    }
    assert!(events.borrow().is_empty());
}

#[test]
fn position_and_address_share_one_scoped_change() {
    let (mut ui, mut group, events) = mount();
    for (revision, suffix) in [
        (1, "position|right"),
        (2, "position|left"),
        (3, "fullURL|1"),
        (4, "fullURL|0"),
    ] {
        let mut f = frame(revision);
        if revision == 2 {
            f["position"] = json!("right");
        }
        f["fullURL"] = json!(revision == 4);
        assert!(group.apply(revision, Some(f.to_string().as_bytes())));
        let menu = id(&ui, POSITION).unwrap();
        let toggle = id(&ui, URL).unwrap();
        assert!(events.borrow().is_empty());
        if revision <= 2 {
            eidos::batch(|| {
                assert!(menus::pick(&mut ui, menu, u32::from(revision == 1)));
                assert!(!group.reveal(revision));
            });
            assert!(!startup::toggle(&mut ui, toggle, true));
        } else {
            assert!(startup::toggle(&mut ui, toggle, revision == 4));
            assert!(events.borrow().is_empty());
            assert!(startup::toggle(&mut ui, toggle, revision == 3));
            menus::pick(&mut ui, menu, 1);
        }
        assert!(!group.reveal(revision));
        assert_eq!(
            events.take(),
            [format!("1|{WINDOW}|{SESSION}|{revision}|{suffix}")]
        );
    }
}

#[test]
fn invalid_and_superseded_frames_revoke_both_controls() {
    for (key, value) in [
        ("window", json!(SESSION)),
        ("session", json!(WINDOW)),
        ("revision", json!(1)),
        ("version", json!(2)),
        ("fullURL", Value::Null),
        ("position", Value::Null),
        ("fullURL", json!(1)),
        ("position", json!("Left")),
        ("extra", json!(false)),
    ] {
        let (mut ui, mut group, events) = mount();
        assert!(group.apply(1, Some(frame(1).to_string().as_bytes())));
        let menu = id(&ui, POSITION).unwrap();
        let toggle = id(&ui, URL).unwrap();
        let mut f = frame(2);
        f[key] = value;
        assert!(!group.apply(2, Some(f.to_string().as_bytes())));
        assert!(!group.reveal(1));
        assert!(id(&ui, POSITION).is_none() && id(&ui, URL).is_none());
        assert!(!group.apply(2, Some(frame(2).to_string().as_bytes())));
        assert!(group.apply(3, Some(frame(3).to_string().as_bytes())));
        menus::pick(&mut ui, menu, 1);
        startup::toggle(&mut ui, toggle, true);
        assert!(!group.apply(4, None));
        assert!(!group.reveal(3));
        assert!(events.borrow().is_empty());
    }
    let (_, mut group, _) = mount();
    let blank = json!({"window":WINDOW,"session":SESSION,"version":1,"revision":1});
    assert!(!group.apply(1, Some(blank.to_string().as_bytes())));
}
