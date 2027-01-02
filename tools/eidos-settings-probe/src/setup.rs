//! Isolated Getting Started controls, with no browser, settings or OS authority.
use aven_settings_view::{
    default_browser::SetupDefaultBrowser,
    setup::{Page, SetupBlocking, SetupPage, SetupReady, SetupSearch, SetupTour},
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
    navigation: Option<String>,
    session: String,
    page: u32,
    samples: [Sample; 3],
}

fn fixture(platform: u32, page: u32) -> Option<&'static Fixture> {
    samples(platform, page, false)
}

// These pages have a single session for the body and footer. The three
// samples are independent presentations, not a simulation of persistence.
fn final_pages(platform: u32, page: u32) -> Option<&'static Fixture> {
    static CASES: [OnceLock<Fixture>; 5] = [const { OnceLock::new() }; 5];
    let slot = match (platform, page) {
        (1, 5..=6) => page - 5,
        (2, 5..=7) => page - 3,
        _ => return None,
    };
    Some(CASES[slot as usize].get_or_init(|| {
        let mac = platform == 1;
        let session = format!("AAAAAAAA-BBBB-CCCC-DDDD-00000000011{slot}");
        let samples = std::array::from_fn(|index| {
            let revision = index + 1;
            let mut frame = json!({"version":1,"window":WINDOW,"session":session,
                "revision":revision,"style":if mac {"mac"} else {"windows"}});
            let action = if page == 5 {
                if mac {
                    if index < 2 {
                        frame["reporting"] = json!(index == 0);
                    }
                    ["setupReporting|0", "setupReady|tour", "setupReady|finish"][index]
                } else {
                    ["setupReady|tour", "setupReady|finish", "setupReady|tour"][index]
                }
            } else {
                frame["lesson"] = json!(["spaces", "commandBar", "glance"][index]);
                frame["replay"] = json!(page == 7);
                if mac && index == 1 {
                    frame["shortcut"] = json!("⌘T");
                }
                match (page, index) {
                    (7, 0) => "setupTour|skip",
                    (_, 0) => "setupTour|next",
                    (_, 1) => "setupTour|back",
                    _ if mac => "setupTour|skip",
                    _ => "setupTour|finish",
                }
            };
            Sample {
                frame: frame.to_string(),
                event: format!("1|{WINDOW}|{session}|{revision}|{action}"),
            }
        });
        Fixture {
            navigation: None,
            session,
            page,
            samples,
        }
    }))
}

