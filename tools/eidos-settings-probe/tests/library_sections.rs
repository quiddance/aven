//! Same interaction sequence for both host configurations. Synthetic labels only.
use aven_settings_probe::aven_workspace_probe_create;
use eidos::{
    eidos_ui_destroy, eidos_ui_event, eidos_ui_snapshot, eidos_ui_updates, Bytes, Commands, Ui,
};

struct Root(*mut Ui);

impl Drop for Root {
    fn drop(&mut self) {
        unsafe { eidos_ui_destroy(self.0) }
    }
}

fn bytes(text: &str) -> Bytes {
    Bytes {
        data: text.as_ptr(),
        len: text.len(),
    }
}

impl Root {
    fn markers(&self) -> Vec<Vec<u8>> {
        let mut commands = Commands::default();
        let mut markers = Vec::new();
        // The root owns each command until the next call. Copy markers immediately.
        unsafe {
            assert_eq!(eidos_ui_updates(self.0, &mut commands), 1);
            for i in 0..commands.len {
                let cmd = &*commands.data.add(i);
                if cmd.op == 30 {
                    assert!(cmd.text.len > 0);
                    markers.push(std::slice::from_raw_parts(cmd.text.data, cmd.text.len).to_vec());
                }
            }
        }
        markers
    }

    fn id(&self, label: &str) -> u32 {
        unsafe { (*self.0).inspect() }
            .iter()
            .find(|node| node.label == label)
            .unwrap_or_else(|| panic!("Missing {label}"))
            .id
    }
    fn contains(&self, text: &str) -> bool {
        unsafe { (*self.0).inspect() }
            .iter()
            .any(|node| node.text == text)
    }
    fn click(&self, id: u32) {
        unsafe {
            eidos_ui_event(self.0, id, 0, bytes(""), 0);
        }
    }
    fn edit(&self, id: u32, text: &str) -> i32 {
        unsafe { eidos_ui_event(self.0, id, 1, bytes(text), 0) }
    }
}

fn exercise(platform: u32, suffix: &str) {
    // The owning thread holds the root throughout. No borrowed output survives a call.
    let root = Root(aven_workspace_probe_create(platform));
    assert!(!root.0.is_null());
    root.click(root.id("Downloads"));
    if platform == 2 {
        assert_eq!(
            unsafe { eidos_ui_snapshot(root.0, bytes("open-downloads-library")) },
            1
        );
    }
    let field = |name: &str| root.id(&format!("Search {name}{suffix}"));
    let downloads = field("Downloads");
    assert!(root.contains("Done.txt"));
    assert_eq!(root.edit(downloads, "Interrupted"), 1);
    assert!(root.contains("Interrupted.zip") && !root.contains("Done.txt"));
    let old_clear = root.id("Clear Search");
    root.click(root.id("Media"));
    let media = field("Media & Clipboard");
    assert!(root.contains("Board notes") && root.contains("Studio.png"));
    let file = root.id("Recent Files, Studio.png, Image · Today");
    root.markers();
    eidos::batch(|| {
        assert_eq!(root.edit(media, "Studio"), 1);
        root.click(file);
    });
    assert_eq!(root.markers(), [b"edit".to_vec()]);
    root.click(old_clear);
    root.edit(downloads, "late");
    root.click(file);
    assert_eq!(media, field("Media & Clipboard"));
    assert!(!root.contains("Board notes") && root.contains("Studio.png"));
    let fresh = root.id("Recent Files, Studio.png, Image · Today");
    assert_ne!(file, fresh);
    root.click(fresh);
    assert_eq!(root.markers(), [b"selection".to_vec()]);
    root.id("Selected, Recent Files, Studio.png, Image · Today");
    root.click(root.id("Clear Search"));
    assert_eq!(media, field("Media & Clipboard"));
    assert!(root.contains("Board notes"));
    root.click(root.id("Archived Tabs"));
    let archive = field("Archived Tabs");
    assert_eq!(root.edit(archive, "東京"), 1);
    assert!(root.contains("東京") && !root.contains("Internal"));
    assert_eq!(root.edit(archive, "no match"), 1);
    assert!(root.contains(if platform == 1 {
        "No Archived Tabs"
    } else {
        "No Matches"
    }));
    root.click(root.id("Spaces"));
    root.edit(archive, "late");
    assert!(!unsafe { (*root.0).inspect() }
        .iter()
        .any(|n| n.label.starts_with("Search ")));
    root.click(root.id("Media"));
    assert_ne!(media, field("Media & Clipboard"));
    assert!(root.contains("Board notes"));
}

