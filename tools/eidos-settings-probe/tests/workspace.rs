use aven_settings_probe::aven_workspace_probe_create;
use eidos::{
    eidos_ui_destroy, eidos_ui_event, eidos_ui_snapshot, eidos_ui_updates, Bytes, Commands, Ui,
};

struct Window(*mut Ui);

impl Drop for Window {
    fn drop(&mut self) {
        // The fixture owns the root for this thread and destroys it only here.
        unsafe { eidos_ui_destroy(self.0) }
    }
}

fn bytes(value: &[u8]) -> Bytes {
    Bytes {
        data: value.as_ptr(),
        len: value.len(),
    }
}

impl Window {
    fn drain(&self, expected: &[&str]) {
        let mut batch = Commands::default();
        let mut markers = Vec::new();
        // No other UI calls occur while inspecting the borrowed command data.
        unsafe {
            assert_eq!(eidos_ui_updates(self.0, &mut batch), 1);
            for index in 0..batch.len {
                let cmd = &*batch.data.add(index);
                if cmd.op == 30 {
                    assert!(cmd.text.len > 0);
                    markers.push(
                        std::str::from_utf8(std::slice::from_raw_parts(
                            cmd.text.data,
                            cmd.text.len,
                        ))
                        .unwrap()
                        .to_owned(),
                    );
                }
            }
        }
        assert_eq!(markers, expected);
    }

    fn id(&self, name: &str) -> u32 {
        let nodes = unsafe { (*self.0).inspect() };
        nodes
            .iter()
            .find(|n| n.label == name)
            .unwrap_or_else(|| {
                panic!(
                    "Missing {name} in {:?}",
                    nodes
                        .iter()
                        .map(|n| (&n.label, &n.text))
                        .collect::<Vec<_>>()
                )
            })
            .id
    }

    fn click(&self, id: u32, expected: &[&str]) {
        unsafe { eidos_ui_event(self.0, id, 0, bytes(&[]), 0) };
        self.drain(expected);
    }

    fn preview(&self, input: &[u8], allowed: bool) {
        assert_eq!(
            unsafe { eidos_ui_snapshot(self.0, bytes(input)) },
            i32::from(allowed)
        );
        self.drain(&[]);
    }

    fn interrupted(&self, visible: bool) {
        assert_eq!(
            unsafe { (*self.0).inspect() }
                .iter()
                .filter(|n| n.text == "Interrupted.zip")
                .count(),
            usize::from(visible)
        );
    }

    fn flyout(&self, allowed: bool) {
        assert_eq!(
            unsafe { eidos_ui_snapshot(self.0, bytes(b"open-downloads-library")) },
            i32::from(allowed)
        );
        self.drain(if allowed { &["downloads"] } else { &[] });
    }

    fn open(&self, platform: u32) {
        self.flyout(false);
        let entry = self.id("Downloads");
        if platform == 2 {
            self.click(entry, &["flyout"]);
            self.interrupted(true);
            assert!(unsafe { (*self.0).inspect() }
                .iter()
                .any(|n| n.text == "Downloading · 2 transfers"));
            self.preview(b"hide-recent", false);
            self.click(entry, &[]);
            self.flyout(true);
            let nodes = unsafe { (*self.0).inspect() };
            assert!(nodes.iter().any(|n| n.text == "Downloading"));
            assert!(!nodes.iter().any(|n| n.text.contains("2 transfers")));
        } else {
            self.click(entry, &["downloads"]);
        }
        self.click(entry, &[]);
        self.flyout(false);
        assert!(unsafe { (*self.0).inspect() }
            .iter()
            .any(|n| n.text == "Interrupted.zip"));
    }
}

