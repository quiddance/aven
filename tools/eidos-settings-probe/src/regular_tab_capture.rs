//! One freshly mounted, non-interactive regular tab per visual comparison.
use aven_sidebar_view::{footer::Platform, mount_regular_tab_sample};
use eidos::Ui;

/// Transfer or destroy the returned root once on the creating thread.
#[no_mangle]
pub extern "C" fn aven_regular_tab_capture_create(
    platform: u32,
    width: f32,
    state: u32,
) -> *mut Ui {
    let Some(build) = factory(platform, width, state) else {
        return std::ptr::null_mut();
    };
    eidos::create_app(build)
}

fn factory(platform: u32, width: f32, state: u32) -> Option<impl FnOnce() -> Ui> {
    let platform = match platform {
        1 => Platform::Mac,
        2 => Platform::Windows,
        _ => return None,
    };
    if (width != 300. && width != 244.) || state > 2 {
        return None;
    }
    Some(move || {
        let mut ui = Ui::new("Example", "space.aven.regulartabcapture", width, 37.);
        mount_regular_tab_sample(&mut ui, platform, state == 1, state == 2);
        ui
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn factory_checks_the_matrix_and_preserves_the_button_name() {
        for (platform, width, state) in [(3, 300., 0), (1, 245., 0), (1, f32::NAN, 0), (2, 300., 3)]
        {
            assert!(aven_regular_tab_capture_create(platform, width, state).is_null());
        }
        for platform in [1, 2] {
            for width in [244., 300.] {
                for (state, name) in ["Example", "Example, Active", "Example, In tab selection"]
                    .into_iter()
                    .enumerate()
                {
                    let state = state as u32;
                    let build = factory(platform, width, state).unwrap();
                    let ui = build();
                    let nodes = ui.inspect();
                    assert_eq!(nodes.iter().filter(|n| n.label == name).count(), 1);
                    assert_eq!(nodes.iter().filter(|n| n.text == "Example").count(), 1);

                    let root = aven_regular_tab_capture_create(platform, width, state);
                    assert!(!root.is_null());
                    // SAFETY: the native handle is fresh and never transferred to a host.
                    unsafe { eidos::eidos_ui_destroy(root) };
                }
            }
        }
    }
}
