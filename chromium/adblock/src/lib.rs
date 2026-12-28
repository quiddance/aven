use adblock::{
    Engine,
    lists::{FilterSet, ParseOptions, RuleTypes},
    request::Request,
};
use std::{
    ffi::{CStr, c_char},
    sync::OnceLock,
};

fn engine(rules: &str) -> Engine {
    let mut filters = FilterSet::new(false);
    filters.add_filter_list(
        rules.to_owned(),
        ParseOptions {
            rule_types: RuleTypes::NetworkOnly,
            ..ParseOptions::default()
        },
    );
    Engine::new_with_filter_set(filters)
}

fn engines() -> &'static [Engine; 2] {
    // shortcut: lists update with browser builds; add verified downloads for independent list updates.
    static ENGINES: OnceLock<[Engine; 2]> = OnceLock::new();
    ENGINES.get_or_init(|| {
        [
            engine(include_str!("../lists/easylist.txt")),
            engine(include_str!("../lists/easyprivacy.txt")),
        ]
    })
}

fn match_categories(engines: &[Engine; 2], request: &Request, ads: bool, trackers: bool) -> u8 {
    u8::from(ads && engines[0].check_network_request(request).should_block())
        | (u8::from(trackers && engines[1].check_network_request(request).should_block()) << 1)
}

#[unsafe(no_mangle)]
pub extern "C" fn aven_adblock_initialize() {
    let _ = engines();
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
    let Ok(request) = Request::new(url, source, kind, method) else {
        return 0;
    };
    match_categories(engines(), &request, ads, trackers)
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
                let request = Request::new(&url, &source, "script", "GET").unwrap();
                for mask in 0..4 {
                    assert_eq!(
                        match_categories(engines(), &request, mask & 1 != 0, mask & 2 != 0),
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
            let request =
                Request::new(url, "https://www.youtube.com/watch?v=fixture", kind, method).unwrap();
            match_categories(engines(), &request, ads, false)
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
        let engine = engine("||ads.example^$script\n@@||ads.example/allowed.js$script");
        let check = |url, kind| {
            engine
                .check_network_request(
                    &Request::new(url, "https://example.org/", kind, "GET").unwrap(),
                )
                .should_block()
        };
        assert!(check("https://ads.example/ad.js", "script"));
        assert!(!check("https://ads.example/allowed.js", "script"));
        assert!(!check("https://ads.example/ad.js", "image"));
    }

    #[test]
    fn reports_each_enabled_matching_category() {
        let engines = [
            engine("||ads.example^$script"),
            engine("||ads.example^$script"),
        ];
        let request = Request::new(
            "https://ads.example/ad.js",
            "https://example.org/",
            "script",
            "GET",
        )
        .unwrap();
        assert_eq!(match_categories(&engines, &request, true, true), 3);
        assert_eq!(match_categories(&engines, &request, true, false), 1);
        assert_eq!(match_categories(&engines, &request, false, true), 2);
        assert_eq!(match_categories(&engines, &request, false, false), 0);
    }
}
