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
