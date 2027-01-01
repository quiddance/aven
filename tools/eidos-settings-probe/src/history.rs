//! One fixed sequence for the two native hosts. No stores or browser effects.
use aven_library_view::HistoryView;
use eidos::Ui;
use serde_json::json;
use std::{
    cell::{Cell, RefCell},
    rc::Rc,
};

const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000091";

#[derive(Clone, Copy, PartialEq)]
enum Step {
    Initial,
    Search,
    Loading,
    Empty,
    Delete,
    Reset,
    Select,
    Unavailable,
    Repeat,
    Dismiss,
    Close,
    Retired,
}

fn page(revision: u64, generation: u64, state: &str) -> Vec<u8> {
    let mut rows = Vec::new();
    if matches!(revision, 1 | 4) {
        rows.push(json!({"title":"Visit", "address":"https://visits.invalid/", "visited":"Today"}));
    }
    let available = state != "unavailable";
    serde_json::to_vec(&json!({
        "version":1,"session":SESSION,"revision":revision,"generation":generation,
        "profile": if available {"Test"} else {""}, "state":state, "rows":rows,
        "clear":available,"earlier":false,"older":false,"newer":false
    }))
    .expect("synthetic history frame")
}

/// Transfer or destroy the returned root once on the creating thread.
#[no_mangle]
pub extern "C" fn aven_history_probe_create() -> *mut Ui {
    eidos::create_app(|| {
        let mut ui = Ui::new("History", "space.aven.historyprobe", 660., 520.);
        let step = Rc::new(Cell::new(Step::Initial));
        let edits = step.clone();
        let actions = step.clone();
        let edit_markers = ui.host_intents();
        let action_markers = ui.host_intents();
        let view = HistoryView::mount_with_search(
            &mut ui,
            SESSION,
            move |session, generation, text| {
                let (next, marker) = match (edits.replace(Step::Retired), generation, text.as_str())
                {
                    (Step::Search, 1, "x") => (Step::Loading, "edit:1"),
                    (Step::Delete, 2, "") => (Step::Reset, "edit:2"),
                    _ => return false,
                };
                if session != SESSION || !edit_markers.send(marker) {
                    return false;
                }
                edits.set(next);
                true
            },
            move |bytes| {
                let (action, marker, next) = match actions.replace(Step::Retired) {
                    Step::Select => ("4|open|0", "open", Step::Unavailable),
                    Step::Dismiss => ("6|done", "done", Step::Close),
                    _ => return,
                };
                if bytes == format!("1|{SESSION}|{action}").as_bytes()
                    && action_markers.send(marker)
                {
                    actions.set(next);
                }
            },
        )
        .expect("fixed history session");
        let slot = RefCell::new(Some(view));
        ui.on_snapshot(move |bytes| {
            let mut view = slot.borrow_mut().take().ok_or("Retired history sheet")?;
            let (revision, generation, state, next) = match (step.replace(Step::Retired), bytes) {
                (Step::Initial, b"initial") => (1, 0, "ready", Step::Search),
                (Step::Loading, b"loading") => (2, 1, "loading", Step::Empty),
                (Step::Empty, b"empty") => (3, 1, "ready", Step::Delete),
                (Step::Reset, b"reset") => (4, 2, "ready", Step::Select),
                (Step::Unavailable, b"unavailable") => (5, 2, "unavailable", Step::Repeat),
                (Step::Repeat, b"repeat") => (6, 2, "unavailable", Step::Dismiss),
                (Step::Close, b"close") => return Ok(()),
                _ => return Err("Unexpected history step".into()),
            };
            if !view.apply(revision, Some(&page(revision, generation, state))) {
                return Err("Rejected history frame".into());
            }
            *slot.borrow_mut() = Some(view);
            step.set(next);
            Ok(())
        });
        ui
    })
}
