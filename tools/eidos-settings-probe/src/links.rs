//! Fixed guest-only General → Links → General journey. No browser effects.
#[path = "../../../platforms/desktop/settings-view/tests/support/general.rs"]
mod general;

use aven_settings_view::panes::{Pane, SettingsPanes};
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
    let mut fixture: Value = serde_json::from_str(NAVIGATION).unwrap();
    let frame = &mut fixture[0]["frame"];
    frame.as_object_mut().unwrap().remove("back");
    frame["selected"] = json!(if links { 6 } else { 1 });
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
            &id(2),
            general::sessions(),
            &id(6),
            move |wire| {
                let expected = match actions.replace(Step::Retired) {
                    Step::Action(1) => Some((2, "1|6", "links", 2)),
                    Step::Action(2) => Some((6, "2|shift|0", "shift", 3)),
                    Step::Action(3) => Some((2, "3|1", "general", 4)),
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
                sink.send("");
            },
        )
        .expect("fixed synthetic Settings sessions");
        let view = RefCell::new(view);
        ui.on_snapshot(move |bytes| {
            let Step::Snapshot(n) = step.replace(Step::Retired) else {
                return Err("Unexpected Settings snapshot".into());
            };
            if bytes != [b'0' + n] || !present(&mut view.borrow_mut(), u64::from(n)) {
                return Err("Invalid Settings step".into());
            }
            if n < 4 {
                step.set(Step::Action(n));
            }
            Ok(())
        });
        ui
    })
}
