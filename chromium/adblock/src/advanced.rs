use super::{filter, mask, packs};
use lorica::advanced::{AliasRequest, GraphicsCapabilities, MAX_NAMES};
use std::ffi::{CStr, c_char};

/// The pinned engine tests extension support at WebGL context creation for
/// both HTMLCanvasElement and OffscreenCanvas, including renderer workers.
#[unsafe(no_mangle)]
pub extern "C" fn aven_hide_debug_renderer_info(requested: bool) -> bool {
    GraphicsCapabilities {
        documents_and_frames: true,
        worker_canvases: true,
    }
    .hide_debug_renderer_info(requested)
}

/// # Safety
/// Non-null strings must be readable through their NUL terminators. `names`
/// must address `count` such pointers for this synchronous call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn aven_adblock_aliases(
    url: *const c_char,
    top: *const c_char,
    source: *const c_char,
    kind: *const c_char,
    method: *const c_char,
    ads: bool,
    trackers: bool,
    names: *const *const c_char,
    count: usize,
) -> u8 {
    if names.is_null() || !(2..=MAX_NAMES).contains(&count) || (!ads && !trackers) {
        return 0;
    }
    let decode = |p: *const c_char| {
        if p.is_null() {
            None
        } else {
            unsafe { CStr::from_ptr(p) }.to_str().ok()
        }
    };
    let [
        Some(url),
        Some(top),
        Some(initiator),
        Some(kind),
        Some(method),
    ] = [url, top, source, kind, method].map(decode)
    else {
        return 0;
    };
    let mut hosts = [""; MAX_NAMES];
    for (slot, &p) in hosts
        .iter_mut()
        .zip(unsafe { std::slice::from_raw_parts(names, count) })
    {
        let Some(host) = decode(p) else { return 0 };
        *slot = host;
    }
    let request = AliasRequest {
        url,
        top,
        initiator,
        kind,
        method,
        names: &hosts[..count],
    };
    packs::with_selection(ads, trackers, |layers, enabled| {
        mask(request.matches(&filter().current(), layers, enabled))
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn alias_uses_the_packaged_tracker_gate_and_only_the_current_answer() {
        let check = |names: &[*const c_char], trackers| unsafe {
            aven_adblock_aliases(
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
