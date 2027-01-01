mod tests {
    use crate::setup;
    use lorica::advanced::MAX_NAMES;
    use lorica_sdk::*;
    use std::ffi::c_char;

    #[test]
    fn alias_uses_the_packaged_tracker_gate_and_only_the_current_answer() {
        setup();
        let check = |names: &[*const c_char], trackers| unsafe {
            lorica_aliases(
                c"https://static.example.org/analytics.js".as_ptr(),
                c"https://example.org/".as_ptr(),
                c"https://example.org/".as_ptr(),
                c"script".as_ptr(),
                c"GET".as_ptr(),
                false,
                trackers,
                names.as_ptr(),
                names.len(),
            )
        };
        let query = c"static.example.org".as_ptr();
        let tracker = c"www.google-analytics.com".as_ptr();
        assert_eq!(check(&[query, tracker], true), 2);
        assert_eq!(check(&[query, tracker], false), 0);
        assert_eq!(check(&[query, std::ptr::null()], true), 0);
        assert_eq!(check(&[query, c"shared.cdn.test".as_ptr()], true), 0);
        assert_eq!(check(&[], true), 0);
        assert_eq!(check(&[tracker; MAX_NAMES + 1], true), 0);
    }
}
