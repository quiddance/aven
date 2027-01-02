//! Non-shipping combined consumer. Folio keeps the sole default factory.
pub use aven_combined_probe::{
    aven_find_create, aven_lorica_page, aven_lorica_privacy, eidos_app_create,
};
mod archive_search;
mod download_filter;
mod essentials;
mod folder;
mod footer;
mod glance;
mod history;
mod loading_capture;
mod new_tab_capture;
mod profile_capture;
mod regular_tab_capture;
mod setup;
mod space_creation;
pub use download_filter::{aven_download_empty_probe_create, aven_download_filter_probe_create};
pub use essentials::aven_essentials_probe_create;
pub use folder::aven_folder_probe_create;
#[cfg(target_os = "macos")]
pub use footer::aven_footer_capture_create_with_tints;
pub use footer::{aven_footer_capture_create, aven_footer_probe_create, aven_footer_probe_sample};
pub use glance::aven_glance_probe_create;
pub use history::aven_history_probe_create;
pub use loading_capture::aven_loading_capture_create;
pub use new_tab_capture::aven_new_tab_capture_create;
pub use profile_capture::{aven_preset_capture_create, aven_profile_capture_create};
pub use regular_tab_capture::aven_regular_tab_capture_create;
pub use setup::{
    aven_setup_page_create, aven_setup_page_sample, aven_setup_probe_create,
    aven_setup_probe_sample,
};
pub use space_creation::{
    aven_space_creation_icons_probe_create, aven_space_creation_probe_create,
};
mod links;
pub use links::{aven_links_probe_create, aven_shortcuts_probe_create};
mod workspace;
pub use archive_search::aven_archive_search_probe_create;
use aven_desktop_identity::Id;
use aven_settings_view::SettingsView;
use eidos::{Bytes, Ui};
use std::cell::{Cell, RefCell};
pub use workspace::aven_workspace_probe_create;

/// Create a synthetic Settings root. Window and session are supplied separately from frame data.
///
/// # Safety
/// Both UUID buffers must be readable for the duration of the call. The caller owns a non-null
/// result and must transfer or destroy it once on the creating thread.
#[no_mangle]
pub unsafe extern "C" fn aven_settings_probe_create(window: Bytes, session: Bytes) -> *mut Ui {
    let (Some(window), Some(session)) = (unsafe { identity(window) }, unsafe { identity(session) })
    else {
        return std::ptr::null_mut();
    };
    eidos::create_app(|| {
        let mut ui = Ui::new("Settings", "space.aven.settingsprobe", 320., 740.);
        let intents = ui.host_intents();
        let view = SettingsView::mount(&mut ui, window.as_str(), session.as_str(), move |intent| {
            intents.send(intent.wire());
        })
        .expect("validated Settings identities");
        let view = RefCell::new(view);
        let last = Cell::new(0);
        ui.on_snapshot(move |bytes| {
            let (prefix, frame) = bytes
                .split_first_chunk::<8>()
                .ok_or("Missing Settings revision")?;
            let revision = u64::from_le_bytes(*prefix);
            if revision <= last.get() {
                return Err("Stale Settings revision".into());
            }
            last.set(revision);
            if frame.is_empty() {
                view.borrow_mut().apply(revision, None);
                return Ok(());
            }
            if !view.borrow_mut().apply(revision, Some(frame)) {
                return Err("Invalid Settings frame".into());
            }
            Ok(())
        });
        ui
    })
}

unsafe fn identity(bytes: Bytes) -> Option<Id> {
    if bytes.len != 36 || bytes.data.is_null() {
        return None;
    }
    // SAFETY: the caller supplies 36 readable bytes for this call. Copy before returning.
    let input = unsafe { std::slice::from_raw_parts(bytes.data, bytes.len) };
    Id::try_from(std::str::from_utf8(input).ok()?.to_owned()).ok()
}

/// Create a synthetic regular desktop root with an independently supplied window UUID.
///
/// # Safety
/// The caller supplies a readable UUID buffer for this call and transfers or destroys
/// the returned non-null handle exactly once on its creating thread.
#[no_mangle]
pub unsafe extern "C" fn aven_desktop_probe_create(window: Bytes) -> *mut Ui {
    let Some(id) = (unsafe { identity(window) }) else {
        return std::ptr::null_mut();
    };
    eidos::create_app(|| {
        let mut ui = Ui::new("Desktop", "space.aven.desktopprobe", 1200., 800.);
        aven_desktop_view::mount_window(&mut ui, id.as_str().to_owned())
            .expect("validated desktop identity");
        ui
    })
}

/// AppKit synthetic desktop with the toolbar on the same root as the other groups.
///
/// # Safety
/// Supply a readable UUID for this call. Transfer or destroy the returned non-null
/// handle exactly once on its creating thread.
#[no_mangle]
pub unsafe extern "C" fn aven_desktop_toolbar_probe_create(window: Bytes) -> *mut Ui {
    let Some(id) = (unsafe { identity(window) }) else {
        return std::ptr::null_mut();
    };
    eidos::create_app(|| {
        let mut ui = Ui::new("Desktop", "space.aven.desktopprobe", 1200., 800.);
        aven_desktop_view::mount_window_with_toolbar(
            &mut ui,
            id.as_str().to_owned(),
            aven_toolbar_view::Host::Mac,
        )
        .expect("validated desktop identity");
        ui
    })
}

/// Synthetic regular window with a host-registered space.aven.page v1 slot.
///
/// # Safety
/// Borrow readable UUID bytes through construction. Transfer or destroy a non-null
/// root exactly once on the thread that created it.
#[no_mangle]
pub unsafe extern "C" fn aven_page_slot_probe_create(window: Bytes, platform: u8) -> *mut Ui {
    // SAFETY: the caller lends the UUID buffer through this call.
    unsafe { page_probe(window, platform, PageMode::Page) }
}

/// Page-slot probe with a dismissible command backdrop.
///
/// # Safety
/// Supply readable UUID bytes for the call. Transfer or destroy the returned
/// non-null root exactly once on its creating thread.
#[no_mangle]
pub unsafe extern "C" fn aven_command_overlay_probe_create(window: Bytes, platform: u8) -> *mut Ui {
    // SAFETY: the caller lends the UUID buffer through this call.
    unsafe { page_probe(window, platform, PageMode::Overlay) }
}

