use aven_about_view::{
    About, Action, Architecture, CopyOutcome, Host, Intent, CHROMIUM_URL, COPYRIGHT,
};

fn windows() -> Host<'static> {
    Host::Windows {
        version: "1.2.3",
        chromium: "155.1",
        architecture: Architecture::Arm64,
    }
}

#[test]
fn mac_uses_the_supplied_name_version_and_capabilities() {
    let mut about = About::default();
    for name in ["Aven", "Aven Nightly", "Synthetic Preview"] {
        let shown = about
            .present(Host::Mac {
                display_name: name,
                version: Some("1.2.3"),
                chromium: Some("155.1"),
                feedback: true,
            })
            .unwrap();
        let details = shown.details();
        assert_eq!(details.name, name);
        assert_eq!(details.window_title, format!("About {name}"));
        assert_eq!(
            details.versions,
            "Version 1.2.3\nChromium Engine Version 155.1"
        );
        assert_eq!(details.copy_label(), None);
        assert!(about.begin_copy(&shown).is_none());
        assert_eq!(
            details.label(Action::Acknowledgments),
            Some("Open Source Acknowledgments…")
        );
        assert_eq!(details.label(Action::Feedback), Some("Send Feedback…"));
        assert_eq!(
            about.intent(&shown, Action::Feedback),
            Some(Intent::Feedback)
        );
        assert_eq!(
            about.intent(&shown, Action::Chromium),
            Some(Intent::ChromiumInProfile)
        );
        assert_eq!(
            about.intent(&shown, Action::Acknowledgments),
            Some(Intent::AcknowledgmentsSheet)
        );
    }
    assert_eq!(CHROMIUM_URL, "https://www.chromium.org/");
    assert_eq!(
        COPYRIGHT,
        "Copyright © 2026 Quiddance, LLC. All rights reserved."
    );
}

#[test]
fn mac_preview_is_distinct_from_empty_bundle_strings() {
    let mut about = About::default();
    let preview = about
        .present(Host::Mac {
            display_name: "Aven",
            version: None,
            chromium: None,
            feedback: false,
        })
        .unwrap();
    assert_eq!(
        preview.details().versions,
        "Version Development\nChromium Engine Not Running · Interface Preview"
    );
    assert_eq!(preview.details().label(Action::Feedback), None);
    assert_eq!(about.intent(&preview, Action::Feedback), None);
    assert_eq!(
        about.intent(&preview, Action::Chromium),
        Some(Intent::ChromiumInSystem)
    );
    let empty = about
        .present(Host::Mac {
            display_name: "Aven",
            version: Some(""),
            chromium: Some(""),
            feedback: false,
        })
        .unwrap();
    assert_eq!(
        empty.details().versions,
        "Version \nChromium Engine Version "
    );
    assert_eq!(about.intent(&preview, Action::Chromium), None);
    assert_eq!(
        about.intent(&empty, Action::Chromium),
        Some(Intent::ChromiumInProfile)
    );
}

#[test]
fn windows_build_lines_are_the_entire_copy_payload() {
    for (host, expected) in [
        (windows(), "Aven 1.2.3\nChromium 155.1\nWindows ARM64"),
        (
            Host::Windows {
                version: "",
                chromium: "155.1",
                architecture: Architecture::X64,
            },
            "Aven Development preview\nChromium 155.1\nWindows x64",
        ),
    ] {
        let mut about = About::default();
        let shown = about.present(host).unwrap();
        let details = shown.details();
        assert_eq!(details.name, "Aven");
        assert_eq!(details.window_title, "About Aven");
        assert_eq!(details.versions, expected);
        assert_eq!(details.copy_label(), Some("Copy version information"));
        assert_eq!(
            details.label(Action::Acknowledgments),
            Some("Open Source Acknowledgments")
        );
        assert_eq!(
            about.intent(&shown, Action::Acknowledgments),
            Some(Intent::AcknowledgmentsExpander)
        );
        for absent in [Action::Chromium, Action::Feedback] {
            assert_eq!(about.intent(&shown, absent), None);
            assert_eq!(details.label(absent), None);
        }
        let copy = about.begin_copy(&shown).unwrap();
        assert_eq!(about.copy_text(&copy), Some(expected));
    }
}

