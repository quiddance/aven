//! One fixed synthetic search. Only constant event markers reach the host.
use aven_library_view::{ArchiveSearch, SearchFrame};
use eidos::Ui;
use serde_json::Value;
use std::{
    cell::{Cell, RefCell},
    rc::Rc,
};

const OPENING: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000031";
const FIRST: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000004";

#[derive(Clone, Copy, PartialEq)]
enum Step {
    Initial,
    FirstEdit,
    Match,
    Refresh,
    SecondEdit,
    Empty,
    Repeat,
    Clear,
    Reset,
    Select,
    Close,
    Retired,
}

fn session(generation: u64) -> String {
    format!("AAAAAAAA-BBBB-CCCC-DDDD-00000000001{generation}")
}

fn apply(view: &mut ArchiveSearch, generation: u64, revision: u64) -> bool {
    let mut body: Value = serde_json::from_str(
        include_str!("../tests/fixtures/archive-v1.jsonl")
            .lines()
            .next()
            .unwrap(),
    )
    .unwrap();
    let session = session(generation);
    body["session"] = Value::from(session.as_str());
    body["revision"] = revision.into();
    let rows = body["rows"].as_array_mut().unwrap();
    match generation {
        1 => rows.truncate(1),
        2 => rows.clear(),
        _ => {}
    }
    view.apply(
        SearchFrame {
            opening: OPENING,
            generation,
            session: &session,
            revision,
            body: Some(&serde_json::to_vec(&body).unwrap()),
        },
        "No Archived Tabs",
        |time| {
            if time == 1700000000. {
                "recent"
            } else {
                "earlier"
            }
            .into()
        },
    )
}

/// Transfer or destroy the returned non-null root exactly once on its creating thread.
#[no_mangle]
pub extern "C" fn aven_archive_search_probe_create() -> *mut Ui {
    eidos::create_app(|| {
        let mut ui = Ui::new("Archive", "space.aven.archivesearchprobe", 480., 600.);
        let step = Rc::new(Cell::new(Step::Initial));
        let edits = step.clone();
        let selections = step.clone();
        let edit_markers = ui.host_intents();
        let selection_markers = ui.host_intents();
        let view = ArchiveSearch::mount(
            &mut ui,
            OPENING,
            "Search Archived Tabs…",
            false,
            move |generation, text, clear| {
                let (next, marker) = match (
                    edits.replace(Step::Retired),
                    generation,
                    text.as_str(),
                    clear,
                ) {
                    (Step::FirstEdit, 1, "東京", false) => (Step::Match, "edit:1"),
                    (Step::SecondEdit, 2, "東京x", false) => (Step::Empty, "edit:2"),
                    (Step::Clear, 3, "", true) => (Step::Reset, "clear:3"),
                    _ => return false,
                };
                if !edit_markers.send(marker) {
                    return false;
                }
                edits.set(next);
                true
            },
            move |generation, intent| {
                if selections.replace(Step::Retired) == Step::Select
                    && generation == 3
                    && intent.wire() == format!("1|{}|1|{FIRST}", session(3)).as_bytes()
                    && selection_markers.send("restore:3")
                {
                    selections.set(Step::Close);
                }
            },
        )
        .expect("fixed archive opening");
        let slot = RefCell::new(Some(view));
        ui.on_snapshot(move |bytes| {
            let mut slot = slot.borrow_mut();
            let mut view = slot.take().ok_or("Retired archive search")?;
            let (generation, revision, next) = match (step.replace(Step::Retired), bytes) {
                (Step::Initial, b"initial") => (0, 1, Step::FirstEdit),
                (Step::Match, b"match") => (1, 1, Step::Refresh),
                (Step::Refresh, b"refresh") => (1, 2, Step::SecondEdit),
                (Step::Empty, b"empty") => (2, 1, Step::Repeat),
                (Step::Repeat, b"empty-again") => (2, 2, Step::Clear),
                (Step::Reset, b"reset") => (3, 1, Step::Select),
                (Step::Close, b"close") => return Ok(()),
                _ => return Err("Unexpected archive search step".into()),
            };
            if !apply(&mut view, generation, revision) {
                return Err("Rejected archive search results".into());
            }
            step.set(next);
            *slot = Some(view);
            Ok(())
        });
        ui
    })
}