/// Synthetic editor on the page-slot root. Emits edit markers without draft text.
///
/// # Safety
/// Supply a readable UUID buffer through construction. Transfer or destroy the
/// returned non-null root exactly once on the creating thread.
#[no_mangle]
pub unsafe extern "C" fn aven_command_editor_probe_create(window: Bytes, platform: u8) -> *mut Ui {
    // SAFETY: the caller lends the UUID buffer through this call.
    unsafe { page_probe(window, platform, PageMode::Editor) }
}

enum PageMode {
    Page,
    Overlay,
    Editor,
}

struct EditorProbe(eidos::HostIntents);

impl aven_desktop_view::CommandOwner for EditorProbe {
    fn seed(&self, _: &aven_desktop_view::CommandScope, _: u64) -> Option<(String, String)> {
        Some(("Command query".into(), "initial".into()))
    }

    fn event(
        &self,
        source: aven_desktop_view::CommandSource<'_>,
        event: aven_command_view::EditorEvent,
    ) {
        if let aven_command_view::EditorInput::Edit(text) = event.input {
            // The guest and this disposable owner share the same synthetic inputs.
            // Report a mismatch without copying the received draft into a host event.
            if !matches!(
                (event.generation, text.as_str()),
                (1, "local") | (2, "local2")
            ) {
                self.0.send("unexpected-edit");
                return;
            }
            let payload = format!(
                "1|{}|{}|{}|{}|edit",
                source.scope.session, source.opening, event.revision, event.generation
            );
            self.0.send(
                serde_json::json!({
                    "version":1, "kind":"editor", "window":source.scope.window,
                    "space":source.scope.space, "revision":source.root_revision, "payload":payload
                })
                .to_string(),
            );
        }
    }

    fn tab(
        &self,
        _: aven_desktop_view::CommandSource<'_>,
        _: aven_command_view::TabRequest,
    ) -> bool {
        false
    }
}

unsafe fn page_probe(window: Bytes, platform: u8, mode: PageMode) -> *mut Ui {
    use aven_toolbar_view::Host;
    let host = match platform {
        1 => Host::Mac,
        2 => Host::Windows,
        _ => return std::ptr::null_mut(),
    };
    // SAFETY: the caller lends the UUID buffer through this call.
    let Some(id) = (unsafe { identity(window) }) else {
        return std::ptr::null_mut();
    };
    eidos::create_app(|| {
        let mut ui = Ui::new("Desktop", "space.aven.pageprobe", 1200., 800.);
        let window = id.as_str().to_owned();
        match mode {
            PageMode::Page => aven_desktop_view::mount_window_with_page(&mut ui, window, host),
            PageMode::Overlay => {
                aven_desktop_view::mount_window_with_command_overlay(&mut ui, window, host)
            }
            PageMode::Editor => {
                let owner = EditorProbe(ui.host_intents());
                aven_desktop_view::mount_window_with_command_editor(&mut ui, window, host, owner)
            }
        }
        .expect("validated desktop identity");
        ui
    })
}

/// Standalone toolbar for synthetic frames. Send an empty snapshot to revoke both slots.
/// Drop the host on rejection. A rejected snapshot does not guarantee a native flush.
///
/// # Safety
/// Supply a readable UUID for this call and transfer or destroy the returned non-null
/// handle exactly once on its creating thread.
#[no_mangle]
pub unsafe extern "C" fn aven_toolbar_probe_create(window: Bytes, platform: u32) -> *mut Ui {
    use aven_toolbar_view::{Host, ToolbarView};
    use eidos::style;

    let host = match platform {
        1 => Host::Mac,
        2 => Host::Windows,
        _ => return std::ptr::null_mut(),
    };
    let Some(id) = (unsafe { identity(window) }) else {
        return std::ptr::null_mut();
    };
    eidos::create_app(|| {
        let mut ui = Ui::new("Toolbar", "space.aven.toolbarprobe", 600., 100.);
        let intents = ui.host_intents();
        let view = ToolbarView::mount(
            &mut ui,
            host,
            id.as_str(),
            move |bytes| {
                intents.send(bytes);
            },
            |ui, slots| {
                match host {
                    Host::Mac => ui.column(style! {}, |ui| {
                        ui.row(style! {}, |ui| slots.navigation(ui));
                        slots.address(ui);
                    }),
                    Host::Windows => ui.row(style! {}, |ui| {
                        slots.navigation(ui);
                        slots.address(ui);
                    }),
                };
            },
        )
        .expect("validated toolbar identity and slots");
        let view = RefCell::new(view);
        ui.on_snapshot(move |bytes| {
            let frame = (!bytes.is_empty()).then_some(bytes);
            if view.borrow_mut().apply(frame) || frame.is_none() {
                Ok(())
            } else {
                Err("Invalid toolbar frame".into())
            }
        });
        ui
    })
}

/// Fixed synthetic permission sequence. Drop the root on any rejected snapshot.
///
/// # Safety
/// Supply a readable UUID for this call and transfer or destroy the returned non-null
/// handle exactly once on its creating thread.
#[no_mangle]
pub unsafe extern "C" fn aven_permission_probe_create(window: Bytes, platform: u32) -> *mut Ui {
    use aven_permission_view::{Host, PermissionView};

    let host = match platform {
        1 => Host::Mac,
        2 => Host::Windows,
        _ => return std::ptr::null_mut(),
    };
    let Some(id) = (unsafe { identity(window) }) else {
        return std::ptr::null_mut();
    };
    eidos::create_app(|| {
        let mut ui = Ui::new("Permission", "space.aven.permissionprobe", 336., 360.);
        let intents = ui.host_intents();
        let view = PermissionView::mount(&mut ui, host, id.as_str(), move |_, _, bytes| {
            intents.send(bytes);
        })
        .expect("validated permission identity");
        let view = RefCell::new(view);
        let frames = include_str!(
            "../../../platforms/desktop/permission-view/tests/fixtures/permission-v1.jsonl"
        );
        let sequence = RefCell::new(
            frames
                .lines()
                .zip([1, 1, 2, 3])
                .chain([("", 3)])
                .enumerate(),
        );
        ui.on_snapshot(move |bytes| {
            if let Some((index, (expected, opening))) = sequence.borrow_mut().next() {
                if bytes == expected.as_bytes()
                    && view.borrow_mut().apply(index as u64 + 1, opening, bytes)
                {
                    return Ok(());
                }
            }
            // A rejected host update need not flush. Also invalidate Rust-side callbacks.
            view.borrow_mut().apply(u64::MAX, 3, b"");
            Err("Invalid permission fixture sequence".into())
        });
        ui
    })
}

