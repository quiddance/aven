//! Fixed guest-only Settings journeys. No browser effects.
#[path = "../../../platforms/desktop/settings-view/tests/support/general.rs"]
mod general;

use aven_settings_view::panes::{Pane, PaneSessions, SettingsPanes};
use eidos::Ui;
use general::id;
use serde_json::{json, Value};
use std::{
    cell::{Cell, RefCell},
    rc::Rc,
};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const NAVIGATION: &str =
    include_str!("../../../platforms/desktop/settings-view/tests/fixtures/navigation-v1.json");

fn navigation(windows: bool, revision: u64, selected: u8) -> Vec<u8> {
    let mut fixture: Value = serde_json::from_str(NAVIGATION).unwrap();
    let frame = &mut fixture[usize::from(windows)]["frame"];
    frame.as_object_mut().unwrap().remove("back");
    frame["selected"] = json!(selected);
    frame["revision"] = json!(revision);
    serde_json::to_vec(frame).unwrap()
}

fn present(view: &mut SettingsPanes, revision: u64) -> bool {
    let links = matches!(revision, 2 | 3);
    let autofill = matches!(revision, 12..=16);
    let profile = matches!(revision, 5..=11);
    let navigation = navigation(
        false,
        revision,
        if links {
            6
        } else if autofill {
            5
        } else if profile {
            4
        } else {
            1
        },
    );
    if links {
        let frame = serde_json::to_vec(&json!({
            "version": 1, "window": WINDOW, "session": id(6).as_str(), "revision": revision,
            "style": "mac", "openGlance": true, "global": false, "modifier": true,
            "external": true, "archive": 6, "hover": "shift", "shift": revision == 2, "pinned": true
        }))
        .unwrap();
        view.present(
            revision,
            &navigation,
            Pane::Links {
                revision,
                frame: &frame,
            },
        )
    } else if profile {
        let frame = serde_json::to_vec(&json!({
            "version": 1, "window": WINDOW, "session": id(7).as_str(), "revision": revision,
            "style": "mac", "ask": revision >= 7, "folder":"Downloads", "pages":true,
            "engines": ["Local", "Reference"], "selected": u8::from(revision >= 9),
            "suggestions": revision >= 10, "manage": true
        }))
        .unwrap();
        view.present(
            revision,
            &navigation,
            Pane::Profiles {
                revision,
                frame: &frame,
            },
        )
    } else if autofill {
        let frame = serde_json::to_vec(&json!({
            "version":1,"window":WINDOW,"session":id(8).as_str(),"revision":revision,"style":"mac",
            "passwordSuggestions":{"checked":revision==12,"enabled":true},
            "offerToSavePasswords":{"checked":false,"enabled":true},
            "automaticSignIn":{"checked":true,"enabled":true},
            "fillAddresses":{"checked":false,"enabled":false},
            "fillPaymentMethods":{"checked":false,"enabled":true}, "managers":true
        }))
        .unwrap();
        view.present(
            revision,
            &navigation,
            Pane::Autofill {
                revision,
                frame: &frame,
            },
        )
    } else {
        present_general(view, revision, &navigation)
    }
}

fn present_general(view: &mut SettingsPanes, revision: u64, navigation: &[u8]) -> bool {
    let groups = general::groups(revision);
    view.present(
        revision,
        navigation,
        Pane::General {
            revision,
            groups: groups.each_ref().map(Vec::as_slice),
            extra: Default::default(),
        },
    )
}

