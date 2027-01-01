//! Fixed guest-only General → Links → General → Profiles → Autofill → General journey. No browser effects.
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

fn present(view: &mut SettingsPanes, revision: u64) -> bool {
    let links = matches!(revision, 2 | 3);
    let autofill = matches!(revision, 12..=16);
    let profile = matches!(revision, 5..=11);
    let mut fixture: Value = serde_json::from_str(NAVIGATION).unwrap();
    let frame = &mut fixture[0]["frame"];
    frame.as_object_mut().unwrap().remove("back");
    frame["selected"] = json!(if links {
        6
    } else if autofill {
        5
    } else if profile {
        4
    } else {
        1
    });
    frame["revision"] = json!(revision);
    let navigation = serde_json::to_vec(frame).unwrap();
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
        let groups = general::groups(revision);
        view.present(
            revision,
            &navigation,
            Pane::General {
                revision,
                groups: groups.each_ref().map(Vec::as_slice),
                extra: Default::default(),
            },
        )
    }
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
    eidos::create_app(|| {
        let mut ui = Ui::new("Settings", "space.aven.linksprobe", 880., 720.);
        let step = Rc::new(Cell::new(Step::Snapshot(1)));
        let actions = step.clone();
        let sink = ui.host_intents();
        let view = SettingsPanes::mount(
            &mut ui,
            &id(1),
            PaneSessions {
                navigation: id(2),
                general: general::sessions(),
                links: id(6),
                profiles: id(7),
                autofill: id(8),
                shortcuts: id(9),
            },
            move |wire| {
                let expected = match actions.replace(Step::Retired) {
                    Step::Action(1) => Some((2, "1|6", "links", 2)),
                    Step::Action(2) => Some((6, "2|shift|0", "shift", 3)),
                    Step::Action(3) => Some((2, "3|1", "general", 4)),
                    Step::Action(4) => Some((2, "4|4", "profiles", 5)),
                    Step::Action(5) => Some((7, "5|folder|choose", "folder", 6)),
                    Step::Action(6) => Some((7, "6|ask|1", "ask", 7)),
                    Step::Action(7) => Some((7, "7|page|privacy", "privacy", 8)),
                    Step::Action(8) => Some((7, "8|engine|1", "engine", 9)),
                    Step::Action(9) => Some((7, "9|suggestions|1", "suggestions", 10)),
                    Step::Action(10) => Some((7, "10|manage|open", "manage", 11)),
                    Step::Action(11) => Some((2, "11|5", "autofill", 12)),
                    Step::Action(12) => Some((8, "12|passwordSuggestions|0", "suggestionsOff", 13)),
                    Step::Action(13) => Some((8, "13|page|passwords", "passwords", 14)),
                    Step::Action(14) => Some((8, "14|page|addresses", "addresses", 15)),
                    Step::Action(15) => Some((8, "15|page|payments", "payments", 16)),
                    Step::Action(16) => Some((2, "16|1", "general", 17)),
                    _ => None,
                };
                if let Some((session, suffix, marker, next)) = expected {
                    if wire == format!("1|{WINDOW}|{}|{suffix}", id(session).as_str()).as_bytes() {
                        if sink.send(marker) {
                            actions.set(Step::Snapshot(next));
                        }
                        return;
                    }
                }
                // A stale or malformed emission must also fail the final silence check.
                sink.send("unexpected");
            },
        )
        .expect("fixed synthetic Settings sessions");
        let view = RefCell::new(view);
        ui.on_snapshot(move |bytes| {
            let Step::Snapshot(n) = step.replace(Step::Retired) else {
                return Err("Unexpected Settings snapshot".into());
            };
            if bytes != n.to_string().as_bytes() || !present(&mut view.borrow_mut(), u64::from(n)) {
                return Err("Invalid Settings step".into());
            }
            if n < 17 {
                step.set(Step::Action(n));
            }
            Ok(())
        });
        ui
    })
}