/// One fixed, platform-specific synthetic download snapshot followed by a clear.
/// Drop the root on rejection. No native transfer or file access is connected.
///
/// # Safety
/// Supply a readable window UUID. Verify the play.fill and pause.fill templates
/// (Windows: matching packaged font including xmark) before calling. Transfer or
/// destroy a non-null handle exactly once on the creating thread.
#[no_mangle]
pub unsafe extern "C" fn aven_download_probe_create(window: Bytes, platform: u32) -> *mut Ui {
    // SAFETY: covered by the factory contract.
    unsafe { download_probe(window, platform, false) }
}

/// Accept exactly the synthetic marker "reveal" then an empty clear.
/// Drop the root on rejection. No file or native download is connected.
///
/// # Safety
/// The same ownership and icon requirements as [aven_download_probe_create]
/// apply. Also verify magnifyingglass, and on Windows ellipsis.
#[no_mangle]
pub unsafe extern "C" fn aven_download_reveal_probe_create(
    window: Bytes,
    platform: u32,
) -> *mut Ui {
    // SAFETY: covered by the factory contract.
    unsafe { download_probe(window, platform, true) }
}

const REVEAL_ROW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000050";

// Mirror download-view/tests/controls.rs reveal_frame(11, compact).
fn reveal_frame(compact: bool) -> Vec<u8> {
    use serde_json::json;

    let location = if compact { "Finder" } else { "File Explorer" };
    let mut row = json!({
        "id": REVEAL_ROW, "title":"Row 0", "status":"Completed", "running":false,
        "actions":[{"action":"reveal", "label":format!("Show in {location}"),
            "name":format!("Show Row 0 in {location}")}]
    });
    if !compact {
        row["menu"] = json!([
            {"action":"open","label":"Open","enabled":false},
            {"action":"copyFile","label":"Copy","enabled":true},
            {"action":"reveal","label":"Show in File Explorer","enabled":true},
            {"action":"remove","label":"Hide from Aven","enabled":true}
        ]);
    }
    serde_json::to_vec(&json!({
        "version":1, "window":"AAAAAAAA-BBBB-CCCC-DDDD-000000000001",
        "token":"AAAAAAAA-BBBB-CCCC-DDDD-000000000011", "rows":[row]
    }))
    .unwrap()
}

fn download_host(platform: u32) -> Option<(aven_download_view::Host, usize)> {
    use aven_download_view::Host;
    Some(match platform {
        #[cfg(target_vendor = "apple")]
        1 => (Host::Mac, 1),
        2 => (
            Host::Windows {
                animations_enabled: eidos::signal(true),
            },
            0,
        ),
        _ => return None,
    })
}

unsafe fn download_probe(window: Bytes, platform: u32, reveal: bool) -> *mut Ui {
    use aven_download_view::DownloadView;

    let Some((host, index)) = download_host(platform) else {
        return std::ptr::null_mut();
    };
    let Some(id) = (unsafe { identity(window) }) else {
        return std::ptr::null_mut();
    };
    let compact = reveal && platform == 1;
    let frame = if reveal {
        reveal_frame(compact)
    } else {
        let frames = include_str!(
            "../../../platforms/desktop/download-view/tests/fixtures/download-v1.jsonl"
        );
        let Some(frame) = frames.lines().nth(index) else {
            return std::ptr::null_mut();
        };
        frame.as_bytes().to_vec()
    };
    eidos::create_app(|| {
        let mut ui = Ui::new("Downloads", "space.aven.downloadprobe", 360., 400.);
        let intents = ui.host_intents();
        let available = |key: &str| {
            matches!(key, "play.fill" | "pause.fill")
                || (platform == 2 && key == "xmark")
                || (reveal && (key == "magnifyingglass" || (platform == 2 && key == "ellipsis")))
        };
        let emit = move |_, _, bytes: &[u8]| {
            intents.send(bytes);
        };
        let view = if compact {
            DownloadView::mount_recent(&mut ui, host, id.as_str(), available, emit)
        } else {
            DownloadView::mount(&mut ui, host, id.as_str(), available, emit)
        }
        .expect("validated download identity and host icon contract");
        let view = RefCell::new(view);
        let sequence = RefCell::new([1, 2].into_iter());
        ui.on_snapshot(move |bytes| {
            let mut view = view.borrow_mut();
            if let Some(revision) = sequence.borrow_mut().next() {
                let payload = if revision == 1 { frame.as_slice() } else { &[] };
                let expected = if reveal && revision == 1 {
                    b"reveal".as_slice()
                } else {
                    payload
                };
                if bytes == expected && view.apply(revision, 1, payload) {
                    if platform == 1 && revision == 1 {
                        view.hover(
                            1,
                            Some(if compact {
                                REVEAL_ROW
                            } else {
                                "AAAAAAAA-BBBB-CCCC-DDDD-000000000031"
                            }),
                        );
                    }
                    return Ok(());
                }
            }
            view.apply(u64::MAX, 1, b"");
            Err("Invalid download fixture sequence".into())
        });
        ui
    })
}

/// Fixed Windows Settings search sequence, then an empty clear. Drop the root on rejection.
/// Only a constant marker crosses the host-intent boundary for editor changes.
///
/// # Safety
/// Supply two readable UUIDs for this call. Check both packaged arrow.left and magnifyingglass glyphs before
/// mounting. Transfer or destroy a non-null result once on its creating thread.
#[no_mangle]
pub unsafe extern "C" fn aven_search_probe_create(window: Bytes, session: Bytes) -> *mut Ui {
    // SAFETY: both buffers are covered by the factory contract.
    unsafe { search_probe(window, session, false) }
}

