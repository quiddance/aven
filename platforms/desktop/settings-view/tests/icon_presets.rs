use aven_settings_view::icon_presets::IconPresets;
use eidos::{eidos_ui_event, eidos_ui_updates, Bytes, Commands, Ui};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
type Events = Rc<RefCell<Vec<String>>>;

fn mount() -> (Ui, IconPresets, Events) {
    let mut ui = Ui::new("App Icon", "space.aven.component", 580., 500.);
    let events = Events::default();
    let output = events.clone();
    let picker = IconPresets::mount(&mut ui, WINDOW, SESSION, move |bytes| {
        output
            .borrow_mut()
            .push(String::from_utf8(bytes.to_vec()).unwrap());
    })
    .unwrap();
    (ui, picker, events)
}

fn frame(revision: u64, style: &str) -> Value {
    let choices = ["ivory", "cobalt", "midnight", "ember"]
        .map(|preset| json!({"preset":preset,"artwork":true}));
    json!({"version":1,"window":WINDOW,"session":SESSION,"revision":revision,"style":style,
        "current":"ivory","preview":"ivory","enabled":true,"canApply":style=="windows",
        "choices":choices})
}

fn apply(view: &mut IconPresets, f: &Value) -> bool {
    view.apply(
        f["revision"].as_u64().unwrap(),
        Some(&serde_json::to_vec(f).unwrap()),
    )
}

fn button(ui: &Ui, label: &str) -> u32 {
    ui.inspect()
        .iter()
        .find(|n| n.kind == 15 && n.label == label)
        .unwrap()
        .id
}

fn text(ui: &Ui, value: &str) -> bool {
    ui.inspect().iter().any(|n| n.text == value)
}

fn click(ui: &mut Ui, id: u32) {
    // SAFETY: Send an empty synchronous click to this owned test UI.
    unsafe {
        eidos_ui_event(ui, id, 0, Bytes::default(), 0);
    }
}

fn mac_images(ui: &mut Ui, registrations: usize, preview: &[u8]) -> Vec<u32> {
    let mut commands = Commands::default();
    // SAFETY: Read borrowed commands before any subsequent UI operation.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        assert!(commands.len > 0 && !commands.data.is_null());
        let updates = std::slice::from_raw_parts(commands.data, commands.len);
        let pngs: Vec<_> = updates.iter().filter(|c| c.op == 11).collect();
        assert_eq!(pngs.len(), registrations);
        assert!(!updates.iter().any(|c| c.op == 12));
        for image in &pngs {
            assert_eq!(image.kind, 1);
            assert!(image.text.len > 8 && !image.text.data.is_null());
            assert_eq!(
                std::slice::from_raw_parts(image.text.data, 8),
                b"\x89PNG\r\n\x1a\n"
            );
        }
        let images: Vec<_> = updates
            .iter()
            .filter_map(|c| {
                let ext = c.native_extension;
                if ext.version != 1 || ext.name.len == 0 {
                    return None;
                }
                assert!(!ext.name.data.is_null() && !ext.properties.data.is_null());
                assert_eq!(
                    std::slice::from_raw_parts(ext.name.data, ext.name.len),
                    b"dev.eidos.image"
                );
                assert!(ext.properties.len >= 24);
                Some(std::slice::from_raw_parts(
                    ext.properties.data,
                    ext.properties.len,
                ))
            })
            .collect();
        assert_eq!(images.len(), 5);
        assert_eq!(&images[0][24..], preview);
        assert!(images[1..].iter().all(|i| i.len() == 24));
        let resources: Vec<_> = images
            .iter()
            .map(|image| u32::from_le_bytes(image[..4].try_into().unwrap()))
            .collect();
        if registrations > 0 {
            assert_eq!(
                pngs.iter().map(|c| c.id).collect::<Vec<_>>(),
                resources[1..]
            );
        }
        resources
    }
}

#[test]
fn mac_preview_reuses_the_selected_preset_and_selection_consumes_the_frame() {
    let (mut ui, mut view, events) = mount();
    assert!(apply(&mut view, &frame(1, "mac")));
    let first = mac_images(&mut ui, 4, b"Ivory");
    assert_eq!(first[0], first[1]);
    assert!(!text(&ui, "Apply") && !text(&ui, "Reset to default") && !text(&ui, "Customize"));
    let id = button(&ui, "Midnight");
    click(&mut ui, id);
    click(&mut ui, id);
    assert_eq!(
        events.take(),
        [format!("1|{WINDOW}|{SESSION}|1|select|midnight")]
    );
    let mut disabled = frame(2, "mac");
    disabled["enabled"] = json!(false);
    disabled["current"] = json!("midnight");
    disabled["preview"] = json!("midnight");
    assert!(apply(&mut view, &disabled));
    let second = mac_images(&mut ui, 0, b"Midnight");
    assert_eq!(second[1..], first[1..]);
    assert_eq!(second[0], first[3]);
    assert_ne!(second[0], first[0]);
    let current = button(&ui, "Cobalt");
    click(&mut ui, current);
    assert!(events.borrow().is_empty());

    view.clear();
    let mut commands = Commands::default();
    // SAFETY: Only copy released IDs while the command buffer is live.
    let mut released: Vec<_> = unsafe {
        assert_eq!(eidos_ui_updates(&mut ui, &mut commands), 1);
        assert!(commands.len > 0 && !commands.data.is_null());
        std::slice::from_raw_parts(commands.data, commands.len)
            .iter()
            .filter(|c| c.op == 12)
            .map(|c| c.id)
            .collect()
    };
    released.sort_unstable();
    let mut tiles = first[1..].to_vec();
    tiles.sort_unstable();
    assert_eq!(released, tiles);
}