#[test]
fn retries_reject_duplicate_and_delayed_replies_without_consuming_authority() {
    let mut about = About::default();
    let shown = about.present(windows()).unwrap();
    let first = about.begin_copy(&shown).unwrap();
    assert!(about.begin_copy(&shown).is_none());
    assert_eq!(about.status(&shown), None);
    assert!(about.complete_copy(&first, CopyOutcome::Failed));
    assert!(about.copy_text(&first).is_none());
    assert!(!about.complete_copy(&first, CopyOutcome::Copied));
    let retry = about.begin_copy(&shown).unwrap();
    assert!(!about.complete_copy(&first, CopyOutcome::Copied));
    assert_eq!(
        about.status(&shown),
        Some("Couldn’t copy. Select the version text and press Ctrl+C.")
    );
    assert!(about.complete_copy(&retry, CopyOutcome::Copied));
    assert!(!about.complete_copy(&retry, CopyOutcome::Failed));
    assert_eq!(about.status(&shown), Some("Version information copied."));
    assert!(about.begin_copy(&shown).is_some());
}

#[test]
fn identical_windows_replacement_close_and_reopen_do_not_share_authority() {
    let mut a = About::default();
    let mut b = About::default();
    let old = a.present(windows()).unwrap();
    let other = b.present(windows()).unwrap();
    let stale = a.begin_copy(&old).unwrap();
    assert!(a.begin_copy(&other).is_none());
    assert_eq!(b.intent(&old, Action::Acknowledgments), None);
    let foreign = b.begin_copy(&other).unwrap();
    let current = a.present(windows()).unwrap();
    assert_eq!(a.intent(&old, Action::Acknowledgments), None);
    assert!(a.copy_text(&stale).is_none());
    let pending = a.begin_copy(&current).unwrap();
    assert!(!a.complete_copy(&stale, CopyOutcome::Copied));
    assert!(!a.complete_copy(&foreign, CopyOutcome::Copied));
    assert!(b.complete_copy(&foreign, CopyOutcome::Copied));
    a.clear();
    assert!(!a.complete_copy(&pending, CopyOutcome::Failed));
    let reopened = a.present(windows()).unwrap();
    assert!(a.begin_copy(&current).is_none());
    assert_eq!(a.status(&reopened), None);
    assert!(a.begin_copy(&reopened).is_some());
    assert!(!a.complete_copy(&pending, CopyOutcome::Copied));
    assert_eq!(b.status(&other), Some("Version information copied."));
}

#[test]
fn malformed_metadata_cannot_expand_the_three_lines_or_keep_a_pending_copy() {
    let mut about = About::default();
    for separator in ["\n", "\r", "\u{0085}", "\u{2028}", "\u{2029}", "\0"] {
        let bad = format!("1{separator}2");
        for host in [
            Host::Windows {
                version: &bad,
                chromium: "155.1",
                architecture: Architecture::Arm64,
            },
            Host::Windows {
                version: "1.2.3",
                chromium: &bad,
                architecture: Architecture::X64,
            },
            Host::Mac {
                display_name: &bad,
                version: None,
                chromium: None,
                feedback: false,
            },
            Host::Mac {
                display_name: "Aven",
                version: Some(&bad),
                chromium: None,
                feedback: false,
            },
            Host::Mac {
                display_name: "Aven",
                version: None,
                chromium: Some(&bad),
                feedback: false,
            },
        ] {
            let shown = about.present(windows()).unwrap();
            let copy = about.begin_copy(&shown).unwrap();
            assert_eq!(about.copy_text(&copy).unwrap().split('\n').count(), 3);
            assert!(about.present(host).is_none());
            assert!(!about.is_current(&shown));
            assert!(about.copy_text(&copy).is_none());
            assert!(!about.complete_copy(&copy, CopyOutcome::Copied));
            let fresh = about.present(windows()).unwrap();
            assert!(about.begin_copy(&fresh).is_some());
        }
    }
}
