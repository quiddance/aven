//! Shared, closed Profiles header for the isolated visual collectors.
use aven_settings_view::profile_picker::ProfilePicker;
use eidos::{style, Ui};
use serde_json::json;
use std::cell::{Cell, RefCell};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";

/// Transfer or destroy a non-null root once on the creating thread.
#[no_mangle]
pub extern "C" fn aven_profile_capture_create(platform: u32, width: u32, height: u32) -> *mut Ui {
    let style = match platform {
        1 => "mac",
        2 => "windows",
        _ => return std::ptr::null_mut(),
    };
    if !matches!(width, 460 | 560) || height != if platform == 1 { 112 } else { 176 } {
        return std::ptr::null_mut();
    }
    eidos::create_app(|| {
        let mut ui = Ui::new(
            "Profiles",
            "space.aven.profilescapture",
            width as f32,
            height as f32,
        );
        let mut picker = None;
        let intents = ui.host_intents();
        ui.column(
            style! {grow:1,shrink:1,min_width:0,min_height:0,gap:8},
            |ui| {
                picker = ProfilePicker::mount(ui, WINDOW, SESSION, move |_| {
                    intents.send(b"unexpected profile action");
                });
            },
        );
        let picker = RefCell::new(picker.expect("fixed profile identities"));
        let previous = Cell::new(0_u64);
        ui.on_snapshot(move |bytes| {
            let selected = match bytes {
                b"0" => 0,
                b"1" => 1,
                _ => return Err("Expected a synthetic profile index".into()),
            };
            let revision = previous.get().checked_add(1).ok_or("Revision overflow")?;
            previous.set(revision);
            let frame = serde_json::to_vec(&json!({
                "version": 1, "window": WINDOW, "session": SESSION, "revision": revision,
                "style": style, "profiles": ["Work", "Personal"], "selected": selected,
                "spaces": if selected == 0 { 2 } else { 0 }, "canRemove": true
            }))
            .expect("fixed profile frame");
            if !picker.borrow_mut().apply(revision, Some(&frame)) {
                return Err("Profile capture rejected".into());
            }
            Ok(())
        });
        ui
    })
}

/// One synthetic selection per root. Before attachment the AppKit caller
/// registers and checks every preset template, as in the New Space fixture.
#[no_mangle]
pub extern "C" fn aven_preset_capture_create(platform: u32, width: u32, height: u32) -> *mut Ui {
    if !matches!((platform, height), (1, 230) | (2, 190)) || !matches!(width, 412 | 360) {
        return std::ptr::null_mut();
    }
    eidos::create_app(|| {
        let mac = platform == 1;
        let mut ui = Ui::new(
            "Icons",
            "space.aven.presetscapture",
            width as f32,
            height as f32,
        );
        let selection = eidos::signal(None);
        let visible = selection.clone();
        let preset = selection.clone();
        ui.show_when(
            move || visible.get().is_some(),
            move |ui| {
                ui.style(move || style! {width:width as f32,gap:if mac{10}else{0}});
                aven_settings_view::profile_editor::mount_preset_preview(
                    ui,
                    mac,
                    preset.get().expect("visible selection"),
                );
            },
        );
        ui.on_snapshot(move |bytes| {
            if selection.get().is_some() {
                return Err("Expected a fresh preset root".into());
            }
            let index = match bytes {
                b"0" => 0,
                b"1" => 32,
                _ => return Err("Expected a synthetic preset index".into()),
            };
            selection.set(Some(index));
            Ok(())
        });
        ui
    })
}