fn exercise(platform: u32) {
    let root = Window(aven_workspace_probe_create(platform));
    assert!(!root.0.is_null());
    root.drain(&[]);
    let work = root.id("Work");
    root.click(work, &["collapse"]);
    root.click(work, &[]);
    root.interrupted(false);
    root.preview(b"hide-recent", false);
    root.preview(b"show-recent", true);
    root.preview(b"show-recent", false);
    root.interrupted(true);
    root.flyout(false);
    let pause = (platform == 2).then(|| root.id("Pause Example.txt"));
    root.preview(b"hide-recent", true);
    root.interrupted(false);
    root.preview(b"show-recent", true);
    if let Some(old) = pause {
        assert_ne!(old, root.id("Pause Example.txt"));
        assert_eq!(unsafe { eidos_ui_event(root.0, old, 0, bytes(&[]), 0) }, 0);
        root.drain(&[]);
    }
    root.open(platform);
    root.preview(b"show-recent", false);
    root.preview(b"hide-recent", false);
    root.interrupted(true);
    let back = root.id("Back to Browser");
    let spaces = root.id("Spaces");
    root.click(root.id("Archived Tabs"), &["archive"]);
    assert!(unsafe { (*root.0).inspect() }
        .iter()
        .any(|n| n.text == "東京"));
    assert_eq!(root.id("Spaces"), spaces);
    root.click(spaces, &["spaces"]);
    let tab = root.id("Tab Draft in Work");
    assert_eq!(root.id("Back to Browser"), back);
    root.click(back, &["back"]);
    root.click(tab, &[]);
    root.click(work, &[]);
    root.interrupted(false);
    root.click(root.id("Work"), &["collapse"]);
    root.open(platform);
    root.click(root.id("Spaces"), &["spaces"]);
    root.click(tab, &[]);
    root.click(back, &[]);
    let current = root.id("Tab Draft in Work");
    root.click(root.id("Spaces"), &["spaces"]);
    assert_eq!(root.id("Tab Draft in Work"), current);
    root.click(root.id("Tab Draft in Work"), &["tab"]);
    root.id("Space Work");
}

#[test]
fn windows_workspace() {
    exercise(2)
}
#[cfg(target_vendor = "apple")]
#[test]
fn mac_workspace() {
    exercise(1)
}

#[test]
fn archive_restore_acknowledges_only_the_current_workspace_grant() {
    const FIRST: &str = "Restore 東京, archive.invalid · recent";
    for (platform, prompt) in [
        (2, "Search Archived Tabs"),
        #[cfg(target_vendor = "apple")]
        (1, "Search Archived Tabs…"),
    ] {
        let root = Window(aven_workspace_probe_create(platform));
        assert!(!root.0.is_null());
        root.drain(&[]);
        root.open(platform);
        root.click(root.id("Archived Tabs"), &["archive"]);
        let editor = root.id(prompt);
        let back = root.id("Back to Browser");
        let first = root.id(FIRST);
        let sibling = root.id("Restore Archived Tab, archive.invalid · recent");
        root.click(
            root.id("Restore Internal, settings · recent · Unavailable"),
            &[],
        );
        // The owned UI and input bytes outlive each synchronous event.
        let press = |id| unsafe { eidos_ui_event(root.0, id, 0, bytes(&[]), 0) };
        eidos::batch(|| {
            press(first);
            press(sibling);
            press(first);
        });
        root.drain(&["restore"]);
        assert_eq!(root.id("Back to Browser"), back);
        assert_eq!(root.id(FIRST), first);
        root.click(first, &[]);

        assert_eq!(
            unsafe { eidos_ui_event(root.0, editor, 1, bytes("東京".as_bytes()), 0) },
            1
        );
        root.drain(&["edit"]);
        let filtered = root.id(FIRST);
        assert_ne!(first, filtered);
        root.click(first, &[]);
        let clear = root.id("Clear Search");
        eidos::batch(|| {
            press(clear);
            press(filtered);
        });
        root.drain(&["clear"]);
        assert_eq!(root.id(prompt), editor);
        let cleared = root.id(FIRST);
        assert_ne!(cleared, filtered);
        root.click(filtered, &[]);
        root.click(cleared, &["restore"]);
        root.click(cleared, &[]);

        root.click(back, &["back"]);
        root.open(platform);
        root.click(root.id("Archived Tabs"), &["archive"]);
        let reopened = root.id(FIRST);
        assert_ne!(reopened, cleared);
        root.click(cleared, &[]);
        let spaces = root.id("Spaces");
        eidos::batch(|| {
            press(spaces);
            press(reopened);
        });
        root.drain(&["spaces"]);
        root.click(reopened, &[]);
        root.click(root.id("Archived Tabs"), &["archive"]);
        root.click(reopened, &[]);
        root.click(
            root.id("Restore Archived Tab, archive.invalid · recent"),
            &["restore-other"],
        );
        root.click(root.id(FIRST), &[]);
    }
}