/// Only the two closed-list frames and clear. Drop the root on rejection.
///
/// # Safety
/// The same UUID, packaged glyph and ownership requirements as [aven_search_probe_create] apply.
#[no_mangle]
pub unsafe extern "C" fn aven_closed_search_probe_create(window: Bytes, session: Bytes) -> *mut Ui {
    // SAFETY: both buffers are covered by the factory contract.
    unsafe { search_probe(window, session, true) }
}

unsafe fn search_probe(window: Bytes, session: Bytes, closed_only: bool) -> *mut Ui {
    use aven_settings_view::header::WindowsHeader;

    let (Some(window), Some(session)) = (unsafe { identity(window) }, unsafe { identity(session) })
    else {
        return std::ptr::null_mut();
    };
    eidos::create_app(|| {
        let mut ui = Ui::new("Settings Search", "space.aven.searchprobe", 640., 360.);
        let actions = ui.host_intents();
        let edits = ui.host_intents();
        let visibility = ui.host_intents();
        let header = WindowsHeader::mount_with_search(
            &mut ui,
            window.as_str(),
            session.as_str(),
            |key| matches!(key, "arrow.left" | "magnifyingglass"),
            move |bytes| {
                actions.send(bytes);
            },
            move |_| {
                edits.send(b"edit");
            },
            move |revision, open| {
                let state = if open { "visible" } else { "hidden" };
                visibility.send(format!("{state}:{revision}"));
            },
        )
        .expect("validated search identities and host icon contract");
        let header = RefCell::new(header);
        let frames =
            include_str!("../../../platforms/desktop/settings-view/tests/fixtures/search-v1.jsonl");
        let sequence = frames
            .lines()
            .chain([""])
            .enumerate()
            .filter(move |(index, _)| !closed_only || matches!(*index + 1, 2 | 5 | 6));
        let sequence = RefCell::new(Some(sequence));
        ui.on_snapshot(move |bytes| {
            let mut header = header.borrow_mut();
            if let Some((index, expected)) = sequence.borrow_mut().as_mut().and_then(Iterator::next)
            {
                if bytes == expected.as_bytes() {
                    let frame = (!bytes.is_empty()).then_some(bytes);
                    let accepted = header.apply(index as u64 + 1, frame);
                    if frame.is_none()
                        || (accepted && (!closed_only || header.suggestions().is_none()))
                    {
                        return Ok(());
                    }
                }
            }
            sequence.take();
            header.apply(u64::MAX, None);
            Err("Invalid Settings search fixture sequence".into())
        });
        ui
    })
}

/// Synthetic, read-only About inspection. Send "1", "2", then empty bytes.
/// Do not click Copy. Destroy the root after clear or any rejected snapshot.
///
/// # Safety
/// Supply a readable canonical window UUID for this call and transfer or
/// destroy the returned non-null root once on its creating thread.
#[no_mangle]
pub unsafe extern "C" fn aven_about_probe_create(window: Bytes, platform: u32) -> *mut Ui {
    use aven_about_view::{Architecture, Host, VersionView};

    if !matches!(platform, 1 | 2) || unsafe { identity(window) }.is_none() {
        return std::ptr::null_mut();
    }
    eidos::create_app(|| {
        let mut ui = Ui::new("About", "space.aven.aboutprobe", 560., 500.);
        let view = RefCell::new(VersionView::mount(&mut ui));
        let next = Cell::new(1);
        ui.on_snapshot(move |bytes| {
            let mut view = view.borrow_mut();
            let step = next.replace(0);
            let preview = step == 2;
            match (step, bytes) {
                (1, b"1") | (2, b"2") => {
                    let host = if platform == 1 {
                        Host::Mac {
                            display_name: if preview { "Aven" } else { "Aven Nightly" },
                            version: (!preview).then_some("1.2.3"),
                            chromium: (!preview).then_some("155.1"),
                            feedback: false,
                        }
                    } else {
                        Host::Windows {
                            version: if preview { "" } else { "1.2.3" },
                            chromium: "155.1",
                            architecture: if preview {
                                Architecture::X64
                            } else {
                                Architecture::Arm64
                            },
                        }
                    };
                    if view.present(host).is_some() {
                        next.set(step + 1);
                        return Ok(());
                    }
                }
                (3, b"") => {
                    view.clear();
                    return Ok(());
                }
                _ => {}
            }
            view.clear();
            Err("Invalid About fixture sequence".into())
        });
        ui
    })
}

fn mac_search(window: &str, session: &str) -> (Ui, RefCell<aven_settings_view::header::MacSearch>) {
    use aven_settings_view::header::{MacEvent, MacSearch};
    let mut ui = Ui::new("Settings Search", "space.aven.macsearchprobe", 640., 360.);
    let actions = ui.host_intents();
    let events = ui.host_intents();
    let view = MacSearch::mount(
        &mut ui,
        window,
        session,
        move |bytes| {
            actions.send(bytes);
        },
        move |revision, event| {
            let marker = match event {
                MacEvent::Edit(_) => "edit",
                MacEvent::Escape => "escape",
                MacEvent::OpenChanged(true) => "visible",
                MacEvent::OpenChanged(false) => "hidden",
            };
            events.send(format!("{marker}:{revision}"));
        },
    )
    .expect("validated Settings identities");
    (ui, RefCell::new(view))
}

