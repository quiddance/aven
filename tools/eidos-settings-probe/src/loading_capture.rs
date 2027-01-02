//! Fresh non-interactive Mac pane for the paired loading indicator collector.
use aven_desktop_view::page_loading::{LoadState, PageLoadingIndicator};
use aven_toolbar_view::Host;
use eidos::{signal, Color, Ui};
use std::num::NonZeroU64;

/// The collector resolves the native window background in the requested appearance.
/// Transfer the resulting root once or destroy it on its creating thread.
#[no_mangle]
pub extern "C" fn aven_loading_capture_create(
    dark: u32,
    index: u32,
    background_rgba: u32,
) -> *mut Ui {
    match factory(dark, index, background_rgba) {
        Some(build) => eidos::create_app(build),
        None => std::ptr::null_mut(),
    }
}

fn factory(dark: u32, index: u32, background: u32) -> Option<impl FnOnce() -> Ui> {
    if dark > 1 || background & 0xff != 0xff {
        return None;
    }
    let fraction = *[0.20, 0.85].get(index as usize)?;
    Some(move || {
        let mut ui = Ui::new("Page", "space.aven.loadingcapture", 320., 180.);
        let mut indicator =
            PageLoadingIndicator::mount(&mut ui, Host::Mac, signal(Color(background)));
        let page = NonZeroU64::MIN;
        assert!(indicator.bind(1, Some(page)));
        assert!(indicator.update(1, page, 1, LoadState::Loading(fraction)));
        // The pane owns the indicator until disposal. A capture cannot receive updates.
        ui.on_snapshot(move |_| {
            let _keep_alive = &indicator;
            Err("Static loading preview".into())
        });
        ui
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn captures_keep_a_single_ring_alive_and_reject_invalid_inputs() {
        for (dark, index, background) in [(2, 0, 0xff), (0, 2, 0xff), (1, 1, 0xffffff00)] {
            assert!(aven_loading_capture_create(dark, index, background).is_null());
        }
        for (dark, background) in [(0, 0xf8f8f8ff), (1, 0x202020ff)] {
            for index in 0..=1 {
                let ui = factory(dark, index, background).unwrap()();
                let nodes = ui.inspect();
                assert_eq!(
                    nodes.iter().filter(|n| n.label == "Loading page").count(),
                    1
                );
                let handle = aven_loading_capture_create(dark, index, background);
                assert!(!handle.is_null());
                // SAFETY: this fresh handle was never transferred to a host.
                unsafe { eidos::eidos_ui_destroy(handle) };
            }
        }
    }
}
