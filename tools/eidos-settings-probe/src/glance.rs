//! Windowless Glance fixture. Accept only the two actions in the scripted journey.
use aven_settings_view::glance::{GlanceHeader, Host};
use eidos::Ui;
use serde_json::json;
use std::{
    cell::{Cell, RefCell},
    rc::Rc,
};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";

fn token(revision: u64) -> String {
    format!("CCCCCCCC-AAAA-BBBB-DDDD-{revision:012}")
}

fn page(style: &str, rev: u64) -> Vec<u8> {
    let hint = if rev == 2 {
        "Connection is not secure"
    } else {
        ""
    };
    serde_json::to_vec(&json!({
        "version":1, "session":SESSION, "revision":rev, "profile":"Team", "canEdit":rev != 2,
        "address":{"version":1, "window":WINDOW, "token":token(rev), "label":"glance.invalid", "hint":hint},
        "promotion":{"version":1, "session":SESSION, "revision":rev, "style":style,
            "enabled":rev != 3, "current":0,
            "spaces":[{"name":"Work","enabled":rev != 1},{"name":"Other","enabled":true}]}
    })).unwrap()
}

#[derive(Clone, Copy)]
enum Step {
    Open,
    Edit,
    Refresh,
    Promote,
    Disabled,
    Clear,
    Retired,
}

#[no_mangle]
pub extern "C" fn aven_glance_probe_create(platform: u32) -> *mut Ui {
    let (host, style) = match platform {
        1 => (Host::Mac, "mac"),
        2 => (Host::Windows, "windows"),
        _ => return std::ptr::null_mut(),
    };
    eidos::create_app(|| {
        let mut ui = Ui::new("Glance", "space.aven.glanceprobe", 860., 60.);
        let step = Rc::new(Cell::new(Step::Open));
        let actions = step.clone();
        let results = ui.host_intents();
        let header = GlanceHeader::mount(&mut ui, host, WINDOW, SESSION, move |input| {
            let (expected, marker, next) = match actions.replace(Step::Retired) {
                Step::Edit => (
                    format!("1|{WINDOW}|{}|edit-current", token(1)),
                    "edit",
                    Step::Refresh,
                ),
                Step::Promote => (format!("1|{SESSION}|2|primary"), "promote", Step::Disabled),
                _ => {
                    results.send("unexpected action");
                    return;
                }
            };
            if input == expected.as_bytes() && results.send(marker) {
                actions.set(next);
            }
        })
        .expect("fixed Glance session");
        let header = RefCell::new(header);
        ui.on_snapshot(move |bytes| {
            let mut header = header.borrow_mut();
            let (rev, next) = match (step.replace(Step::Retired), bytes) {
                (Step::Open, b"1") => (1, Step::Edit),
                (Step::Refresh, b"2") => (2, Step::Promote),
                (Step::Disabled, b"3") => (3, Step::Clear),
                (Step::Clear, b"4") => {
                    header.apply(4, None);
                    return Ok(());
                }
                _ => return Err("Unexpected Glance step".into()),
            };
            if !header.apply(rev, Some(&page(style, rev))) {
                return Err("Glance header rejected".into());
            }
            step.set(next);
            Ok(())
        });
        ui
    })
}
