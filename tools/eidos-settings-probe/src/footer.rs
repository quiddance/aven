//! Immutable samples shared by the two guest-only native hosts.
use aven_sidebar_view::footer::{Footer, FooterView, Platform, Space};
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

fn choices() -> [(&'static str, &'static str, &'static str); 2] {
    [
        (WORK, "Space Work", "\u{F04D}"),
        (HOME, "Space Home", "\u{F10A}"),
    ]
}

fn outer_label(mac: bool) -> &'static str {
    if mac {
        "View Library"
    } else {
        "Downloads"
    }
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
                "downloadsLabel":outer_label(mac),"newTabOnly":false,
                "spaces":choices().map(|(id, label, icon)| json!({"id":id, "label":label, "icon":icon}))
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

/// One idle frame per guest host. Transfer or destroy on the creating thread.
#[no_mangle]
pub extern "C" fn aven_footer_capture_create(platform: u32, state: u32) -> *mut Ui {
    let platform = match platform {
        1 => Platform::Mac,
        2 => Platform::Windows,
        _ => return std::ptr::null_mut(),
    };
    if state > 3 {
        return std::ptr::null_mut();
    }
    eidos::create_app(|| capture(platform, state, None))
}

/// Mac capture only. Preflight all Space presets, Books and plus before host transfer.
#[cfg(target_os = "macos")]
#[no_mangle]
pub extern "C" fn aven_footer_capture_create_with_tints(
    state: u32,
    primary: u32,
    secondary: u32,
) -> *mut Ui {
    if state > 3 {
        return std::ptr::null_mut();
    }
    eidos::create_app(|| {
        capture(
            Platform::Mac,
            state,
            Some((eidos::Color(primary), eidos::Color(secondary))),
        )
    })
}

fn capture(platform: Platform, state: u32, _tints: Option<(eidos::Color, eidos::Color)>) -> Ui {
    let mut ui = Ui::new("Footer", "space.aven.footercapture", 320., 44.);
    let intents = ui.host_intents();
    let emit = move |_| {
        intents.send(b"unexpected footer activation");
    };
    let view = match _tints {
        #[cfg(target_os = "macos")]
        Some((primary, secondary)) => {
            FooterView::mount_with_mac_templates(&mut ui, primary, secondary, emit)
        }
        _ => FooterView::mount(&mut ui, emit),
    };
    let spaces = choices().map(|(id, label, icon)| Space {
        id: id.into(),
        label: label.into(),
        icon: icon.into(),
    });
    assert!(view.apply(Some(Footer {
        window: WINDOW.into(),
        presentation: "AAAAAAAA-BBBB-CCCC-DDDD-000000000041".into(),
        platform,
        right: state & 2 != 0,
        selected: spaces[(state & 1) as usize].id.clone(),
        downloads_label: outer_label(platform == Platform::Mac).into(),
        spaces: spaces.into(),
        new_tab_only: false,
    })));
    eidos::on_cleanup(move || drop(view));
    ui
}

#[cfg(test)]
mod tests {
    use super::*;

    #[cfg(target_os = "macos")]
    #[test]
    fn tinted_capture_validates_state_and_transfers_ownership() {
        for state in 0..=4 {
            let root = aven_footer_capture_create_with_tints(state, 0x000000ff, 0x00000080);
            assert_eq!(root.is_null(), state == 4);
            // SAFETY: each successful factory call has exactly one owner on this thread.
            unsafe { eidos::eidos_ui_destroy(root) };
        }
    }

    #[test]
    fn footer_matrix_has_four_buttons_and_one_selected_space() {
        for (platform, state) in [(0, 0), (3, 0), (1, 4), (2, u32::MAX)] {
            assert!(aven_footer_capture_create(platform, state).is_null());
        }
        for (platform, layout) in [(1, Platform::Mac), (2, Platform::Windows)] {
            for state in 0..4 {
                let exported = aven_footer_capture_create(platform, state);
                assert!(!exported.is_null());
                // SAFETY: the fresh export is still on its creating thread.
                unsafe { eidos::eidos_ui_destroy(exported) };

                let mut expected = None;
                let root = eidos::create_app(|| {
                    let ui = capture(layout, state, None);
                    let nodes = ui.inspect();
                    let button = |label: &str| {
                        let mut matches = nodes.iter().filter(|node| node.label == label);
                        let id = matches.next().unwrap().id;
                        assert!(matches.next().is_none());
                        id
                    };
                    button(outer_label(platform == 1));
                    button("Create New");
                    let spaces = [button("Space Work"), button("Space Home")];
                    expected = Some(spaces[(state & 1) as usize]);
                    ui
                });
                assert!(!root.is_null());
                let mut commands = eidos::Commands::default();
                let mut selected = Vec::new();
                // SAFETY: create_app owns the scope. Copy IDs before releasing
                // the root once on this thread, with no intervening mutation.
                let updated = unsafe {
                    let updated = eidos::eidos_ui_updates(root, &mut commands);
                    if updated == 1 && commands.len != 0 {
                        for command in std::slice::from_raw_parts(commands.data, commands.len) {
                            if command.op == 35 && command.checked != 0 {
                                selected.push(command.id);
                            }
                        }
                    }
                    eidos::eidos_ui_destroy(root);
                    updated
                };
                assert_eq!(updated, 1);
                assert_eq!(selected, [expected.unwrap()]);
            }
        }
    }
}