#[test]
fn windows_library_sections() {
    exercise(2, "")
}
#[cfg(target_vendor = "apple")]
#[test]
fn mac_library_sections() {
    exercise(1, "…")
}

// A long section must scroll within the drawer instead of growing the rail
// beyond the host. Fixed text measurements exercise both host layouts.
fn check_viewport(root: &Root) {
    unsafe extern "C" fn measure(
        _: *mut std::ffi::c_void,
        _: u32,
        _: f32,
        _: f32,
    ) -> eidos::UiSize {
        eidos::UiSize {
            width: 100.,
            height: 24.,
        }
    }
    let rail = root.id("Folios");
    let back = root.id("Back to Browser");
    let last = root.id("Sketch 34");
    let nodes = unsafe { (*root.0).inspect() };
    let mut ancestor = nodes.iter().find(|n| n.id == last).unwrap();
    while ancestor.kind != 6 {
        ancestor = nodes
            .iter()
            .find(|n| Some(n.id) == ancestor.parent)
            .unwrap();
    }
    let mut frames = eidos::Frames::default();
    // No other call into the root while the returned frames are borrowed.
    unsafe {
        assert_eq!(
            eidos::eidos_ui_layout(
                root.0,
                1080.,
                670.,
                Some(measure),
                std::ptr::null_mut(),
                &mut frames
            ),
            1
        );
        assert!(frames.len > 0);
        let output = std::slice::from_raw_parts(frames.data, frames.len);
        let frame = |id| output.iter().find(|f| f.id == id).unwrap();
        for f in [frame(rail), frame(back), frame(ancestor.id)] {
            assert!(
                f.y >= 0. && f.height > 0. && f.y + f.height <= 670.,
                "{f:?}"
            );
        }
        assert!(frame(last).y > frame(ancestor.id).y + frame(ancestor.id).height);
    }
}

fn folios(platform: u32, suffix: &str) {
    let root = Root(aven_workspace_probe_create(platform));
    assert!(!root.0.is_null());
    let snapshot = |name: &str| unsafe { eidos_ui_snapshot(root.0, bytes(name)) };
    let has = |label: &str| {
        unsafe { (*root.0).inspect() }
            .iter()
            .any(|node| node.label == label)
    };
    assert_eq!(snapshot("allow-sample-folios"), 0);
    root.click(root.id("Downloads"));
    if platform == 2 {
        assert_eq!(snapshot("open-downloads-library"), 1);
    }
    assert!(!has("Folios"));
    assert_eq!(snapshot("allow-sample-folios"), 1);
    assert_eq!(snapshot("allow-sample-folios"), 0);
    let detached = root.id("Folios");
    root.markers();
    eidos::batch(|| {
        assert_eq!(snapshot("revoke-sample-folios"), 1);
        assert_eq!(snapshot("allow-sample-folios"), 1);
    });
    root.click(detached);
    assert!(root.markers().is_empty());
    let rail = root.id("Folios");
    assert_ne!(rail, detached);
    root.click(rail);
    let prompt = format!("Search Folios{suffix}");
    let field = root.id(&prompt);
    check_viewport(&root);
    let draft = root.id("Board draft");
    root.markers();
    eidos::batch(|| {
        assert_eq!(root.edit(field, "Orbit"), 1);
        root.click(draft);
    });
    assert_eq!(root.markers(), [b"edit".to_vec()]);
    assert_eq!(field, root.id(&prompt));
    assert!(!has("Board draft"));
    root.click(root.id("Orbit notes"));
    assert_eq!(root.markers(), [b"folio-choice".to_vec()]);
    assert_eq!(root.edit(field, "none"), 1);
    assert!(root.contains("No matching Folios"));
    root.click(root.id("Clear Search"));
    assert_eq!(root.markers(), [b"edit".to_vec(), b"clear".to_vec()]);
    root.click(root.id("New Folio"));
    assert_eq!(root.markers(), [b"folio-new".to_vec()]);
    let select = root.id("Board draft");
    let create = root.id("New Folio");
    eidos::batch(|| {
        assert_eq!(snapshot("revoke-sample-folios"), 1);
        root.click(select);
        root.click(create);
    });
    assert!(!has("Folios") && !has(&prompt) && !has("New Folio"));
    assert!(!root.contains("Board draft") && !root.contains("Orbit notes"));
    assert!(root.contains("Interrupted.zip"));
    assert_eq!(snapshot("revoke-sample-folios"), 0);
    root.click(rail);
    assert_eq!(snapshot("allow-sample-folios"), 1);
    root.click(root.id("Folios"));
    assert_eq!(root.markers(), [b"folios".to_vec()]);
    assert_ne!(field, root.id(&prompt));
    root.edit(field, "late");
    root.click(select);
    root.click(create);
    assert!(root.markers().is_empty());
    root.click(root.id("Back to Browser"));
    assert_eq!(root.markers(), [b"back".to_vec()]);
    root.click(root.id("Downloads"));
    if platform == 2 {
        assert_eq!(snapshot("open-downloads-library"), 1);
    }
    assert!(!has("Folios"));
}

