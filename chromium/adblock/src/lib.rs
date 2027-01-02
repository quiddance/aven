//! Embed the SDK with this application's bundled data and platform paths.
use lorica_sdk::{
    Config, install,
    lorica::{EASYLIST, EASYPRIVACY, Filter, Snapshot},
};
use std::path::PathBuf;

fn cache_root() -> Option<PathBuf> {
    if cfg!(test) {
        return None;
    }
    let (key, subdir) = if cfg!(target_os = "windows") {
        ("LOCALAPPDATA", "Aven/Lorica")
    } else {
        ("HOME", "Library/Caches/Aven/Lorica")
    };
    Some(PathBuf::from(std::env::var_os(key)?).join(subdir))
}

fn setup() -> &'static Filter {
    install(
        || {
            Snapshot::bundled([
                (EASYLIST, include_str!("../lists/easylist.txt")),
                (EASYPRIVACY, include_str!("../lists/easyprivacy.txt")),
            ])
            .expect("the two packaged network lists must pass the packaging fixtures")
        },
        Config {
            cache: cache_root(),
            feed: option_env!("AVEN_LORICA_FEED"),
            public_key: option_env!("AVEN_LORICA_PUBLIC_KEY"),
            extra_lists: option_env!("AVEN_LORICA_EXTRA_LISTS"),
        },
    )
}

#[unsafe(no_mangle)]
pub extern "C" fn aven_adblock_initialize() {
    setup();
}

#[cfg(test)]
mod advanced;
#[cfg(test)]
mod cosmetic;
#[cfg(test)]
mod fingerprint;

#[cfg(test)]
mod tests {
    use super::*;
    use lorica_sdk::{
        lorica::{self, Categories, EASYLIST, Snapshot},
        lorica_matches,
    };
    fn test_mask(value: Categories) -> u8 {
        u8::from(value.ads) | (u8::from(value.trackers) << 1)
    }
    fn filter() -> &'static lorica::Filter {
        setup()
    }
    use std::ffi::CString;

    fn matches(url: &str, ads: bool, trackers: bool) -> bool {
        setup();
        let url = CString::new(url).unwrap();
        unsafe {
            lorica_matches(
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
                        test_mask(filter().current().check(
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
            test_mask(filter().current().check(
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
        setup();
        let url = c"https://example.test/banner-ads-rotator/a8c-analytics.js";
        for bits in 0..4 {
            let actual = unsafe {
                lorica_matches(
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
                    lorica_matches(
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