/// One synthetic Mac search opening. Drop the root after any rejected snapshot.
///
/// # Safety
/// Both UUID buffers must be readable during the call. Transfer or destroy a non-null
/// result exactly once on the creating thread.
#[no_mangle]
pub unsafe extern "C" fn aven_mac_search_probe_create(window: Bytes, session: Bytes) -> *mut Ui {
    const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
    const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000003";
    let (Some(window), Some(session)) = (unsafe { identity(window) }, unsafe { identity(session) })
    else {
        return std::ptr::null_mut();
    };
    if window.as_str() != WINDOW || session.as_str() != SESSION {
        return std::ptr::null_mut();
    }
    eidos::create_app(|| {
        let (ui, view) = mac_search(WINDOW, SESSION);
        #[derive(Clone, Copy)]
        enum Step {
            Start,
            Blank,
            Empty,
            Final,
            Retired,
        }
        use Step::*;
        let step = Cell::new(Start);
        const MATCHES: &str = concat!(
            r#""back":false,"rows":["Search  ·  Profiles","#,
            r#""Command bar search providers  ·  Profiles"]"#,
        );
        ui.on_snapshot(move |bytes| {
            let mut view = view.borrow_mut();
            let (next, revision, body) = match (step.replace(Retired), bytes) {
                (Start, b"1") => (Blank, 1, r#""back":false,"rows":[]"#),
                (Start, b"B") => (Final, 1, r#""back":true,"rows":[]"#),
                (Blank, b"2") => (
                    Empty,
                    2,
                    r#""back":false,"rows":[],"empty":"No matching settings""#,
                ),
                (Blank | Empty, b"3") => (Final, 3, MATCHES),
                (Blank | Empty | Final, b"") => {
                    view.dismiss();
                    return Ok(());
                }
                _ => {
                    view.dismiss();
                    return Err("Invalid Mac search sequence".into());
                }
            };
            let frame = format!(
                concat!(
                    r#"{{"version":1,"window":"{}","session":"{}","#,
                    r#""revision":{},{}}}"#
                ),
                WINDOW, SESSION, revision, body
            );
            if !view.apply(revision, Some(frame.as_bytes())) {
                return Err("Retired Mac search opening".into());
            }
            step.set(next);
            Ok(())
        });
        ui
    })
}

/// Bind one synthetic Swift-owned opening. A newer revision alone clears the root.
///
/// # Safety
/// Both UUID buffers must be readable during the call. Transfer or destroy a non-null
/// result exactly once on the creating thread. Never reuse a retired session.
#[no_mangle]
pub unsafe extern "C" fn aven_mac_search_session_create(window: Bytes, session: Bytes) -> *mut Ui {
    let (Some(window), Some(session)) = (unsafe { identity(window) }, unsafe { identity(session) })
    else {
        return std::ptr::null_mut();
    };
    eidos::create_app(|| {
        let (ui, view) = mac_search(window.as_str(), session.as_str());
        let last = Cell::new(0u64);
        ui.on_snapshot(move |bytes| {
            let mut view = view.borrow_mut();
            // Reserve the terminal value on every attempted delivery. Only a valid
            // presentation can advance this opening again.
            let previous = last.replace(u64::MAX);
            if let Some((prefix, frame)) = bytes.split_first_chunk::<8>() {
                let revision = u64::from_le_bytes(*prefix);
                if revision > previous {
                    if frame.is_empty() {
                        view.dismiss();
                        return Ok(());
                    }
                    if view.apply(revision, Some(frame)) {
                        last.set(revision);
                        return Ok(());
                    }
                }
            }
            view.dismiss();
            Err("Invalid Mac Settings search presentation".into())
        });
        ui
    })
}

/// Synthetic selected archive, pending restore, empty results and retirement.
/// No browser or restore transaction is attached to the intent sink.
///
/// # Safety
/// Supply readable session bytes for the duration of the call. Transfer or destroy a
/// non-null root exactly once, on the creating thread. Discard the root on error.
#[no_mangle]
pub unsafe extern "C" fn aven_archive_probe_create(session: Bytes, platform: u32) -> *mut Ui {
    use aven_library_view::ArchiveView;
    let empty = match platform {
        1 => "No Archived Tabs",
        2 => "No Matches",
        _ => return std::ptr::null_mut(),
    };
    // SAFETY: the input buffer is borrowed only for this call.
    let Some(session) = (unsafe { identity(session) }) else {
        return std::ptr::null_mut();
    };
    if session.as_str() != "AAAAAAAA-BBBB-CCCC-DDDD-000000000001" {
        return std::ptr::null_mut();
    }
    eidos::create_app(|| {
        let mut ui = Ui::new("Archive", "space.aven.archiveprobe", 480., 600.);
        let output = ui.host_intents();
        let view = ArchiveView::mount(&mut ui, session.as_str(), move |intent| {
            output.send(intent.wire());
        })
        .expect("fixed archive session");
        let view = RefCell::new(view);
        let frames = include_str!("../tests/fixtures/archive-v1.jsonl");
        let sequence = RefCell::new(frames.lines().chain([""]).enumerate());
        let retired = Cell::new(false);
        ui.on_snapshot(move |bytes| {
            let mut view = view.borrow_mut();
            if !retired.replace(true) {
                if let Some((index, frame)) = sequence.borrow_mut().next() {
                    let revision = index as u64 + 1;
                    if frame.is_empty() && bytes.is_empty() {
                        view.apply(revision, None, empty, |_| unreachable!());
                        return Ok(());
                    }
                    if !frame.is_empty()
                        && bytes == revision.to_string().as_bytes()
                        && view.apply(revision, Some(frame.as_bytes()), empty, |time| {
                            if time == 1700000000. {
                                "recent"
                            } else {
                                "earlier"
                            }
                            .into()
                        })
                    {
                        retired.set(false);
                        return Ok(());
                    }
                }
            }
            view.apply(u64::MAX, None, empty, |_| unreachable!());
            Err("Invalid archive fixture sequence".into())
        });
        ui
    })
}

/// Synthetic command input and scoped markers. Does not execute a command.
///
/// # Safety
/// The session buffer must be readable for this call. Transfer or destroy a non-null
/// result once on its creator thread. Discard the host on rejected delivery.
#[no_mangle]
pub unsafe extern "C" fn aven_command_probe_create(session: Bytes, platform: u32) -> *mut Ui {
    use aven_command_view::{CommandEditor, EditorInput, EditorPlatform};
    use std::rc::Rc;
    let platform = match platform {
        1 => EditorPlatform::Mac,
        2 => EditorPlatform::Windows,
        _ => return std::ptr::null_mut(),
    };
    // SAFETY: the caller lends readable input until this function returns.
    let Some(id) = (unsafe { identity(session) }) else {
        return std::ptr::null_mut();
    };
    if id.as_str() != "AAAAAAAA-BBBB-CCCC-DDDD-000000000001" {
        return std::ptr::null_mut();
    }
    eidos::create_app(|| {
        let mut ui = Ui::new("Commands", "space.aven.commandprobe", 640., 360.);
        let events = ui.host_intents();
        let keys = ui.host_intents();
        let tab_revision = Rc::new(Cell::new(None));
        let allowed = tab_revision.clone();
        let editor = CommandEditor::mount_with_keys(
            &mut ui,
            id.as_str(),
            "Search or Enter URL",
            String::new(),
            platform,
            move |event| {
                let stamp = format!("{}:{}", event.revision, event.generation);
                events.send(match event.input {
                    EditorInput::Edit(_) => format!("edit:{stamp}"),
                    EditorInput::Select(_) => format!("select:{stamp}"),
                    EditorInput::Submit(m) => format!(
                        "submit:{stamp}:{}{}{}{}",
                        u8::from(m.shift),
                        u8::from(m.control),
                        u8::from(m.alt),
                        u8::from(m.command)
                    ),
                });
            },
            move |request| {
                let accept = allowed.get() == Some((request.revision, request.generation));
                let marker = if accept { "tab" } else { "pass" };
                keys.send(format!(
                    "{marker}:{}:{}",
                    request.revision, request.generation
                ));
                accept
            },
        )
        .expect("fixed command opening");
        let editor = RefCell::new(editor);
        let last = Cell::new(0);
        let frames = include_str!("../tests/fixtures/command-editor-v1.jsonl");
        ui.on_snapshot(move |bytes| {
            let mut editor = editor.borrow_mut();
            let prior = last.replace(u64::MAX);
            tab_revision.set(None);
            let (revision, generation) = match (prior, bytes) {
                (0, b"1" | b"1T") => (1, 0),
                (1, b"2" | b"2T") => (2, 1),
                (1 | 2, b"") => {
                    editor.retire();
                    return Ok(());
                }
                _ => {
                    editor.retire();
                    return Err("Invalid command fixture sequence".into());
                }
            };
            let frame = frames.lines().nth(generation as usize).map(str::as_bytes);
            if !editor.apply(generation, revision, frame) {
                editor.retire();
                return Err("Invalid command fixture state".into());
            }
            last.set(revision);
            tab_revision.set(bytes.ends_with(b"T").then_some((revision, generation)));
            Ok(())
        });
        ui
    })
}

/// Fixed tab switcher Settings sequence for synthetic native controls.
///
/// # Safety
/// Both identity buffers must be readable until return. Transfer or destroy a non-null
/// UI once, on the thread that created it.
#[no_mangle]
pub unsafe extern "C" fn aven_switcher_probe_create(window: Bytes, session: Bytes) -> *mut Ui {
    use aven_settings_view::switcher::Switcher;
    // SAFETY: the caller lends both buffers through this synchronous call.
    let Some((window, session)) = (unsafe { chooser_scope(window, session) }) else {
        return std::ptr::null_mut();
    };
    eidos::create_app(|| {
        let mut ui = Ui::new("Settings", "space.aven.switcherprobe", 480., 300.);
        let intents = ui.host_intents();
        let mut view = Switcher::mount(&mut ui, window.as_str(), session.as_str(), move |event| {
            intents.send(event);
        })
        .expect("validated switcher identities");
        chooser_sequence(
            &mut ui,
            include_str!("../tests/fixtures/switcher-v1.jsonl"),
            move |revision, bytes| view.apply(revision, bytes),
        );
        ui
    })
}

/// Synthetic Recent Tabs list with duplicate titles, a changed selection and a shorter list.
///
/// # Safety
/// Both identity buffers must be readable until return. Transfer or destroy a non-null
/// UI once, on the thread that created it.
#[no_mangle]
pub unsafe extern "C" fn aven_recent_probe_create(window: Bytes, session: Bytes) -> *mut Ui {
    use aven_desktop_view::switcher::RecentTabs;
    // SAFETY: the caller lends both buffers through this synchronous call.
    let Some((window, session)) = (unsafe { chooser_scope(window, session) }) else {
        return std::ptr::null_mut();
    };
    eidos::create_app(|| {
        let mut ui = Ui::new("Recent Tabs", "space.aven.recentprobe", 480., 300.);
        let intents = ui.host_intents();
        let mut view =
            RecentTabs::mount(&mut ui, window.as_str(), session.as_str(), move |event| {
                intents.send(event);
            })
            .expect("validated Recent Tabs identities");
        chooser_sequence(
            &mut ui,
            include_str!("../tests/fixtures/recent-v1.jsonl"),
            move |revision, bytes| view.apply(revision, bytes),
        );
        ui
    })
}

/// Synthetic Startup settings with independent availability for both switches.
///
/// # Safety
/// Both identity buffers must be readable until return. Transfer or destroy a non-null
/// UI once, on the thread that created it.
#[no_mangle]
pub unsafe extern "C" fn aven_startup_probe_create(window: Bytes, session: Bytes) -> *mut Ui {
    use aven_settings_view::startup::Startup;
    // SAFETY: the caller lends both buffers through this synchronous call.
    let Some((window, session)) = (unsafe { chooser_scope(window, session) }) else {
        return std::ptr::null_mut();
    };
    eidos::create_app(|| {
        let mut ui = Ui::new("Startup", "space.aven.startupprobe", 480., 300.);
        let intents = ui.host_intents();
        let mut view = Startup::mount(&mut ui, window.as_str(), session.as_str(), move |event| {
            intents.send(event);
        })
        .expect("validated Startup identities");
        chooser_sequence(
            &mut ui,
            include_str!("../tests/fixtures/startup-v1.jsonl"),
            move |revision, bytes| view.apply(revision, bytes),
        );
        ui
    })
}

unsafe fn chooser_scope(window: Bytes, session: Bytes) -> Option<(Id, Id)> {
    // SAFETY: both callers lend valid buffers for this call.
    let (window, session) = unsafe { (identity(window)?, identity(session)?) };
    (window.as_str() == "AAAAAAAA-BBBB-CCCC-DDDD-000000000001"
        && session.as_str() == "AAAAAAAA-BBBB-CCCC-DDDD-000000000002")
        .then_some((window, session))
}

// Accept one byte per step, then a single empty teardown. Any error retires the mount.
fn chooser_sequence(
    ui: &mut Ui,
    fixtures: &'static str,
    apply: impl FnMut(u64, Option<&[u8]>) -> bool + 'static,
) {
    let apply = RefCell::new(apply);
    let count = fixtures.lines().count() as u64;
    assert!((1..=9).contains(&count));
    let next = Cell::new(1u64);
    ui.on_snapshot(move |data| {
        let mut apply = apply.borrow_mut();
        let revision = next.replace(u64::MAX);
        if revision == count + 1 && data.is_empty() {
            apply(revision, None);
            return Ok(());
        }
        if revision > count || data != [b'0' + revision as u8] {
            apply(u64::MAX, None);
            return Err("Unexpected switcher frame".into());
        }
        let frame = fixtures
            .lines()
            .nth(revision as usize - 1)
            .map(str::as_bytes);
        if !apply(revision, frame) {
            return Err("Switcher refused fixture".into());
        }
        next.set(revision + 1);
        Ok(())
    });
}

/// Scroll between the two mounted Settings groups without changing focus or preferences.
///
/// # Safety
/// Both input buffers remain readable until return. Transfer or destroy a non-null
/// result once on its creating thread.
#[no_mangle]
pub unsafe extern "C" fn aven_reveal_probe_create(window: Bytes, session: Bytes) -> *mut Ui {
    use aven_settings_view::{startup::Startup, switcher::Switcher};
    use eidos::{signal, style};

    // SAFETY: the caller lends both buffers until return.
    let Some((window, session)) = (unsafe { chooser_scope(window, session) }) else {
        return std::ptr::null_mut();
    };
    const MENUS: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000003";
    eidos::create_app(|| {
        let mut ui = Ui::new("Settings", "space.aven.revealprobe", 480., 300.);
        let mut groups = None;
        let gap = signal(false);
        let visible = gap.clone();
        ui.scroll(style! { grow: 1 }, |ui| {
            let changes = ui.host_intents();
            let startup = Startup::mount(ui, window.as_str(), session.as_str(), move |bytes| {
                changes.send(bytes);
            })
            .expect("validated Startup scope");
            // Keep the two headings more than one viewport apart.
            ui.column(style! {}, |_| {}).style(move || {
                let height = if visible.get() { 500. } else { 0. };
                style! { height: height, shrink: 0 }
            });
            let changes = ui.host_intents();
            let menus = Switcher::mount(ui, window.as_str(), MENUS, move |bytes| {
                changes.send(bytes);
            })
            .expect("validated menu scope");
            groups = Some((startup, menus));
        });
        let groups = RefCell::new(groups.expect("mounted groups"));
        let next = Cell::new(1);
        ui.on_snapshot(move |data| {
            let mut pair = groups.borrow_mut();
            let (startup, menus) = &mut *pair;
            let step = next.replace(0);
            let valid = match (step, data) {
                (1, b"1") | (4, b"4") => {
                    let index = usize::from(step == 4);
                    let revision = index as u64 + 1;
                    let switches = include_str!("../tests/fixtures/startup-v1.jsonl")
                        .lines()
                        .nth(index);
                    let choices = include_str!("../tests/fixtures/switcher-v1.jsonl")
                        .lines()
                        .nth(index)
                        .map(|line| line.replace(session.as_str(), MENUS));
                    gap.set(true);
                    startup.apply(revision, switches.map(str::as_bytes))
                        && menus.apply(revision, choices.as_deref().map(str::as_bytes))
                        && (step != 4 || !menus.reveal(1))
                }
                (2, b"2") => menus.reveal(1),
                (3, b"3") => !menus.reveal(1),
                (5, b"5") => menus.reveal(2),
                (6, b"6") => startup.reveal(2),
                _ => false,
            };
            if valid {
                next.set(step + 1);
                return Ok(());
            }
            startup.apply(u64::MAX, None);
            menus.apply(u64::MAX, None);
            gap.set(false);
            if step == 7 && data.is_empty() {
                Ok(())
            } else {
                Err("Unexpected reveal sequence".into())
            }
        });
        ui
    })
}

/// Synthetic General controls with a temporary loss of both capabilities.
///
/// # Safety
/// Both identity buffers must be readable until return. Transfer or destroy a non-null
/// UI once, on the thread that created it.
#[no_mangle]
pub unsafe extern "C" fn aven_sidebar_settings_probe_create(
    window: Bytes,
    session: Bytes,
) -> *mut Ui {
    use aven_settings_view::sidebar::SidebarSettings;
    // SAFETY: the caller lends both buffers through construction.
    let Some((window, session)) = (unsafe { chooser_scope(window, session) }) else {
        return std::ptr::null_mut();
    };
    eidos::create_app(|| {
        let mut ui = Ui::new("General", "space.aven.sidebarsettingsprobe", 480., 300.);
        let intents = ui.host_intents();
        let mut view =
            SidebarSettings::mount(&mut ui, window.as_str(), session.as_str(), move |event| {
                intents.send(event);
            })
            .expect("validated sidebar settings identities");
        // Only these static fields enter the frame. Native input is a step byte.
        const STEPS: &str = r#""position":"left","fullURL":false
clear
"fullURL":false
"position":"right"
"position":"left","fullURL":true"#;
        chooser_sequence(&mut ui, STEPS, move |revision, fields| {
            let Some(fields) = fields else {
                return view.apply(revision, None);
            };
            if fields == b"clear" {
                return !view.apply(revision, None);
            }
            let fields = std::str::from_utf8(fields).expect("static fields");
            let frame = format!(
                r#"{{"version":1,"window":"{}","session":"{}","revision":{revision},{fields}}}"#,
                window.as_str(),
                session.as_str()
            );
            view.apply(revision, Some(frame.as_bytes()))
        });
        ui
    })
}

/// Synthetic General pane. Never bind this test protocol to application preferences.
///
/// # Safety
/// All five identity buffers must be readable through construction. Transfer or
/// destroy a non-null result exactly once on its creating thread.
#[no_mangle]
pub unsafe extern "C" fn aven_general_pane_create(
    window: Bytes,
    startup: Bytes,
    default_browser: Bytes,
    sidebar: Bytes,
    switcher: Bytes,
) -> *mut Ui {
    // SAFETY: all identity buffers live through construction.
    unsafe {
        general_probe(
            window,
            startup,
            default_browser,
            sidebar,
            switcher,
            [None, None],
        )
    }
}

/// Synthetic General pane including the Web transparency group.
///
/// # Safety
/// All six identity buffers must be readable through construction. Transfer or
/// destroy a non-null result exactly once on its creating thread.
#[no_mangle]
pub unsafe extern "C" fn aven_general_transparency_create(
    window: Bytes,
    startup: Bytes,
    default_browser: Bytes,
    sidebar: Bytes,
    switcher: Bytes,
    transparency: Bytes,
) -> *mut Ui {
    // SAFETY: all identity buffers live through construction.
    unsafe {
        let Some(session) = identity(transparency) else {
            return std::ptr::null_mut();
        };
        general_probe(
            window,
            startup,
            default_browser,
            sidebar,
            switcher,
            [Some(session), None],
        )
    }
}

/// Synthetic six-group General pane. Never connect this probe to an updater.
///
/// # Safety
/// Keep all seven UUID buffers readable until return. Transfer or destroy
/// a non-null result exactly once on its creating thread.
#[no_mangle]
pub unsafe extern "C" fn aven_general_updates_create(
    window: Bytes,
    startup: Bytes,
    default_browser: Bytes,
    sidebar: Bytes,
    switcher: Bytes,
    transparency: Bytes,
    updates: Bytes,
) -> *mut Ui {
    // SAFETY: all identity buffers live through construction.
    unsafe {
        let (Some(sites), Some(updates)) = (identity(transparency), identity(updates)) else {
            return std::ptr::null_mut();
        };
        general_probe(
            window,
            startup,
            default_browser,
            sidebar,
            switcher,
            [Some(sites), Some(updates)],
        )
    }
}

unsafe fn general_probe(
    window: Bytes,
    startup: Bytes,
    default_browser: Bytes,
    sidebar: Bytes,
    switcher: Bytes,
    [transparency, updates]: [Option<Id>; 2],
) -> *mut Ui {
    use aven_settings_view::general::{GeneralPane, Sessions};
    use eidos::{signal, style};
    // SAFETY: the caller lends these buffers until return.
    let (Some(window), Some(startup), Some(default_browser), Some(sidebar), Some(switcher)) = (unsafe {
        (
            identity(window),
            identity(startup),
            identity(default_browser),
            identity(sidebar),
            identity(switcher),
        )
    }) else {
        return std::ptr::null_mut();
    };
    let count = 4 + usize::from(transparency.is_some()) + usize::from(updates.is_some());
    let Some(sessions) = Sessions::new(startup, sidebar, switcher)
        .and_then(|s| s.with_default_browser(default_browser))
        .and_then(|sessions| match transparency {
            Some(id) => sessions.with_transparency(id),
            None => Some(sessions),
        })
        .and_then(|sessions| match updates {
            Some(id) => sessions.with_updates(id),
            None => Some(sessions),
        })
    else {
        return std::ptr::null_mut();
    };
    eidos::create_app(|| {
        let mut ui = Ui::new("General", "space.aven.generalpaneprobe", 480., 300.);
        let intents = ui.host_intents();
        let mounted = signal(false);
        let visible = mounted.clone();
        let pane = GeneralPane::mount(
            &mut ui,
            &window,
            sessions,
            |ui| {
                ui.column(style! {}, |_| {}).style(move || {
                    let height = if visible.get() { 500. } else { 0. };
                    style! {height:height,shrink:0}
                });
            },
            move |event| {
                intents.send(event);
            },
        );
        let active = RefCell::new(Some(pane));
        ui.on_snapshot(move |data| {
            let mut slot = active.borrow_mut();
            let pane = slot.as_mut().ok_or("Retired General pane")?;
            if !data.is_empty() && general_step(pane, data, count) {
                mounted.set(true);
                return Ok(());
            }
            slot.take();
            mounted.set(false);
            if data.is_empty() {
                Ok(())
            } else {
                Err("Invalid General step".into())
            }
        });
        ui
    })
}

fn general_step(
    pane: &mut aven_settings_view::general::GeneralPane,
    data: &[u8],
    count: usize,
) -> bool {
    use aven_settings_view::general::{Heading, OptionalGroups};
    let Some((header, payload)) = data.split_first_chunk::<9>() else {
        return false;
    };
    let revision = u64::from_le_bytes(header[1..].try_into().expect("eight revision bytes"));
    match (header[0], payload) {
        (1, frames) if frames.len() < count * 4097 && !frames.contains(&b'\r') => {
            let mut lines = frames.split(|&b| b == b'\n');
            let mut groups = [None; 6];
            for group in &mut groups[..count] {
                let Some(line) = lines.next() else {
                    return false;
                };
                if line.len() > 4096 || !line.starts_with(b"{") || !line.ends_with(b"}") {
                    return false;
                }
                *group = Some(line);
            }
            let [Some(startup), default_browser, Some(sidebar), Some(switcher), transparency, updates] =
                groups
            else {
                return false;
            };
            lines.next().is_none()
                && pane.publish(
                    revision,
                    [startup, sidebar, switcher],
                    OptionalGroups {
                        default_browser,
                        transparency,
                        updates,
                    },
                )
        }
        (2, [0]) => pane.reveal(revision, Heading::Startup),
        (2, [1]) => pane.reveal(revision, Heading::DefaultBrowser),
        (2, [2]) => pane.reveal(revision, Heading::Sidebar),
        (2, [3]) => pane.reveal(revision, Heading::Switcher),
        (2, [4]) if count >= 5 => pane.reveal(revision, Heading::Transparency),
        (2, [5]) if count == 6 => pane.reveal(revision, Heading::Updates),
        _ => false,
    }
}
