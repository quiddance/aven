//! Synchronous, call-scoped handoff. Only CSS leaves the filter library.
use crate::filter;
use lorica::cosmetic::{Document, Frame};
use std::ffi::{CStr, c_char, c_void};

/// # Safety
/// URL pointers must address NUL-terminated strings. The browser must check the
/// effective origins (including sandbox flags) before admitting a child frame.
/// The callback copies the borrowed bytes before returning and never unwinds.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn aven_adblock_stylesheet(
    url: *const c_char,
    top: *const c_char,
    child: bool,
    ads: bool,
    trackers: bool,
    context: *mut c_void,
    copy: extern "C" fn(*mut c_void, *const u8, usize),
) {
    if url.is_null() || top.is_null() || !(ads || trackers) {
        return;
    }
    let (Ok(url), Ok(top)) = (
        unsafe { CStr::from_ptr(url) }.to_str(),
        unsafe { CStr::from_ptr(top) }.to_str(),
    ) else {
        return;
    };
    let frame = if child {
        Frame::SameOriginChild { top_level_url: top }
    } else {
        Frame::TopLevel
    };
    let css = crate::packs::with_selection(ads, trackers, |layers, enabled| {
        layers.stylesheet(
            &filter().current(),
            Document {
                url,
                frame,
                enabled,
                auto_hide: true,
            },
        )
    });
    if !css.is_empty() {
        copy(context, css.as_ptr(), css.len());
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    extern "C" fn copy(context: *mut c_void, data: *const u8, len: usize) {
        let output = unsafe { &mut *context.cast::<Vec<u8>>() };
        output.extend_from_slice(unsafe { std::slice::from_raw_parts(data, len) });
    }

    fn sheet(url: &CStr, top: &CStr, child: bool, ads: bool, trackers: bool) -> String {
        let mut output = Vec::<u8>::new();
        unsafe {
            aven_adblock_stylesheet(
                url.as_ptr(),
                top.as_ptr(),
                child,
                ads,
                trackers,
                std::ptr::from_mut(&mut output).cast(),
                copy,
            )
        };
        String::from_utf8(output).unwrap()
    }

    #[test]
    fn packaged_styles_follow_frame_and_category_policy() {
        let top = c"https://news.example/";
        let css = sheet(top, top, false, true, true);
        assert!(css.contains(".ad-slot,") || css.contains(".ad-slot{"));
        assert!(css.len() <= 320 * 1024);
        assert_eq!(
            css,
            sheet(c"https://news.example/child", top, true, true, true)
        );
        assert!(sheet(c"https://elsewhere.example/", top, true, true, true).is_empty());
        assert!(
            sheet(top, top, false, false, true)
                .find(".ad-slot,")
                .is_none()
        );
        assert!(sheet(top, top, false, false, false).is_empty());
        assert!(sheet(c"about:blank", top, false, true, true).is_empty());
        assert_eq!(css, sheet(top, top, false, true, true));
    }
}
