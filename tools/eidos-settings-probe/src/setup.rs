//! Isolated Getting Started controls, with no browser, settings or OS authority.
use aven_settings_view::{
    default_browser::SetupDefaultBrowser,
    setup::{SetupBlocking, SetupSearch},
};
use eidos::{signal, Bytes, Ui};
use serde_json::json;
use std::{cell::RefCell, sync::OnceLock};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const WIDTH: f32 = 460.;
struct Sample {
    frame: String,
    event: String,
}
struct Fixture {
    session: String,
    page: u32,
    samples: [Sample; 3],
}

fn fixture(platform: u32, page: u32) -> Option<&'static Fixture> {
    static CASES: [OnceLock<Fixture>; 6] = [const { OnceLock::new() }; 6];
    if !(1..=2).contains(&platform) || !(1..=3).contains(&page) {
        return None;
    }
    let slot = ((platform - 1) * 3 + page - 1) as usize;
    Some(CASES[slot].get_or_init(|| {
        let session = format!("AAAAAAAA-BBBB-CCCC-DDDD-00000000008{slot}");
        let mac = platform == 1;
        let samples = std::array::from_fn(|index| {
            let revision = index + 1;
            let mut frame = json!({"version":1,"window":WINDOW,"session":session,
                "revision":revision,"style":if mac {"mac"} else {"windows"}});
            let action = match page {
                1 => {
                    frame["ads"] = json!(index == 0);
                    frame["trackers"] = json!(index < 2);
                    frame["enabled"] = json!(mac || index < 2);
                    ["setupAds|0", "setupTrackers|0", ""][index]
                }
                2 => {
                    let open = index == 0 || (!mac && index == 1);
                    frame["canOpen"] = json!(open);
                    frame["status"] = json!(if index == 2 { "both" } else { "neither" });
                    if !mac && index == 1 {
                        frame["report"] = json!("launchFailed");
                    }
                    if open {
                        "setupDefault|open"
                    } else {
                        ""
                    }
                }
                _ => {
                    frame["engines"] = json!([
                        {"name":"DuckDuckGo","keyword":"duckduckgo.com"},
                        {"name":"Google","keyword":"google.com"},
                        {"name":"Microsoft Bing","keyword":"bing.com"},
                        {"name":"Brave","keyword":"search.brave.com"},
                        {"name":"Ecosia","keyword":"ecosia.org"}
                    ]);
                    frame["selected"] = json!([0, 2, 1][index]);
                    ["setupSearch|2", "setupSearch|1", ""][index]
                }
            };
            let event = if action.is_empty() {
                String::new()
            } else {
                format!("1|{WINDOW}|{session}|{revision}|{action}")
            };
            Sample {
                frame: frame.to_string(),
                event,
            }
        });
        Fixture {
            session,
            page,
            samples,
        }
    }))
}

/// Static borrowed samples, including an empty final withdrawal.
#[no_mangle]
pub extern "C" fn aven_setup_probe_sample(
    platform: u32,
    page: u32,
    step: u32,
    event: u32,
) -> Bytes {
    let Some(case) = fixture(platform, page) else {
        return Bytes::default();
    };
    if !(1..=3).contains(&step) || event > 1 {
        return Bytes::default();
    }
    let sample = &case.samples[(step - 1) as usize];
    let text = if event == 1 {
        &sample.event
    } else {
        &sample.frame
    };
    Bytes {
        data: text.as_ptr(),
        len: text.len(),
    }
}

type Apply = Box<dyn FnMut(u64, Option<&[u8]>) -> bool>;

fn mount(
    ui: &mut Ui,
    case: &'static Fixture,
    emit: impl Fn(&[u8]) + 'static,
) -> impl Fn(&[u8]) -> Result<(), String> {
    let session = &case.session;
    let apply: Apply = match case.page {
        1 => {
            let mut view = SetupBlocking::mount(ui, WINDOW, session, signal(WIDTH), emit).unwrap();
            Box::new(move |revision, bytes| view.apply(revision, bytes))
        }
        2 => {
            let mut view = SetupDefaultBrowser::mount(ui, WINDOW, session, emit).unwrap();
            Box::new(move |revision, bytes| view.apply(revision, bytes))
        }
        _ => {
            let mut view = SetupSearch::mount(ui, WINDOW, session, emit).unwrap();
            Box::new(move |revision, bytes| view.apply(revision, bytes))
        }
    };
    let state = RefCell::new((0usize, apply));
    move |bytes| {
        let (index, apply) = &mut *state.borrow_mut();
        let revision = *index as u64 + 1;
        let expected = case.samples.get(*index);
        let clear = bytes.is_empty() && *index == case.samples.len();
        let valid = expected.is_some_and(|sample| sample.frame.as_bytes() == bytes);
        let accepted = apply(revision, valid.then_some(bytes));
        if clear || (valid && accepted) {
            *index += 1;
            Ok(())
        } else {
            *index = case.samples.len() + 1;
            Err("Unexpected setup sample".into())
        }
    }
}

