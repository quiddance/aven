mod tests {
    use crate::setup;
    use lorica_sdk::*;
    use std::ffi::{CStr, c_void};

    extern "C" fn copy(context: *mut c_void, data: *const u8, len: usize) {
        let output = unsafe { &mut *context.cast::<Vec<u8>>() };
        output.extend_from_slice(unsafe { std::slice::from_raw_parts(data, len) });
    }

    fn sheet(url: &CStr, top: &CStr, child: bool, ads: bool, trackers: bool) -> String {
        let mut output = Vec::<u8>::new();
        unsafe {
            lorica_stylesheet(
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
        setup();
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
