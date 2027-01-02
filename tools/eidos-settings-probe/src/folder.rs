//! One fixed folder preview journey for both native hosts, without a browser.
use aven_library_view::FolderPreview;
use eidos::Ui;
use serde_json::json;
use std::{
    cell::{Cell, RefCell},
    rc::Rc,
};

const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000817";

#[derive(Clone, Copy, PartialEq)]
enum Step {
    Initial,
    Search,
    Empty,
    Delete,
    Reset,
    Select,
    Close,
    Retired,
}

fn page(style: &str, revision: u64) -> Vec<u8> {
    let rows = if revision == 2 {
        json!([])
    } else {
        json!([
            {"title":"Notes","detail":"First","selected":true,"enabled":true},
            {"title":"Notes","detail":"Second","selected":false,"enabled":true}
        ])
    };
    serde_json::to_vec(&json!({
        "version":1,"session":SESSION,"revision":revision,"generation":revision - 1,
        "style":style,"name":"Work","rows":rows
    }))
    .expect("fixed folder frame")
}

/// Transfer or destroy the returned root once on the creating thread.
#[no_mangle]
pub extern "C" fn aven_folder_probe_create(platform: u32) -> *mut Ui {
    let style = match platform {
        1 => "mac",
        2 => "windows",
        _ => return std::ptr::null_mut(),
    };
    eidos::create_app(|| {
        let mut ui = Ui::new("Folder Preview", "space.aven.folderprobe", 240., 300.);
        let step = Rc::new(Cell::new(Step::Initial));
        let edits = step.clone();
        let actions = step.clone();
        let edit_markers = ui.host_intents();
        let action_markers = ui.host_intents();
        let view = FolderPreview::mount(
            &mut ui,
            SESSION,
            move |session, generation, text| {
                let (next, marker) = match (edits.replace(Step::Retired), generation, text.as_str())
                {
                    (Step::Search, 1, "x") => (Step::Empty, "edit:1"),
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
                if actions.replace(Step::Retired) == Step::Select
                    && bytes == format!("1|{SESSION}|3|open|1").as_bytes()
                    && action_markers.send("open:1")
                {
                    actions.set(Step::Close);
                }
            },
        )
        .expect("fixed folder session");
        let slot = RefCell::new(Some(view));
        ui.on_snapshot(move |bytes| {
            let mut view = slot.borrow_mut().take().ok_or("Retired folder preview")?;
            let (revision, next) = match (step.replace(Step::Retired), bytes) {
                (Step::Initial, b"initial") => (1, Step::Search),
                (Step::Empty, b"empty") => (2, Step::Delete),
                (Step::Reset, b"reset") => (3, Step::Select),
                (Step::Close, b"close") => return Ok(()),
                _ => return Err("Unexpected folder step".into()),
            };
            if !view.apply(revision, Some(&page(style, revision))) {
                return Err("Rejected folder frame".into());
            }
            *slot.borrow_mut() = Some(view);
            step.set(next);
            Ok(())
        });
        ui
    })
}