fn samples(platform: u32, page: u32, composed: bool) -> Option<&'static Fixture> {
    if composed && page >= 5 {
        return final_pages(platform, page);
    }
    static CASES: [OnceLock<Fixture>; 12] = [const { OnceLock::new() }; 12];
    if !(1..=2).contains(&platform) || !(1..=3).contains(&page) {
        return None;
    }
    let slot = ((platform - 1) * 3 + page - 1) as usize;
    Some(CASES[slot + 6 * usize::from(composed)].get_or_init(|| {
        let series = if composed { 9 } else { 8 };
        let session = format!("AAAAAAAA-BBBB-CCCC-DDDD-0000000000{series}{slot}");
        let navigation = composed.then(|| format!("AAAAAAAA-BBBB-CCCC-DDDD-00000000010{slot}"));
        let mac = platform == 1;
        let samples = std::array::from_fn(|index| {
            let revision = index + 1;
            let mut frame = json!({"version":1,"window":WINDOW,"session":session,
                "revision":revision,"style":if mac {"mac"} else {"windows"}});
            let action = match page {
                1 => {
                    frame["ads"] = json!(index == 0);
                    frame["trackers"] = json!(composed || index < 2);
                    frame["enabled"] = json!(composed || mac || index < 2);
                    ["setupAds|0", "setupTrackers|0", ""][index]
                }
                2 => {
                    let open = index == 0 || ((composed || !mac) && index == 1);
                    frame["canOpen"] = json!(open);
                    frame["status"] = json!(if index == 2 { "both" } else { "neither" });
                    if !composed && !mac && index == 1 {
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
                    frame["selected"] = json!(if composed && index == 2 {
                        2
                    } else {
                        [0, 2, 1][index]
                    });
                    ["setupSearch|2", "setupSearch|1", ""][index]
                }
            };
            let mut frame = frame.to_string();
            let (session, action) = if let Some(nav) = &navigation {
                let (name, actions) = match page {
                    1 => ("blocking", [None, Some("back"), Some("skip")]),
                    2 => ("defaultBrowser", [Some("next"), None, Some("next")]),
                    _ => ("search", [None, Some("save"), Some("back")]),
                };
                let controls = json!({"version":1,"window":WINDOW,"session":nav,
                    "revision":revision,"style":if mac {"mac"} else {"windows"},
                    "page":name,"isDefault":page == 2 && index == 2});
                frame.push('\n');
                frame.push_str(&controls.to_string());
                if let Some(verb) = actions[index] {
                    (nav, format!("setupNavigation|{verb}"))
                } else {
                    (&session, action.to_owned())
                }
            } else {
                (&session, action.to_owned())
            };
            let event = if action.is_empty() {
                String::new()
            } else {
                format!("1|{WINDOW}|{session}|{revision}|{action}")
            };
            Sample { frame, event }
        });
        Fixture {
            navigation,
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
    sample(fixture(platform, page), step, event)
}

#[no_mangle]
pub extern "C" fn aven_setup_page_sample(platform: u32, page: u32, step: u32, event: u32) -> Bytes {
    sample(samples(platform, page, true), step, event)
}

fn sample(case: Option<&'static Fixture>, step: u32, event: u32) -> Bytes {
    let Some(case) = case else {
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
    let apply: Apply = if let Some(nav) = &case.navigation {
        let page = match case.page {
            1 => Page::Blocking,
            2 => Page::DefaultBrowser,
            _ => Page::Search,
        };
        // The Windows scroll panel has 28-unit side margins. Mac does
        // not use the row width for its switches.
        let mut view = SetupPage::mount(
            ui,
            WINDOW,
            session,
            nav,
            page,
            signal(WIDTH - 56.),
            signal(WIDTH),
            emit,
        )
        .unwrap();
        Box::new(move |revision, bytes| {
            let mut parts = bytes
                .into_iter()
                .flat_map(|frame| frame.split(|b| *b == b'\n'));
            view.apply(revision, parts.next(), parts.next())
        })
    } else {
        match case.page {
            1 => {
                let mut view =
                    SetupBlocking::mount(ui, WINDOW, session, signal(WIDTH), emit).unwrap();
                Box::new(move |revision, bytes| view.apply(revision, bytes))
            }
            2 => {
                let mut view = SetupDefaultBrowser::mount(ui, WINDOW, session, emit).unwrap();
                Box::new(move |revision, bytes| view.apply(revision, bytes))
            }
            5 => {
                let mut view = SetupReady::mount(ui, WINDOW, session, signal(WIDTH), emit).unwrap();
                Box::new(move |revision, bytes| view.apply(revision, bytes))
            }
            6 | 7 => {
                let mut view = SetupTour::mount(ui, WINDOW, session, signal(WIDTH), emit).unwrap();
                Box::new(move |revision, bytes| view.apply(revision, bytes))
            }
            _ => {
                let mut view = SetupSearch::mount(ui, WINDOW, session, emit).unwrap();
                Box::new(move |revision, bytes| view.apply(revision, bytes))
            }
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
    create(fixture(platform, page))
}

/// Transfer one composed page to a host or destroy once on this thread.
#[no_mangle]
pub extern "C" fn aven_setup_page_create(platform: u32, page: u32) -> *mut Ui {
    create(samples(platform, page, true))
}

fn create(case: Option<&'static Fixture>) -> *mut Ui {
    let Some(case) = case else {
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
        matrix(false);
    }

    #[test]
    fn composed_setup_actions_consume_both_grants_and_retire_on_clear() {
        matrix(true);
    }

    fn matrix(composed: bool) {
        let factory: extern "C" fn(u32, u32) -> *mut Ui = if composed {
            aven_setup_page_create
        } else {
            aven_setup_probe_create
        };
        let read: extern "C" fn(u32, u32, u32, u32) -> Bytes = if composed {
            aven_setup_page_sample
        } else {
            aven_setup_probe_sample
        };
        for (host, page) in [(0, 1), (3, 1), (1, 0), (2, 4)] {
            assert!(factory(host, page).is_null());
            assert_eq!(read(host, page, 1, 0).len, 0);
        }
        for host in 1..=2 {
            let last = if !composed {
                3
            } else if host == 1 {
                6
            } else {
                7
            };
            assert!(factory(host, last + 1).is_null());
            assert_eq!(read(host, last + 1, 1, 0).len, 0);
            for page in (1..=last).filter(|&p| p != 4) {
                let case = samples(host, page, composed).unwrap();
                for (index, sample) in case.samples.iter().enumerate() {
                    let events = Rc::new(RefCell::new(Vec::new()));
                    let output = events.clone();
                    let mut target = None;
                    let mut sibling = None;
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
                            .find(|n| {
                                if composed {
                                    match (page, index) {
                                        (1, 0) => n.kind == 11 && n.label == "Block ads",
                                        (1, 1) | (3, 2) => n.label == "Back",
                                        (1, 2) => n.label == "Skip Setup",
                                        (2, 0) => n.label == "Not Now",
                                        (2, 1) => n.label == "Make Aven Default…",
                                        (2, 2) => n.label == "Continue",
                                        (3, 0) => {
                                            n.kind == 20 && n.text.starts_with("Microsoft Bing")
                                        }
                                        (3, 1) => n.label == "Save and Continue",
                                        (5, 0) if host == 1 => {
                                            n.kind == 11 && n.label == "Share diagnostics with Aven"
                                        }
                                        (5, 1) if host == 1 => n.label == "Explore Aven",
                                        (5, 2) if host == 1 => n.label == "Start Browsing",
                                        (5, 1) => n.label == "Start Browsing",
                                        (5, _) => n.label == "Take a Tour",
                                        (6, 0) => n.label == "Continue",
                                        (7, 0) => n.label == "Close Tour",
                                        (6 | 7, 1) => n.label == "Back",
                                        (6, 2) if host == 1 => n.label == "Skip Setup",
                                        (6, 2) => n.label == "Start Browsing",
                                        (7, 2) => n.label == "Done",
                                        _ => unreachable!(),
                                    }
                                } else {
                                    match page {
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
                                    }
                                }
                            })
                            .map(|n| n.id);
                        if composed {
                            sibling = controls
                                .iter()
                                .find(|n| {
                                    Some(n.id) != target
                                        && matches!(
                                            n.label.as_str(),
                                            "Back"
                                                | "Skip Setup"
                                                | "Take a Tour"
                                                | "Start Browsing"
                                                | "Continue"
                                        )
                                })
                                .map(|n| n.id);
                        }
                        ui
                    });
                    assert!(!root.is_null());
                    // SAFETY: this thread owns the fresh root and static samples.
                    // Release the root before asserting on copied results.
                    let (applied, replay) = unsafe {
                        let kind = if (page == 1 && (!composed || index == 0))
                            || (host == 1 && page == 5 && index == 0)
                        {
                            2
                        } else {
                            0
                        };
                        // On Mac both switches remain enabled on the final frame.
                        // Retain that untouched control to exercise withdrawal.
                        if let Some(id) =
                            target.filter(|_| composed || !(host == 1 && page == 1 && index == 2))
                        {
                            let checked = u8::from(page == 1 && index == 2);
                            eidos_ui_event(root, id, kind, Bytes::default(), checked);
                        }
                        if let Some(id) = sibling {
                            eidos_ui_event(root, id, 0, Bytes::default(), 0);
                        }
                        let applied = (index as u32 + 2..=4)
                            .all(|step| eidos_ui_snapshot(root, read(host, page, step, 0)) == 1);
                        if let Some(id) = target {
                            eidos_ui_event(root, id, kind, Bytes::default(), u8::from(page == 1));
                        }
                        let replay = eidos_ui_snapshot(root, read(host, page, 1, 0));
                        eidos_ui_destroy(root);
                        (applied, replay)
                    };
                    assert!(applied);
                    assert_eq!(replay, 0);
                    assert_eq!(sibling.is_some(), composed);
                    assert_eq!(target.is_some(), composed || !(page == 2 && index == 2));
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
