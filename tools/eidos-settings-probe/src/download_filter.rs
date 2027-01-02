//! Synthetic regular Library downloads. No filesystem or transfer authority.
use super::{download_host, identity};
use aven_download_view::{DownloadView, Host};
use aven_library_view::LibraryField;
use eidos::{signal, Bytes, Ui};
use serde_json::json;
use std::cell::{Cell, RefCell};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const OPENING: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000031";

/// Accept "rows", "matches", then an empty clear. Drop on rejection.
///
/// # Safety
/// Supply a readable window UUID and transfer or destroy a non-null root
/// exactly once on this thread. Verify the Library font and download icons,
/// including line.3.horizontal.decrease.circle and arrow.down.circle.
#[no_mangle]
pub unsafe extern "C" fn aven_download_filter_probe_create(
    window: Bytes,
    platform: u32,
) -> *mut Ui {
    // SAFETY: The caller guarantees the window buffer for this call.
    unsafe { create(window, platform, false) }
}

/// Accept "empty", then an empty clear. Drop on rejection.
///
/// # Safety
/// Same ownership and icon requirements as [aven_download_filter_probe_create].
#[no_mangle]
pub unsafe extern "C" fn aven_download_empty_probe_create(window: Bytes, platform: u32) -> *mut Ui {
    // SAFETY: The caller guarantees the window buffer for this call.
    unsafe { create(window, platform, true) }
}

pub(super) struct Header<'a> {
    pub window: &'a str,
    pub opening: &'a str,
    pub seed: &'a str,
    pub narrow: bool,
}

impl Header<'_> {
    pub fn mount(
        self,
        ui: &mut Ui,
        host: Host,
        edit: impl Fn(u64, String, bool) -> bool + 'static,
        emit: impl Fn(u64, u64, &[u8]) + 'static,
    ) -> (DownloadView, LibraryField) {
        let windows = matches!(host, Host::Windows { .. });
        let prompt =
            LibraryField::header_label(aven_library_view::RailSection::Downloads, !windows)
                .unwrap();
        let mut field = None;
        let view = DownloadView::mount_with_filter(
            ui,
            host,
            self.window,
            |key| {
                matches!(
                    key,
                    "play.fill"
                        | "pause.fill"
                        | "arrow.down.circle"
                        | "line.3.horizontal.decrease.circle"
                ) || (windows && key == "xmark")
            },
            signal(self.narrow),
            |ui| {
                field = LibraryField::mount(ui, self.opening, prompt, self.seed, false, edit);
            },
            emit,
        )
        .expect("fixed download fixture and host icon contract");
        (view, field.expect("fixed Library opening"))
    }
}

pub(super) fn filters() -> serde_json::Value {
    json!({"profiles":["Work"],"profile":0,"status":0,"kind":0})
}

fn frame(revision: u64, marker: &[u8]) -> Vec<u8> {
    let mut frame = json!({
        "version":1, "window":WINDOW,
        "token":format!("AAAAAAAA-BBBB-CCCC-DDDD-{:012}",if marker == b"empty" { 21 } else { 10 + revision }),
        "filter":filters(),
        "rows":[]
    });
    match marker {
        b"rows" => {
            frame["rows"] = json!([{
                "id":"AAAAAAAA-BBBB-CCCC-DDDD-000000000050",
                "title":"Example.txt","day":"Today","status":"Completed",
                "running":false,"actions":[]
            }])
        }
        b"matches" => frame["empty"] = json!("matches"),
        b"empty" => frame["empty"] = json!("downloads"),
        _ => unreachable!(),
    }
    serde_json::to_vec(&frame).unwrap()
}

unsafe fn create(window: Bytes, platform: u32, empty: bool) -> *mut Ui {
    let Some((host, _)) = download_host(platform) else {
        return std::ptr::null_mut();
    };
    // SAFETY: The caller guarantees the window buffer for this call.
    if unsafe { identity(window) }.is_none_or(|id| id.as_str() != WINDOW) {
        return std::ptr::null_mut();
    }
    eidos::create_app(|| {
        let mut ui = Ui::new("Downloads", "space.aven.downloadprobe", 420., 400.);
        let actions = ui.host_intents();
        let edits = ui.host_intents();
        let (view, field) = Header {
            window: WINDOW,
            opening: OPENING,
            seed: if empty { "" } else { "Example" },
            // Fixture width choice, never a query-dependent sizing rule.
            narrow: platform == 1 && empty,
        }
        .mount(
            &mut ui,
            host,
            move |_, _, _| {
                edits.send(b"unexpected-edit");
                false
            },
            move |_, _, bytes| {
                actions.send(bytes);
            },
        );
        let view = RefCell::new(view);
        let step = Cell::new(0);
        let sequence: &[&[u8]] = if empty {
            &[b"empty", b""]
        } else {
            &[b"rows", b"matches", b""]
        };
        ui.on_snapshot(move |bytes| {
            let index = step.replace(sequence.len());
            let mut view = view.borrow_mut();
            if sequence.get(index) == Some(&bytes) && field.generation() == Some(0) {
                let revision = index as u64 + 1;
                if bytes.is_empty() {
                    field.retire();
                    if view.apply(revision, 1, b"") {
                        return Ok(());
                    }
                } else if view.apply(revision, 1, &frame(revision, bytes)) {
                    step.set(index + 1);
                    return Ok(());
                }
            }
            field.retire();
            view.apply(u64::MAX, 1, b"");
            Err("Invalid download filter fixture sequence".into())
        });
        ui
    })
}
