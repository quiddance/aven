mod advanced;
mod cosmetic;
mod navigation;
mod packs;
use lorica::{Categories, EASYLIST, EASYPRIVACY, Filter, Snapshot};
use std::{
    ffi::{CStr, c_char},
    sync::OnceLock,
};

#[cfg(feature = "list-updates")]
mod updates;

fn filter() -> &'static Filter {
    static FILTER: OnceLock<Filter> = OnceLock::new();
    FILTER.get_or_init(|| {
        let base = Snapshot::bundled([
            (EASYLIST, include_str!("../lists/easylist.txt")),
            (EASYPRIVACY, include_str!("../lists/easyprivacy.txt")),
        ])
        .expect("the two packaged network lists must pass the packaging fixtures");
        Filter::new(base)
    })
}

fn mask(result: Categories) -> u8 {
    u8::from(result.ads) | (u8::from(result.trackers) << 1)
}

#[unsafe(no_mangle)]
pub extern "C" fn aven_adblock_initialize() {
    let _filter = filter();
    #[cfg(feature = "list-updates")]
    if !cfg!(test) {
        updates::start(_filter);
    }
}

/// The host supplies its persisted preference. No network before the first opt-in.
#[cfg(any(feature = "list-updates", not(windows)))]
#[unsafe(no_mangle)]
pub extern "C" fn aven_adblock_automatic_updates(enabled: bool) {
    #[cfg(feature = "list-updates")]
    updates::enable(enabled);
    #[cfg(not(feature = "list-updates"))]
    let _ = enabled;
}

/// Process-local list status. Timestamps are Unix seconds, zero if unknown.
#[repr(C)]
#[derive(Default)]
pub struct ListStatus {
    ready: u64,
    automatic: u64,
    checking: u64,
    failed: u64,
    last_success: u64,
    next_attempt: u64,
    extra_lists: u64,
}

#[unsafe(no_mangle)]
pub extern "C" fn aven_adblock_list_status() -> ListStatus {
    #[cfg(feature = "list-updates")]
    return updates::status();
    #[cfg(not(feature = "list-updates"))]
    ListStatus::default()
}

#[unsafe(no_mangle)]
pub extern "C" fn aven_adblock_check_now() -> bool {
    #[cfg(feature = "list-updates")]
    return updates::request();
    #[cfg(not(feature = "list-updates"))]
    false
}

/// Zero denotes the local packaged fallback.
#[unsafe(no_mangle)]
pub extern "C" fn aven_adblock_revision() -> u64 {
    filter().current().revision()
}

