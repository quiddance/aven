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
