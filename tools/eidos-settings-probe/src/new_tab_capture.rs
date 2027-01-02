//! Single settled New Tab row. No sidebar data or command handler is installed.
use aven_sidebar_view::{footer::Platform, mount_new_tab};
use eidos::Ui;

/// Transfer or destroy the returned root once on the creating thread.
#[no_mangle]
pub extern "C" fn aven_new_tab_capture_create(platform: u32, width: f32) -> *mut Ui {
    let platform = match platform {
        1 => Platform::Mac,
        2 => Platform::Windows,
        _ => return std::ptr::null_mut(),
    };
    if width != 300. && width != 244. {
        return std::ptr::null_mut();
    }
    eidos::create_app(|| {
        let mut ui = Ui::new("New Tab", "space.aven.newtabcapture", width, 36.);
        let intents = ui.host_intents();
        mount_new_tab(&mut ui, platform, move || {
            intents.send(b"unexpected New Tab activation");
        });
        ui
    })
}