#[test]
fn windows_preview_apply_and_reset_are_distinct_requests() {
    let (mut ui, mut view, events) = mount();
    let mut f = frame(1, "windows");
    f["choices"][1]["artwork"] = json!(false);
    assert!(apply(&mut view, &f));
    assert!(text(&ui, "Preview unavailable"));
    let cobalt = button(&ui, "Cobalt");
    let old = button(&ui, "Apply icon");
    click(&mut ui, cobalt);
    click(&mut ui, old);
    assert_eq!(
        events.take(),
        [format!("1|{WINDOW}|{SESSION}|1|select|cobalt")]
    );
    f["revision"] = json!(2);
    f["preview"] = json!("cobalt");
    assert!(apply(&mut view, &f));
    assert!(text(&ui, "Current icon · Ivory   ·   Preview Cobalt"));
    button(&ui, "Cobalt, selected");
    click(&mut ui, old);
    let reset = button(&ui, "Reset to default");
    click(&mut ui, reset);
    assert_eq!(events.take(), [format!("1|{WINDOW}|{SESSION}|2|reset|1")]);
    assert!(apply(&mut view, &frame(3, "windows")));
    let save = button(&ui, "Apply icon");
    click(&mut ui, save);
    assert_eq!(events.take(), [format!("1|{WINDOW}|{SESSION}|3|apply|1")]);
    assert!(apply(&mut view, &frame(4, "windows")));
    let tile = button(&ui, "Ember");
    view.clear();
    click(&mut ui, tile);
    assert!(events.borrow().is_empty());
}

#[test]
fn windows_handles_lost_access_and_unavailable_icons() {
    let (mut ui, mut view, events) = mount();
    let mut f = frame(1, "windows");
    f["choices"] = json!([{"preset":"ember","artwork":true}]);
    f["canApply"] = json!(false);
    assert!(apply(&mut view, &f));
    assert!(!text(&ui, "Reset to default"));
    let save = button(&ui, "Apply icon");
    click(&mut ui, save);
    f["revision"] = json!(2);
    f["choices"] = json!([]);
    assert!(apply(&mut view, &f));
    assert!(!text(&ui, "Apply"));
    assert!(text(
        &ui,
        "Current icon · Ivory. No icons are available. Reinstall Aven to restore them."
    ));
    let mut lost = frame(3, "windows");
    lost["enabled"] = json!(false);
    lost["canApply"] = json!(false);
    for key in ["preview", "current"] {
        lost.as_object_mut().unwrap().remove(key);
    }
    assert!(apply(&mut view, &lost));
    assert!(text(
        &ui,
        "Could not read the saved icon. Reopen App Icon to retry."
    ));
    for name in ["Ivory", "Apply icon", "Reset to default"] {
        let id = button(&ui, name);
        click(&mut ui, id);
    }
    assert!(events.borrow().is_empty());
}

#[test]
fn inconsistent_or_replayed_frames_retire_all_actions() {
    let (mut ui, mut view, events) = mount();
    let mut revision = 1;
    for (style, key, value) in [
        ("mac", "current", json!("ember")),
        ("mac", "preview", json!("custom")),
        ("mac", "choices", json!([])),
        ("mac", "canApply", json!(true)),
        ("windows", "choices", json!([["ivory", true]])),
        (
            "windows",
            "choices",
            json!([{"preset":"ivory","artwork":true,"path":"other"}]),
        ),
        (
            "windows",
            "choices",
            json!([{"preset":"ivory","artwork":true},{"preset":"ivory","artwork":false}]),
        ),
        (
            "windows",
            "choices",
            json!([{"preset":"ember","artwork":true},{"preset":"ivory","artwork":true}]),
        ),
        ("windows", "preview", json!(null)),
        ("windows", "session", json!(WINDOW)),
        ("windows", "canApply", json!(false)),
        ("windows", "customIcon", json!({})),
    ] {
        assert!(apply(&mut view, &frame(revision, style)));
        let id = button(&ui, "Cobalt");
        revision += 1;
        let mut bad = frame(revision, style);
        bad[key] = value;
        assert!(!apply(&mut view, &bad));
        assert!(!apply(&mut view, &frame(revision, style)));
        click(&mut ui, id);
        assert!(!text(&ui, "Cobalt"));
        revision += 1;
    }
    assert!(events.borrow().is_empty());
}
