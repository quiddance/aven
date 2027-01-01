use aven_settings_view::confirmation::ProfileRemoval;
use eidos::{batch, eidos_ui_event, eidos_ui_updates, Bytes, Commands, Ui};
use serde_json::json;
use std::{cell::RefCell, rc::Rc};

const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const TITLE: &str = "Remove this profile from Aven?";
type Events = Rc<RefCell<Vec<String>>>;

fn ui() -> Ui {
    let mut ui = Ui::new("Settings", "space.aven.component", 880., 720.);
    ui.on_snapshot(|_| Ok(()));
    ui
}

fn mount(ui: &mut Ui, style: &str, name: &str, events: &Events) -> ProfileRemoval {
    let data = json!({"version":1,"session":SESSION,"style":style,"name":name});
    let events = events.clone();
    ProfileRemoval::mount(ui, SESSION, data.to_string().as_bytes(), move |bytes| {
        events
            .borrow_mut()
            .push(String::from_utf8(bytes.to_vec()).unwrap());
    })
    .unwrap()
}

fn button(ui: &Ui, name: &str) -> u32 {
    ui.inspect()
        .iter()
        .find(|n| n.kind == 3 && n.text == name)
        .unwrap()
        .id
}

fn presentation(ui: &mut Ui) -> [u32; 3] {
    let cancel = button(ui, "Cancel");
    let remove = button(ui, "Remove Profile");
    let mut commands = Commands::default();
    // SAFETY: Read commands before the next dispatch on this owned synthetic UI.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        assert!(commands.len > 0 && !commands.data.is_null());
        let list = std::slice::from_raw_parts(commands.data, commands.len);
        let show = list.iter().find(|c| c.op == 38).unwrap();
        assert_eq!((show.kind, show.checked), (2, 0));
        assert!(!show.label.data.is_null());
        assert_eq!(
            std::slice::from_raw_parts(show.label.data, show.label.len),
            TITLE.as_bytes()
        );
        assert_eq!(
            list.iter()
                .filter(|c| c.op == 13)
                .map(|c| c.id)
                .collect::<Vec<_>>(),
            [cancel]
        );
        assert!(list
            .iter()
            .any(|c| c.id == remove && c.appearance.mask & (1 << 17) != 0));
        [show.id, cancel, remove]
    }
}

fn event(ui: &mut Ui, id: u32, kind: u32) {
    // SAFETY: Click and native dismissal use an empty synchronous event.
    unsafe {
        eidos_ui_event(ui, id, kind, Bytes::default(), 0);
    }
}

#[test]
fn native_modal_blocks_underlying_actions_and_requires_explicit_confirmation() {
    for (style, name) in [("mac", ""), ("windows", "Work|Home")] {
        for action in ["cancel", "dismiss", "confirm"] {
            let mut ui = ui();
            let events = Events::default();
            let log = events.clone();
            ui.button("Behind", move || log.borrow_mut().push("behind".into()));
            let behind = button(&ui, "Behind");
            let baseline = ui.inspect().len();
            let _dialog = mount(&mut ui, style, name, &events);
            let [panel, cancel, remove] = presentation(&mut ui);
            let has = |s: &str| ui.inspect().iter().any(|n| n.text == s);
            assert!(has(TITLE));
            assert_eq!(has("Browsing profile: Work|Home"), style == "windows");
            assert!(has(if style == "mac" {
                "First remove its Spaces, tabs, Glance windows and archived tabs. Removing the profile deletes its local scripts. Site data stays on disk."
            } else {
                "The profile must have no Spaces, tabs, Glance windows or archived tabs. Its site data will stay on disk."
            }));
            event(&mut ui, behind, 0);
            assert!(events.borrow().is_empty());
            batch(|| {
                match action {
                    "confirm" => event(&mut ui, remove, 0),
                    "cancel" => event(&mut ui, cancel, 0),
                    _ => event(&mut ui, panel, 5),
                }
                event(&mut ui, remove, 0);
                event(&mut ui, cancel, 0);
            });
            assert_eq!(ui.inspect().len(), baseline);
            event(&mut ui, panel, 5);
            event(&mut ui, remove, 0);
            let expected = if action == "confirm" {
                "confirm"
            } else {
                "cancel"
            };
            assert_eq!(events.take(), [format!("1|{SESSION}|{expected}")]);
            event(&mut ui, behind, 0);
            assert_eq!(events.take(), ["behind"]);
        }
    }
}

#[test]
fn withdrawal_releases_the_callback_and_revokes_stale_events() {
    let mut ui = ui();
    let baseline = ui.inspect().len();
    let events = Events::default();
    let first = mount(&mut ui, "mac", "", &events);
    let [panel, cancel, remove] = presentation(&mut ui);
    drop(first);
    assert_eq!(ui.inspect().len(), baseline);
    assert_eq!(Rc::strong_count(&events), 1);
    let second = mount(&mut ui, "windows", &"😀".repeat(1024), &events);
    let [fresh, _, new_remove] = presentation(&mut ui);
    assert_ne!(panel, fresh);
    event(&mut ui, panel, 5);
    event(&mut ui, cancel, 0);
    event(&mut ui, remove, 0);
    assert!(events.borrow().is_empty());
    batch(|| {
        event(&mut ui, new_remove, 0);
        drop(second);
    });
    assert_eq!(ui.inspect().len(), baseline);
    assert_eq!(Rc::strong_count(&events), 1);
    assert!(events.borrow().is_empty());
}

#[test]
fn invalid_or_foreign_openings_never_mount() {
    let mut ui = ui();
    let baseline = ui.inspect().len();
    let good = json!({"version":1,"session":SESSION,"style":"windows","name":"Work"});
    let reject = |ui: &mut Ui, session: &str, data: &str| {
        assert!(ProfileRemoval::mount(ui, session, data.as_bytes(), |_| panic!()).is_none());
        assert_eq!(ui.inspect().len(), baseline);
    };
    for (key, value) in [
        ("version", json!(2)),
        ("session", json!(SESSION.to_lowercase())),
        ("style", json!("linux")),
        ("style", json!({"windows":null})),
        ("style", json!("mac")),
        ("name", json!("  ")),
        ("name", json!("Work\n")),
        ("name", json!("é".repeat(2049))),
        ("name", json!(null)),
        ("extra", json!(true)),
    ] {
        let mut bad = good.clone();
        bad[key] = value;
        reject(&mut ui, SESSION, &bad.to_string());
    }
    reject(
        &mut ui,
        "AAAAAAAA-BBBB-CCCC-DDDD-000000000001",
        &good.to_string(),
    );
    reject(
        &mut ui,
        SESSION,
        &json!([1, SESSION, "windows", "Work"]).to_string(),
    );
    reject(&mut ui, SESSION, &format!("{good}{}", " ".repeat(65536)));
}