/// # Safety
/// All pointers must address readable NUL-terminated strings for this call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn aven_adblock_matches(
    url: *const c_char,
    source: *const c_char,
    kind: *const c_char,
    method: *const c_char,
    ads: bool,
    trackers: bool,
) -> u8 {
    if url.is_null()
        || source.is_null()
        || kind.is_null()
        || method.is_null()
        || (!ads && !trackers)
    {
        return 0;
    }
    let strings = unsafe {
        (
            CStr::from_ptr(url),
            CStr::from_ptr(source),
            CStr::from_ptr(kind),
            CStr::from_ptr(method),
        )
    };
    let (Ok(url), Ok(source), Ok(kind), Ok(method)) = (
        strings.0.to_str(),
        strings.1.to_str(),
        strings.2.to_str(),
        strings.3.to_str(),
    ) else {
        return 0;
    };
    packs::with_selection(ads, trackers, |layers, enabled| {
        let result = layers.check(&filter().current(), url, source, kind, method, enabled);
        // Preserve the two existing count buckets. Banner matches contribute
        // to the ad bucket once, even when the same ad rule also matched.
        mask(result.categories) | u8::from(result.cookie)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::CString;

    fn matches(url: &str, ads: bool, trackers: bool) -> bool {
        let url = CString::new(url).unwrap();
        unsafe {
            aven_adblock_matches(
                url.as_ptr(),
                c"https://example.org/".as_ptr(),
                c"script".as_ptr(),
                c"GET".as_ptr(),
                ads,
                trackers,
            ) != 0
        }
    }

    #[test]
    fn independent_lists_and_disabled_switches() {
        assert!(matches(
            "https://pagead2.googlesyndication.com/pagead/js/adsbygoogle.js",
            true,
            false
        ));
        assert!(matches(
            "https://www.google-analytics.com/analytics.js",
            false,
            true
        ));
        assert!(!matches(
            "https://www.google-analytics.com/analytics.js",
            true,
            false
        ));
        assert!(!matches(
            "https://pagead2.googlesyndication.com/pagead/js/adsbygoogle.js",
            false,
            false
        ));
        assert!(!matches("https://example.org/application.js", true, true));
    }

    #[test]
    fn loopback_fixture_matches_each_enabled_list() {
        for (path, expected) in [
            ("banner-ads-rotator/fixture.js", 1),
            ("a8c-analytics.js", 2),
            ("banner-ads-rotator/a8c-analytics.js", 3),
            ("application.js", 0),
        ] {
            for host in ["example.test", "sub.example.test", "localhost", "127.0.0.1"] {
                let source = format!("http://{host}:63486/");
                let url = format!("{source}{path}");
                for mask in 0..4 {
                    assert_eq!(
                        super::mask(filter().current().check(
                            &url,
                            &source,
                            "script",
                            "GET",
                            Categories {
                                ads: mask & 1 != 0,
                                trackers: mask & 2 != 0
                            }
                        )),
                        expected & mask,
                        "{url}, enabled mask {mask}"
                    );
                }
            }
        }
    }

    #[test]
    fn youtube_blocks_ad_only_requests_but_preserves_playback() {
        let category = |url, kind, method, ads| {
            mask(filter().current().check(
                url,
                "https://www.youtube.com/watch?v=fixture",
                kind,
                method,
                Categories {
                    ads,
                    trackers: false,
                },
            ))
        };
        let ad = "https://www.youtube.com/youtubei/v1/player/ad_break";
        assert_eq!(category(ad, "xmlhttprequest", "POST", true), 1);
        assert_eq!(category(ad, "xmlhttprequest", "POST", false), 0);
        for (url, kind, method) in [
            (
                "https://www.youtube.com/youtubei/v1/player",
                "xmlhttprequest",
                "POST",
            ),
            (
                "https://www.youtube.com/youtubei/v1/next",
                "xmlhttprequest",
                "POST",
            ),
            (
                "https://www.youtube.com/youtubei/v1/get_drm_license",
                "xmlhttprequest",
                "POST",
            ),
            (
                "https://example.googlevideo.com/videoplayback?id=fixture",
                "media",
                "GET",
            ),
        ] {
            assert_eq!(category(url, kind, method, true), 0, "{url}");
        }
    }

    #[test]
    fn upstream_exceptions_and_resource_types() {
        let engine = Snapshot::bundled([(
            lorica::Source {
                minimum: 1,
                ..EASYLIST
            },
            "||ads.example^$script\n@@||ads.example/allowed.js$script",
        )])
        .unwrap();
        let check = |url, kind| {
            engine
                .check(url, "https://example.org/", kind, "GET", Categories::ALL)
                .blocked()
        };
        assert!(check("https://ads.example/ad.js", "script"));
        assert!(!check("https://ads.example/allowed.js", "script"));
        assert!(!check("https://ads.example/ad.js", "image"));
    }

    #[test]
    fn reports_each_enabled_matching_category() {
        let url = c"https://example.test/banner-ads-rotator/a8c-analytics.js";
        for bits in 0..4 {
            let actual = unsafe {
                aven_adblock_matches(
                    url.as_ptr(),
                    c"https://example.test/".as_ptr(),
                    c"script".as_ptr(),
                    c"GET".as_ptr(),
                    bits & 1 != 0,
                    bits & 2 != 0,
                )
            };
            assert_eq!(actual, bits);
        }
    }

    #[test]
    fn malformed_ffi_inputs_fail_open() {
        for input in [std::ptr::null(), c"\xff".as_ptr()] {
            assert_eq!(
                unsafe {
                    aven_adblock_matches(
                        input,
                        c"https://example.test/".as_ptr(),
                        c"script".as_ptr(),
                        c"GET".as_ptr(),
                        true,
                        true,
                    )
                },
                0
            );
        }
    }
}