fn present_shortcuts(view: &mut SettingsPanes, revision: u64, windows: bool) -> bool {
    if matches!(revision, 6 | 12) {
        return present_general(view, revision, &navigation(windows, revision, 1));
    }
    if (7..=11).contains(&revision) {
        let mut frame = json!({
            "version": 1, "window": WINDOW, "session": id(10).as_str(), "revision": revision,
            "style": if windows { "windows" } else { "mac" },
            "ads": revision == 7, "trackers": revision <= 8, "enabled": !matches!(revision, 9 | 10)
        });
        if revision == 11 {
            frame["exceptions"] =
                json!([{"host":"example.test","allowAds":true,"allowTrackers":false}]);
        }
        if matches!(revision, 9 | 10) {
            let retry = revision == 10;
            frame["diagnostics"] = json!({"enabled":retry,"paused":false,"retry":retry});
            if retry {
                frame["diagnostics"]["warning"] = json!("Try again");
            }
        }
        return view.present(
            revision,
            &navigation(windows, revision, 3),
            Pane::Protection {
                revision,
                frame: &serde_json::to_vec(&frame).unwrap(),
            },
        );
    }
    let disabled = revision == 3;
    let binding = if disabled {
        ""
    } else if windows {
        "Ctrl+T"
    } else {
        "⌘T"
    };
    // At step four another, filtered-out command still has an override.
    let frame = serde_json::to_vec(&json!({
        "version": 1, "window": WINDOW, "session": id(9).as_str(), "revision": revision,
        "style": if windows { "windows" } else { "mac" }, "customized": revision >= 3,
        "rows": [{"category":"Tabs & Pins","title":"New Tab…","binding":binding,
                  "detail":"","customized":disabled}]
    }))
    .unwrap();
    view.present(
        revision,
        &navigation(windows, revision, 9),
        Pane::Shortcuts {
            revision,
            frame: &frame,
        },
    )
}

#[derive(Clone, Copy)]
enum Step {
    Snapshot(u8),
    Action(u8),
    Retired,
}

/// Transfer or destroy the returned non-null root exactly once on its creating thread.
#[no_mangle]
pub extern "C" fn aven_links_probe_create() -> *mut Ui {
    create(
        "space.aven.linksprobe",
        &[
            (2, "1|6", "links"),
            (6, "2|shift|0", "shift"),
            (2, "3|1", "general"),
            (2, "4|4", "profiles"),
            (7, "5|folder|choose", "folder"),
            (7, "6|ask|1", "ask"),
            (7, "7|page|privacy", "privacy"),
            (7, "8|engine|1", "engine"),
            (7, "9|suggestions|1", "suggestions"),
            (7, "10|manage|open", "manage"),
            (2, "11|5", "autofill"),
            (8, "12|passwordSuggestions|0", "suggestionsOff"),
            (8, "13|page|passwords", "passwords"),
            (8, "14|page|addresses", "addresses"),
            (8, "15|page|payments", "payments"),
            (2, "16|1", "general"),
        ],
        present,
        false,
    )
}

/// Fixed synthetic data, with no access to live preferences or native key capture.
#[no_mangle]
pub extern "C" fn aven_shortcuts_probe_create(platform: u32) -> *mut Ui {
    if !matches!(platform, 1 | 2) {
        return std::ptr::null_mut();
    }
    create(
        "space.aven.shortcutsprobe",
        if platform == 2 {
            &WINDOWS_JOURNEY
        } else {
            &MAC_JOURNEY
        },
        move |view, n| present_shortcuts(view, n, platform == 2),
        false,
    )
}

const MAC_JOURNEY: [StepAction; 11] = shortcut_journey("9|shareDiagnostics|1");
const WINDOWS_JOURNEY: [StepAction; 11] = shortcut_journey("9|localDiagnostics|1");
type StepAction = (u8, &'static str, &'static str);

const fn shortcut_journey(diagnostics: &'static str) -> [StepAction; 11] {
    [
        (9, "1|record|0", "record"),
        (9, "2|disable|0", "disable"),
        (9, "3|reset|0", "reset"),
        (9, "4|resetAll|confirm", "confirm"),
        (2, "5|1", "general"),
        (2, "6|3", "privacy"),
        (10, "7|ads|0", "ads"),
        (10, "8|trackers|0", "trackers"),
        (10, diagnostics, "diagnostics"),
        (10, "10|retry|1", "retry"),
        (2, "11|1", "general"),
    ]
}

