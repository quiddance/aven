//! Immutable samples shared by the two guest-only native hosts.
use aven_toolbar_view::Host;
use eidos::{Bytes, Ui};
use serde_json::{json, Value};
use std::sync::OnceLock;

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000000";
const WORK: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const HOME: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000012";

#[no_mangle]
pub extern "C" fn aven_footer_probe_create(platform: u32) -> *mut Ui {
    let host = match platform {
        1 => Host::Mac,
        2 => Host::Windows,
        _ => return std::ptr::null_mut(),
    };
    eidos::create_app(|| {
        let mut ui = Ui::new("Footer", "space.aven.footerprobe", 1080., 670.);
        aven_desktop_view::mount_window_with_toolbar(&mut ui, WINDOW.into(), host)
            .expect("known synthetic window");
        ui
    })
}

struct Sample {
    frame: String,
    event: String,
}

fn samples(mac: bool) -> [Sample; 5] {
    let window =
        include_str!("../../../platforms/desktop/desktop-view/tests/fixtures/window-v1.jsonl");
    let toolbar =
        include_str!("../../../platforms/desktop/toolbar-view/tests/fixtures/toolbar-v1.jsonl");
    let outer = if mac { "libraryDownloads" } else { "downloads" };
    let actions = [outer, "create", &format!("select|{HOME}"), "", ""];
    std::array::from_fn(|index| {
        let revision = index + 1;
        let mut frame: Value = serde_json::from_str(window.lines().next().unwrap()).unwrap();
        frame["revision"] = json!(revision);
        let token = format!("AAAAAAAA-BBBB-CCCC-DDDD-00000000004{revision}");
        let content = &mut frame["content"];
        if index == 4 {
            *content = Value::Null;
        } else {
            content["commands"] = Value::Null;
            content["sidebar_token"] = json!(token);
            content["heading"] = json!({"name":"Work", "icon":"\u{F04D}", "collapsed":false});
            content["toolbar"] =
                serde_json::from_str(&toolbar.lines().nth(index).unwrap().replace(WORK, WINDOW))
                    .unwrap();
            if index > 0 {
                content["find"]["state"]
                    .as_object_mut()
                    .unwrap()
                    .remove("replace_query");
            }
            if index >= 2 {
                // Exercise the same controls after growing from one to 64 tab rows.
                let rows = content["sidebar"]["rows"].as_array_mut().unwrap();
                for i in 2..=64 {
                    rows.push(json!({"regular":{"tab":{
                        "id":format!("AAAAAAAA-BBBB-CCCC-DDDD-00000011{i:04}"),
                        "title":format!("Page {i}"),"active":false,"selected":false
                    }}}));
                }
            }
            content["footer"] = json!({
                "style":if mac {"mac"} else {"windows"}, "width":320, "right":index == 1,
                "downloadsLabel":if mac {"View Library"} else {"Downloads"},"newTabOnly":false,
                "spaces":[{"id":WORK,"label":"Space Work","icon":"\u{F04D}"},
                          {"id":HOME,"label":"Space Home","icon":"\u{F10A}"}]
            });
        }
        let action = actions[index];
        let event = if action.is_empty() {
            String::new()
        } else {
            json!({"version":1,"window":WINDOW,"space":WORK,"revision":revision,
                "kind":"footer","payload":format!("1|{WINDOW}|{WORK}|{token}|{action}")})
            .to_string()
        };
        Sample {
            frame: frame.to_string(),
            event,
        }
    })
}

/// Return bytes with process lifetime. Samples 1–3 expect an action, 4 is
/// retained for replay after 5 clears the entire window.
#[no_mangle]
pub extern "C" fn aven_footer_probe_sample(platform: u32, step: u32, event: u32) -> Bytes {
    static MAC: OnceLock<[Sample; 5]> = OnceLock::new();
    static WINDOWS: OnceLock<[Sample; 5]> = OnceLock::new();
    let slot = match platform {
        1 => &MAC,
        2 => &WINDOWS,
        _ => return Bytes::default(),
    };
    if !(1..=5).contains(&step) || event > 1 {
        return Bytes::default();
    }
    let sample = &slot.get_or_init(|| samples(platform == 1))[(step - 1) as usize];
    let data = if event == 1 {
        &sample.event
    } else {
        &sample.frame
    };
    Bytes {
        data: data.as_ptr(),
        len: data.len(),
    }
}
