//! One scripted New Space interaction for both native guests. No browser or store.
use aven_settings_view::profile_editor::ProfileEditor;
use eidos::Ui;
use serde_json::json;
use std::{
    cell::{Cell, RefCell},
    rc::Rc,
};

const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000772";

#[derive(Clone, Copy, PartialEq)]
enum Step {
    Open,
    Empty,
    Name,
    Preset,
    Other,
    Inline,
    Draft,
    Existing,
    Restore,
    Create,
    Retry,
    RestoreDraft,
    Cancel,
    Clear,
    Retired,
}

fn page(style: &str, revision: u64, icons: bool) -> Vec<u8> {
    let retry = revision == 2;
    let mut frame = json!({
        "version": 1, "session": SESSION, "revision": revision,
        "mode": "create", "style": style, "failed": retry,
        "name": if retry { "Atlas" } else { "" },
        "profiles": {"labels": ["Work", "Work"], "selected": if retry { 2 } else { 0 },
                     "newName": if retry { "Studio" } else { "" }}
    });
    if icons {
        frame["icons"] = json!({"selected": if retry { 1 } else { 0 }});
    }
    serde_json::to_vec(&frame).expect("fixed space form")
}

/// Transfer a non-null root once on the creating thread.
#[no_mangle]
pub extern "C" fn aven_space_creation_probe_create(platform: u32) -> *mut Ui {
    create(platform, false)
}

/// The AppKit fixture registers every Aven preset and chevron before mounting.
#[no_mangle]
pub extern "C" fn aven_space_creation_icons_probe_create(platform: u32) -> *mut Ui {
    create(platform, true)
}

fn create(platform: u32, icons: bool) -> *mut Ui {
    let style = match platform {
        1 => "mac",
        2 => "windows",
        _ => return std::ptr::null_mut(),
    };
    eidos::create_app(|| {
        let mut ui = Ui::new("New Space", "space.aven.creationprobe", 460., 590.);
        let step = Rc::new(Cell::new(Step::Open));
        let edits = step.clone();
        let actions = step.clone();
        let changes = ui.host_intents();
        let results = ui.host_intents();
        let validate = move |rev, name: &str, selected, new_name: &str, preset: Option<i32>| {
            let current = edits.replace(Step::Retired);
            let expected = icons.then_some(i32::from(!matches!(current, Step::Empty | Step::Name)));
            if preset != expected {
                changes.send("unexpected preset");
                return None;
            }
            let change = (current, rev, name, selected, new_name);
            let (next, marker, ticket) = match change {
                (Step::Empty, 1, "", 0, "") => (Step::Name, "", None),
                (Step::Name, 1, "Atlas", 0, "") => (
                    if icons { Step::Preset } else { Step::Other },
                    "named",
                    Some(1),
                ),
                (Step::Preset, 1, "Atlas", 0, "") => (Step::Other, "preset", Some(7)),
                (Step::Other, 1, "Atlas", 1, "") => (Step::Inline, "other", Some(2)),
                (Step::Inline, 1, "Atlas", 2, "") => (Step::Draft, "inline", None),
                (Step::Draft, 1, "Atlas", 2, "Studio") => (Step::Existing, "draft", Some(3)),
                (Step::Existing, 1, "Atlas", 0, "Studio") => (Step::Restore, "existing", Some(4)),
                (Step::Restore, 1, "Atlas", 2, "Studio") => (Step::Create, "restored", Some(5)),
                (Step::RestoreDraft, 2, "Atlas", 2, "Studio") => (Step::Cancel, "", Some(6)),
                _ => {
                    changes.send("unexpected edit");
                    return None;
                }
            };
            if !marker.is_empty() && !changes.send(marker) {
                return None;
            }
            edits.set(next);
            ticket
        };
        let commit = move |bytes: &[u8]| {
            let (suffix, marker, next) = match actions.replace(Step::Retired) {
                Step::Create => ("1|save|5", "create", Step::Retry),
                Step::Cancel => ("2|cancel", "cancel", Step::Clear),
                _ => {
                    results.send("unexpected action");
                    return;
                }
            };
            if bytes == format!("1|{SESSION}|{suffix}").as_bytes() && results.send(marker) {
                actions.set(next);
            }
        };
        let editor = if icons {
            ProfileEditor::mount_new_space_with_icons(
                &mut ui,
                SESSION,
                |_| true,
                move |rev, name, selected, inline, preset| {
                    validate(rev, name, selected, inline, Some(preset))
                },
                commit,
            )
        } else {
            ProfileEditor::mount_new_space(
                &mut ui,
                SESSION,
                move |rev, name, selected, inline| validate(rev, name, selected, inline, None),
                commit,
            )
        }
        .expect("fixed New Space session");
        let slot = RefCell::new(Some(editor));
        ui.on_snapshot(move |bytes| {
            let mut editor = slot.take().ok_or("Space form retired")?;
            let (revision, next) = match (step.replace(Step::Retired), bytes) {
                (Step::Open, b"1") => (1, Step::Empty),
                (Step::Retry, b"2") => (2, Step::RestoreDraft),
                (Step::Clear, b"3") => return Ok(()),
                _ => return Err("Unexpected Space form step".into()),
            };
            step.set(next);
            if !editor.apply(revision, Some(&page(style, revision, icons))) {
                return Err("Space form rejected".into());
            }
            *slot.borrow_mut() = Some(editor);
            Ok(())
        });
        ui
    })
}