/// Synthetic profile selection and preference changes in the same Settings root.
#[no_mangle]
pub extern "C" fn aven_profiles_probe_create(platform: u32) -> *mut Ui {
    if !matches!(platform, 1 | 2) {
        return std::ptr::null_mut();
    }
    create(
        "space.aven.profilesprobe",
        &[
            (11, "1|select|1", "other"),
            (7, "2|ask|0", "ask"),
            (11, "3|select|0", "original"),
            (2, "4|1", "general"),
        ],
        move |view, n| present_profiles(view, n, platform == 2),
        true,
    )
}

fn present_profiles(view: &mut SettingsPanes, revision: u64, windows: bool) -> bool {
    if revision == 5 {
        return present_general(view, revision, &navigation(windows, revision, 1));
    }
    let second = matches!(revision, 2 | 3);
    let style = if windows { "windows" } else { "mac" };
    let header = serde_json::to_vec(&json!({
        "version":1,"window":WINDOW,"session":id(11).as_str(),"revision":revision,"style":style,
        "profiles":["Test","Test"],"selected":u8::from(second),
        "spaces":if second {0} else {2},"canRemove":true
    }))
    .unwrap();
    let body = serde_json::to_vec(&json!({
        "version":1,"window":WINDOW,"session":id(7).as_str(),"revision":revision,"style":style,
        "ask":revision == 2,"folder":if second {"Second folder"} else {"First folder"}
    }))
    .unwrap();
    view.present(
        revision,
        &navigation(windows, revision, 4),
        Pane::ManagedProfiles {
            revision,
            header: &header,
            frame: &body,
        },
    )
}

fn create(
    name: &'static str,
    journey: &'static [StepAction],
    present: impl Fn(&mut SettingsPanes, u64) -> bool + 'static,
    profiles: bool,
) -> *mut Ui {
    eidos::create_app(move || {
        let mut ui = Ui::new("Settings", name, 880., 720.);
        let step = Rc::new(Cell::new(Step::Snapshot(1)));
        let actions = step.clone();
        let sink = ui.host_intents();
        let sessions = PaneSessions {
            navigation: id(2),
            general: general::sessions(),
            links: id(6),
            profiles: id(7),
            autofill: id(8),
            shortcuts: id(9),
            protection: id(10),
        };
        let emit = move |wire: &[u8]| {
            if let Step::Action(n) = actions.replace(Step::Retired) {
                let (session, suffix, marker) = journey[usize::from(n - 1)];
                if wire == format!("1|{WINDOW}|{}|{suffix}", id(session).as_str()).as_bytes() {
                    if sink.send(marker) {
                        actions.set(Step::Snapshot(n + 1));
                    }
                    return;
                }
            }
            // A stale or malformed emission must also fail the final silence check.
            sink.send("unexpected");
        };
        let view = if profiles {
            SettingsPanes::mount_with_profile_picker(
                &mut ui,
                &id(1),
                sessions,
                &id(11),
                |_, _, _| None,
                emit,
            )
        } else {
            SettingsPanes::mount_with_validators(
                &mut ui,
                &id(1),
                sessions,
                None,
                None,
                Some(Rc::new(|_, _| {
                    panic!("Unexpected synthetic site submission")
                })),
                emit,
            )
        }
        .expect("fixed synthetic Settings sessions");
        let view = RefCell::new(view);
        ui.on_snapshot(move |bytes| {
            let Step::Snapshot(n) = step.replace(Step::Retired) else {
                return Err("Unexpected Settings snapshot".into());
            };
            if bytes != n.to_string().as_bytes() || !present(&mut view.borrow_mut(), u64::from(n)) {
                return Err("Invalid Settings step".into());
            }
            if usize::from(n) <= journey.len() {
                step.set(Step::Action(n));
            }
            Ok(())
        });
        ui
    })
}