/// Transfer to one host or destroy once on the creating thread.
#[no_mangle]
pub extern "C" fn aven_setup_probe_create(platform: u32, page: u32) -> *mut Ui {
    let Some(case) = fixture(platform, page) else {
        return std::ptr::null_mut();
    };
    eidos::create_app(|| {
        let mut ui = Ui::new("Getting Started", "space.aven.setupprobe", WIDTH, 400.);
        let intents = ui.host_intents();
        let receive = mount(&mut ui, case, move |wire| {
            intents.send(wire);
        });
        ui.on_snapshot(receive);
        ui
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use eidos::{eidos_ui_destroy, eidos_ui_event, eidos_ui_snapshot};
    use std::rc::Rc;

    #[test]
    fn synthetic_setup_actions_are_scoped_and_retire_on_clear() {
        for (host, page) in [(0, 1), (3, 1), (1, 0), (2, 4)] {
            assert!(aven_setup_probe_create(host, page).is_null());
            assert_eq!(aven_setup_probe_sample(host, page, 1, 0).len, 0);
        }
        for host in 1..=2 {
            for page in 1..=3 {
                let case = fixture(host, page).unwrap();
                for (index, sample) in case.samples.iter().enumerate() {
                    let events = Rc::new(RefCell::new(Vec::new()));
                    let output = events.clone();
                    let mut target = None;
                    let root = eidos::create_app(|| {
                        let mut ui = Ui::new("Setup", "space.aven.synthetic", WIDTH, 400.);
                        let receive = mount(&mut ui, case, move |wire| {
                            output.borrow_mut().push(wire.to_vec());
                        });
                        for step in &case.samples[..=index] {
                            receive(step.frame.as_bytes()).unwrap();
                        }
                        ui.on_snapshot(receive);
                        let controls = ui.inspect();
                        target = controls
                            .iter()
                            .find(|n| match page {
                                1 => {
                                    n.kind == 11
                                        && n.label
                                            == if index == 0 {
                                                "Block ads"
                                            } else {
                                                "Block trackers"
                                            }
                                }
                                2 => n.label == "Make Aven Default…",
                                _ => {
                                    n.kind == 20
                                        && n.text.starts_with(if index == 0 {
                                            "Microsoft Bing"
                                        } else {
                                            "Google"
                                        })
                                }
                            })
                            .map(|n| n.id);
                        ui
                    });
                    assert!(!root.is_null());
                    // SAFETY: this thread owns the fresh root and static samples.
                    // Release the root before asserting on copied results.
                    let (applied, replay) = unsafe {
                        let kind = if page == 1 { 2 } else { 0 };
                        // On Mac both switches remain enabled on the final frame.
                        // Retain that untouched control to exercise withdrawal.
                        if let Some(id) = target.filter(|_| !(host == 1 && page == 1 && index == 2))
                        {
                            let checked = u8::from(page == 1 && index == 2);
                            eidos_ui_event(root, id, kind, Bytes::default(), checked);
                        }
                        let applied = (index as u32 + 2..=4).all(|step| {
                            eidos_ui_snapshot(root, aven_setup_probe_sample(host, page, step, 0))
                                == 1
                        });
                        if let Some(id) = target {
                            eidos_ui_event(root, id, kind, Bytes::default(), u8::from(page == 1));
                        }
                        let replay =
                            eidos_ui_snapshot(root, aven_setup_probe_sample(host, page, 1, 0));
                        eidos_ui_destroy(root);
                        (applied, replay)
                    };
                    assert!(applied);
                    assert_eq!(replay, 0);
                    assert_eq!(target.is_some(), !(page == 2 && index == 2));
                    if sample.event.is_empty() {
                        assert!(events.borrow().is_empty());
                    } else {
                        assert_eq!(*events.borrow(), [sample.event.as_bytes()]);
                    }
                }
            }
        }
    }
}