#[test]
fn windows_folios_require_access() {
    folios(2, "");
}

#[cfg(target_vendor = "apple")]
#[test]
fn mac_folios_require_access() {
    folios(1, "…");
}

#[path = "../../../platforms/desktop/settings-view/tests/support/native_menu.rs"]
mod native_menu;

#[test]
fn download_filters_stay_with_the_editor_and_expire_on_navigation() {
    for (platform, prompt) in [
        (2, "Search Downloads"),
        #[cfg(target_vendor = "apple")]
        (1, "Search Downloads…"),
    ] {
        let root = Root(aven_workspace_probe_create(platform));
        assert!(!root.0.is_null());
        root.click(root.id("Downloads"));
        if platform == 2 {
            assert_eq!(
                unsafe { eidos_ui_snapshot(root.0, bytes("open-downloads-library")) },
                1
            );
        }
        root.markers();
        let filter = root.id("Filter Downloads");
        let search = root.id(prompt);
        let open = |id| unsafe { native_menu::open_button(&mut *root.0, id, 0) };
        let reset = |menu: &[u8]| unsafe { native_menu::invoke(&mut *root.0, menu, 1) };
        assert!(root.contains("Today") && root.contains("Yesterday"));
        let pending = open(filter);
        eidos::batch(|| {
            assert_eq!(root.edit(search, "Interrupted"), 1);
            reset(&pending);
        });
        assert_eq!(root.markers(), [b"edit".to_vec()]);
        assert!(root.contains("Today") && !root.contains("Yesterday"));
        let current = open(filter);
        reset(&current);
        reset(&current);
        assert_eq!(root.markers(), [b"filter".to_vec()]);
        assert!(root.contains("Interrupted.zip") && !root.contains("Done.txt"));
        assert_eq!(root.edit(search, "Interruptedx"), 1);
        assert_eq!(root.markers(), [b"edit".to_vec()]);
        assert!(root.contains("No Matches") && !root.contains("Today"));
        root.click(root.id("Clear Search"));
        assert_eq!(root.markers(), [b"clear".to_vec()]);
        assert!(root.contains("Yesterday") && root.contains("Done.txt"));
        assert_eq!(root.id(prompt), search);
        assert_eq!(root.id("Filter Downloads"), filter);

        // A rail refresh alone keeps the section. Leaving it withdraws all proposals.
        root.click(root.id("Downloads"));
        assert_eq!(root.markers(), [b"downloads".to_vec()]);
        assert_eq!(root.id(prompt), search);
        reset(&open(filter));
        assert_eq!(root.markers(), [b"filter".to_vec()]);
        let stale = open(filter);
        let archive = root.id("Archived Tabs");
        eidos::batch(|| {
            root.click(archive);
            reset(&stale);
        });
        assert_eq!(root.markers(), [b"archive".to_vec()]);
        root.click(root.id("Downloads"));
        assert_eq!(root.markers(), [b"downloads".to_vec()]);
        assert_ne!(root.id(prompt), search);
        let fresh = root.id("Filter Downloads");
        assert_ne!(fresh, filter);
        reset(&stale);
        root.click(filter);
        root.edit(search, "late");
        assert!(root.markers().is_empty());
        let old_grant = open(fresh);
        eidos::batch(|| {
            for change in ["allow-sample-folios", "revoke-sample-folios"] {
                assert_eq!(unsafe { eidos_ui_snapshot(root.0, bytes(change)) }, 1);
            }
            reset(&old_grant);
        });
        assert!(root.markers().is_empty());
        let renewed = root.id("Filter Downloads");
        assert_ne!(renewed, fresh);
        let choices = open(renewed);
        // Work is proposal-only. A second invocation cannot replay it.
        for _ in 0..2 {
            unsafe { native_menu::invoke(&mut *root.0, &choices, 3) };
        }
        assert_eq!(root.markers(), [b"filter".to_vec()]);
    }
}

#[test]
fn revoking_folios_retires_section_actions_before_the_drawer_refreshes() {
    for platform in [
        2,
        #[cfg(target_vendor = "apple")]
        1,
    ] {
        for (section, label, marker) in [
            (
                "Media",
                "Recent Files, Studio.png, Image · Today",
                "selection",
            ),
            ("Spaces", "Tab Draft in Work", "tab"),
            (
                "Archived Tabs",
                "Restore 東京, archive.invalid · recent",
                "restore",
            ),
        ] {
            let root = Root(aven_workspace_probe_create(platform));
            assert!(!root.0.is_null());
            let snapshot = |input: &str| unsafe { eidos_ui_snapshot(root.0, bytes(input)) };
            root.click(root.id("Downloads"));
            if platform == 2 {
                assert_eq!(snapshot("open-downloads-library"), 1);
            }
            assert_eq!(snapshot("allow-sample-folios"), 1);
            root.click(root.id(section));
            let stale = root.id(label);
            root.markers();
            eidos::batch(|| {
                assert_eq!(snapshot("revoke-sample-folios"), 1);
                root.click(stale);
            });
            assert!(
                root.markers().is_empty(),
                "{section} accepted a retired action"
            );
            let fresh = root.id(label);
            assert_ne!(fresh, stale);
            root.click(fresh);
            assert_eq!(root.markers(), [marker.as_bytes()]);
        }
    }
}

#[test]
fn shared_header_frames_one_retained_editor_per_section() {
    for (platform, suffix) in [
        (2, ""),
        #[cfg(target_vendor = "apple")]
        (1, "…"),
    ] {
        for (section, name, query) in [
            ("Downloads", "Downloads", "Interrupted"),
            ("Media", "Media & Clipboard", "Studio"),
            ("Archived Tabs", "Archived Tabs", "東京"),
        ] {
            let root = Root(aven_workspace_probe_create(platform));
            assert!(!root.0.is_null());
            root.click(root.id("Downloads"));
            if platform == 2 {
                assert_eq!(
                    unsafe { eidos_ui_snapshot(root.0, bytes("open-downloads-library")) },
                    1
                );
            }
            let downloads = section == "Downloads";
            if !downloads {
                root.click(root.id(section));
            }
            root.markers();
            let prompt = format!("Search {name}{suffix}");
            let field = root.id(&prompt);
            assert_eq!(root.edit(field, query), 1);
            assert_eq!(root.markers(), [b"edit".to_vec()]);
            let nodes = unsafe { (*root.0).inspect() };
            let node = |id| nodes.iter().find(|n| n.id == id).unwrap();
            assert_eq!(node(field).text, query);
            assert_eq!(nodes.iter().filter(|n| n.label == prompt).count(), 1);
            let filter = nodes.iter().find(|n| n.label == "Filter Downloads");
            assert_eq!(filter.is_some(), downloads);
            let mut frames = eidos::Frames::default();
            // SAFETY: Inspect only the initial layout before the next call on this root.
            let layout = unsafe {
                assert_eq!(
                    eidos::eidos_ui_layout(
                        root.0,
                        1080.,
                        670.,
                        None,
                        std::ptr::null_mut(),
                        &mut frames
                    ),
                    1
                );
                assert!(frames.len > 0 && !frames.data.is_null());
                std::slice::from_raw_parts(frames.data, frames.len)
            };
            let bounds = |id| layout.iter().find(|f| f.id == id).unwrap();
            let editor = node(node(field).parent.unwrap());
            let row = std::iter::successors(Some(editor), |n| n.parent.map(node))
                .skip(1)
                .find(|n| n.kind == 1)
                .unwrap();
            let row = bounds(row.id);
            let editor = bounds(editor.id);
            assert_eq!(
                (editor.x - row.x, editor.y - row.y, editor.height),
                (12., 12., 42.)
            );
            assert_eq!(row.height, 66.);
            if section == "Media" {
                let clipboard = nodes.iter().find(|n| n.text == "Clipboard").unwrap();
                let heading = bounds(clipboard.parent.unwrap());
                assert_eq!(heading.y, row.y + row.height);
                assert_eq!(heading.x, row.x + 12.);
            }
            if section == "Archived Tabs" {
                let restore = nodes
                    .iter()
                    .find(|n| n.label.starts_with("Restore 東京,"))
                    .unwrap();
                let button = bounds(restore.id);
                assert_eq!(button.x, row.x + 12.);
                assert_eq!(button.width, row.width - 24.);
            }
            let mut right = editor.x + editor.width;
            if let Some(button) = filter {
                let trailing = bounds(button.id);
                assert_eq!(trailing.x - right, 8.);
                right = trailing.x + trailing.width;
            }
            assert_eq!(row.x + row.width - right, 12.);
            root.click(root.id("Clear Search"));
            assert_eq!(root.markers(), [b"clear".to_vec()]);
            assert_eq!(root.id(&prompt), field);
            assert!(unsafe { (*root.0).inspect() }
                .iter()
                .any(|n| n.id == field && n.text.is_empty()));
        }
    }
}
