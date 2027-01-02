use aven_settings_probe::aven_settings_probe_create;
use eidos::{
    eidos_ui_destroy, eidos_ui_event, eidos_ui_snapshot, eidos_ui_updates, Bytes, Commands, Ui,
};
use serde_json::{json, Value};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const PEER: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000003";

fn bytes(input: &[u8]) -> Bytes {
    Bytes {
        data: input.as_ptr(),
        len: input.len(),
    }
}

fn fixture(index: usize) -> Value {
    serde_json::from_str::<Vec<Value>>(include_str!(
        "../../../platforms/desktop/settings-view/tests/fixtures/navigation-v1.json"
    ))
    .unwrap()
    .remove(index)
}

struct Root(*mut Ui);

// The test owns the root on this thread. Each input and borrowed output lives
// through its synchronous call. Only owned values escape the command batch.
impl Root {
    fn new(window: &str, session: &str) -> Self {
        let ptr = unsafe {
            aven_settings_probe_create(bytes(window.as_bytes()), bytes(session.as_bytes()))
        };
        assert!(!ptr.is_null());
        let mut root = Self(ptr);
        assert!(root.drain().is_empty());
        assert!(root.node("General").is_none());
        root
    }

    fn node(&self, label: &str) -> Option<u32> {
        unsafe { (*self.0).inspect() }
            .into_iter()
            .find(|n| n.label == label)
            .map(|n| n.id)
    }

    fn apply(&mut self, rev: u64, frame: Option<&Value>) -> bool {
        let mut payload = rev.to_le_bytes().to_vec();
        if let Some(frame) = frame {
            payload.extend(serde_json::to_vec(frame).unwrap());
        }
        let result = unsafe { eidos_ui_snapshot(self.0, bytes(&payload)) };
        assert!(self.drain().is_empty());
        result == 1
    }

    fn click(&mut self, id: u32) -> Vec<Vec<u8>> {
        unsafe { eidos_ui_event(self.0, id, 0, bytes(&[]), 0) };
        self.drain()
    }

    fn drain(&mut self) -> Vec<Vec<u8>> {
        self.updates(|_| {})
    }

    fn updates(&mut self, mut observe: impl FnMut(&eidos::Command)) -> Vec<Vec<u8>> {
        let mut commands = Commands::default();
        let mut result = Vec::new();
        unsafe {
            assert_eq!(eidos_ui_updates(self.0, &mut commands), 1);
            for index in 0..commands.len {
                let cmd = &*commands.data.add(index);
                observe(cmd);
                if cmd.op == 30 {
                    // EIDOS_HOST_INTENT
                    assert!(cmd.text.len > 0);
                    result.push(std::slice::from_raw_parts(cmd.text.data, cmd.text.len).to_vec());
                }
            }
        }
        result
    }
}

impl Drop for Root {
    fn drop(&mut self) {
        unsafe { eidos_ui_destroy(self.0) }
    }
}

#[test]
fn scoped_factories_route_exact_intents_and_retire_independently() {
    let mut a = Root::new(WINDOW, SESSION);
    let mut b = Root::new(PEER, WINDOW);
    let mac = fixture(0);
    let mut windows = fixture(1)["frame"].take();
    windows["window"] = json!(PEER);
    windows["session"] = json!(WINDOW);
    assert!(a.apply(1, Some(&mac["frame"])));
    assert!(b.apply(1, Some(&windows)));
    let general = a.node("General").unwrap();
    let account = a.node("Identity 🗝").unwrap();
    assert!(b.node("Identity 🗝").is_none());
    for (label, key) in [("Back to General", "back"), ("Dock Icon", "selectIcon")] {
        let id = a.node(label).unwrap();
        assert_eq!(a.click(id), [mac[key].as_str().unwrap().as_bytes()]);
        assert!(b.drain().is_empty());
    }
    let mut replacement = mac["frame"].clone();
    replacement["rows"].as_array_mut().unwrap().remove(1);
    replacement["revision"] = json!(2);
    assert!(a.apply(2, Some(&replacement)));
    assert!(!a.apply(1, Some(&mac["frame"])));
    assert_eq!(a.node("General"), Some(general));
    assert!(a.node("Identity 🗝").is_none());
    assert!(a.click(account).is_empty());
    assert!(a.apply(3, None));
    assert!(a.node("General").is_none());
    assert!(a.click(general).is_empty());
    drop(a);
    let icon = b.node("App Icon").unwrap();
    assert_eq!(
        b.click(icon),
        [format!("1|{PEER}|{WINDOW}|1|10").into_bytes()]
    );
}

#[test]
fn identifiers_are_external_and_invalid_deliveries_cannot_rebind() {
    for (window, session) in [
        ("bad", SESSION),
        (WINDOW, ""),
        (WINDOW, "aaaaaaaa-bbbb-cccc-dddd-000000000002"),
    ] {
        let ptr = unsafe {
            aven_settings_probe_create(bytes(window.as_bytes()), bytes(session.as_bytes()))
        };
        assert!(ptr.is_null());
    }
    let mut root = Root::new(WINDOW, SESSION);
    let mut frame = fixture(0)["frame"].take();
    assert!(!root.apply(0, None));
    frame["session"] = json!(PEER);
    assert!(!root.apply(1, Some(&frame)));
    frame["session"] = json!(SESSION);
    assert!(!root.apply(1, Some(&frame)));
    assert!(!root.apply(2, Some(&frame)));
    frame["revision"] = json!(3);
    frame["window"] = json!(PEER);
    assert!(!root.apply(3, Some(&frame)));
    assert!(root.node("General").is_none());
    frame["window"] = json!(WINDOW);
    frame["revision"] = json!(4);
    frame["enabled"] = json!(false);
    assert!(root.apply(4, Some(&frame)));
    let disabled = root.node("Privacy").unwrap();
    assert!(root.click(disabled).is_empty());
    assert!(root.apply(5, None));
    assert!(root.node("Privacy").is_none());
}

#[test]
fn page_factory_requires_a_known_platform_and_a_bound_window() {
    use aven_settings_probe::aven_page_slot_probe_create;
    // SAFETY: static byte slices and synchronous creation. Each valid root
    // is destroyed by Root on this thread.
    unsafe {
        let window = WINDOW.as_bytes();
        assert!(aven_page_slot_probe_create(bytes(b"bad"), 1).is_null());
        for invalid in [0, 3, u8::MAX] {
            assert!(aven_page_slot_probe_create(bytes(window), invalid).is_null());
        }
        for platform in [1, 2] {
            let ptr = aven_page_slot_probe_create(bytes(window), platform);
            assert!(!ptr.is_null());
            let mut root = Root(ptr);
            let mut slots = Vec::new();
            let intents = root.updates(|command| {
                let ext = command.native_extension;
                if ext.version == 1
                    && ext.name.len > 0
                    && std::slice::from_raw_parts(ext.name.data, ext.name.len) == b"space.aven.page"
                {
                    assert_eq!(ext.properties.len, 8);
                    assert_eq!(std::slice::from_raw_parts(ext.properties.data, 8), [0; 8]);
                    slots.push(command.id);
                }
            });
            assert_eq!(slots.len(), 1);
            assert!(intents.is_empty());
        }
    }
}

#[test]
fn named_desktop_factory_matches_swift_fixture_bytes() {
    use aven_settings_probe::aven_desktop_probe_create;
    let window = b"AAAAAAAA-BBBB-CCCC-DDDD-000000000000";
    // SAFETY: buffers live through creation and Root owns the successful result on this thread.
    let ptr = unsafe {
        assert!(aven_desktop_probe_create(bytes(b"bad")).is_null());
        aven_desktop_probe_create(bytes(window))
    };
    assert!(!ptr.is_null());
    let mut root = Root(ptr);
    assert!(root.drain().is_empty());
    let frames =
        include_str!("../../../platforms/desktop/desktop-view/tests/fixtures/window-v1.jsonl");
    let events = include_str!(
        "../../../platforms/desktop/desktop-view/tests/fixtures/window-events-v1.jsonl"
    );
    let mut expected = events.lines();
    let mut ids = None;
    assert_eq!(frames.lines().count(), 3);
    for (i, frame) in frames.lines().enumerate() {
        // SAFETY: the fixture is static and the root remains live until the loop ends.
        assert_eq!(
            unsafe { eidos_ui_snapshot(root.0, bytes(frame.as_bytes())) },
            1
        );
        assert!(root.drain().is_empty());
        let controls =
            ["Regular, Active", "New Document", "Find Next"].map(|label| root.node(label));
        if i == 2 {
            assert_eq!(controls, [None; 3]);
        } else {
            let current = controls.map(Option::unwrap);
            assert_eq!(*ids.get_or_insert(current), current);
            for id in current {
                assert_eq!(root.click(id), [expected.next().unwrap().as_bytes()]);
            }
        }
    }
    assert!(expected.next().is_none());
    for id in ids.unwrap() {
        assert!(root.click(id).is_empty());
    }
}

// QUI-579, 31 December 2026: Aven b45c8a84 toolbar fixtures and host placements,
// with Eidos 76758d57 EIDOS_SET_BUTTON_HINT (52) on the retained address control.
const TOOLBAR: &str = include_str!("fixtures/toolbar-native-v1.jsonl");

fn toolbar(platform: u32) -> Root {
    // SAFETY: the UUID is static, and Root owns the returned UI on this thread.
    let ptr = unsafe {
        aven_settings_probe::aven_toolbar_probe_create(bytes(WINDOW.as_bytes()), platform)
    };
    assert!(!ptr.is_null());
    let mut root = Root(ptr);
    assert!(root.drain().is_empty());
    root
}

#[test]
fn toolbar_native_fixture_changes_only_the_second_warning() {
    let common =
        include_str!("../../../platforms/desktop/toolbar-view/tests/fixtures/toolbar-v1.jsonl");
    assert_eq!(TOOLBAR.lines().count(), 6);
    assert_eq!(common.lines().count(), 6);
    for (i, (source, native)) in common.lines().zip(TOOLBAR.lines()).enumerate() {
        let mut expected: Value = serde_json::from_str(source).unwrap();
        if i == 1 {
            expected["address"]["hint"] = json!("Connection is not secure");
        }
        assert_eq!(expected, serde_json::from_str::<Value>(native).unwrap());
    }
}

#[test]
fn both_toolbar_styles_refresh_hints_route_actions_and_revoke() {
    for platform in [1, 2] {
        let mut root = toolbar(platform);
        let mut retained = None;
        for (i, frame) in TOOLBAR.lines().enumerate() {
            // SAFETY: the static frame and root remain live throughout the call.
            assert_eq!(
                unsafe { eidos_ui_snapshot(root.0, bytes(frame.as_bytes())) },
                1
            );
            let data: Value = serde_json::from_str(frame).unwrap();
            let label = match (platform, i) {
                (1, _) => "Address bar",
                (_, 1) => "Not secure, example.test",
                _ => data["address"]["label"].as_str().unwrap(),
            };
            let address = root.node(label).unwrap();
            if i < 5 {
                assert_eq!(*retained.get_or_insert(address), address);
            } else {
                assert_ne!(retained, Some(address));
            }
            let mut commands = Commands::default();
            let mut hint = None;
            // SAFETY: inspect the owned batch synchronously, copying bytes before another call.
            unsafe {
                assert_eq!(eidos_ui_updates(root.0, &mut commands), 1);
                for j in 0..commands.len {
                    let cmd = &*commands.data.add(j);
                    assert_ne!(cmd.op, 30);
                    if cmd.op == 52 && cmd.id == address {
                        let text = if cmd.text.len == 0 {
                            vec![]
                        } else {
                            std::slice::from_raw_parts(cmd.text.data, cmd.text.len).to_vec()
                        };
                        assert!(hint.replace(text).is_none());
                    }
                }
            }
            if i == 1 || i == 2 {
                let expected = match (platform, i) {
                    (_, 1) => "Connection is not secure",
                    (1, _) => "",
                    _ => "Open Location",
                };
                assert_eq!(hint.as_deref(), Some(expected.as_bytes()));
            }
            if i == 5 {
                assert!(root.click(retained.unwrap()).is_empty());
            }
            let (id, key, action) = match i {
                0 | 5 => (address, "address", "edit-current"),
                _ => {
                    let (title, action) = [
                        ("Back", "back"),
                        ("Forward", "forward"),
                        ("Stop", "stop"),
                        ("Reload", "reload"),
                    ][i - 1];
                    // SAFETY: copy the matching control ID on the creating thread.
                    let node = unsafe { (*root.0).inspect() }
                        .into_iter()
                        .find(|n| n.text == title)
                        .unwrap();
                    (node.id, "navigation", action)
                }
            };
            let token = data[key]["token"].as_str().unwrap();
            assert_eq!(
                root.click(id),
                [format!("1|{WINDOW}|{token}|{action}").into_bytes()]
            );
            assert!(root.click(address).is_empty());
        }
        // SAFETY: the empty slice is valid for the entire synchronous clear.
        assert_eq!(unsafe { eidos_ui_snapshot(root.0, bytes(&[])) }, 1);
        assert!(root.drain().is_empty());
        assert!(unsafe { (*root.0).inspect() }
            .iter()
            .all(|n| n.label.is_empty() && n.text.is_empty()));
    }
}

#[test]
fn toolbar_rejects_invalid_platform_owner_and_snapshot() {
    for (window, platform) in [
        (WINDOW, 0),
        (WINDOW, 3),
        (WINDOW, u32::MAX),
        ("bad", 1),
        ("", 2),
    ] {
        // SAFETY: inputs are static, and invalid calls must not create a UI.
        assert!(unsafe {
            aven_settings_probe::aven_toolbar_probe_create(bytes(window.as_bytes()), platform)
        }
        .is_null());
    }
    let first = TOOLBAR.lines().next().unwrap();
    for invalid in [
        first.to_string(),
        first.replace(WINDOW, PEER),
        "{".to_owned(),
    ] {
        let root = toolbar(1);
        // SAFETY: both inputs remain live; drop this root immediately after rejection.
        unsafe {
            assert_eq!(eidos_ui_snapshot(root.0, bytes(first.as_bytes())), 1);
            assert_eq!(eidos_ui_snapshot(root.0, bytes(invalid.as_bytes())), 0);
        }
    }
}

const PERMISSION: &str =
    include_str!("../../../platforms/desktop/permission-view/tests/fixtures/permission-v1.jsonl");

fn permission(window: &str, platform: u32) -> Root {
    // SAFETY: the supplied UUID lives through this call. Root owns the resulting UI.
    let ptr = unsafe {
        aven_settings_probe::aven_permission_probe_create(bytes(window.as_bytes()), platform)
    };
    assert!(!ptr.is_null());
    let mut root = Root(ptr);
    assert!(root.drain().is_empty());
    root
}

#[test]
fn permission_sequences_emit_scoped_single_use_decisions() {
    assert_eq!(PERMISSION.lines().count(), 4);
    for platform in [1, 2] {
        let mut root = permission(WINDOW, platform);
        let mut previous = None;
        for (index, line) in PERMISSION.lines().chain([""]).enumerate() {
            // SAFETY: inspect the owned root synchronously and copy node snapshots.
            let nodes = unsafe {
                assert_eq!(eidos_ui_snapshot(root.0, bytes(line.as_bytes())), 1);
                (*root.0).inspect()
            };
            assert!(root.drain().is_empty());
            if let Some(id) = previous {
                assert!(root.click(id).is_empty());
            }
            let find = |text: &str| {
                nodes
                    .iter()
                    .find(|node| node.text == text)
                    .map(|node| node.id)
            };
            if line.is_empty() {
                assert!(nodes.iter().all(|node| node.text.is_empty()));
                continue;
            }
            assert_eq!(find("Allow This Time").is_some(), index < 2);
            let (label, action) = match index {
                0 => ("Allow", None),
                1 => ("Allow This Time", Some("allow-once")),
                2 => ("Don’t Allow", Some("block")),
                3 => ("Allow", Some("allow")),
                _ => unreachable!(),
            };
            let id = find(label).unwrap();
            let events = root.click(id);
            if let Some(action) = action {
                assert_eq!(
                    events,
                    [format!(
                        "1|{WINDOW}|AAAAAAAA-BBBB-CCCC-DDDD-{:012}|{action}",
                        11 + index
                    )
                    .into_bytes()]
                );
            } else {
                assert!(events.is_empty());
            }
            assert!(root.click(id).is_empty());
            previous = Some(id);
        }
    }
}

#[test]
fn permission_factory_rejects_invalid_owner_platform_or_sequence() {
    for (window, platform) in [(WINDOW, 0), (WINDOW, 3), ("bad", 1)] {
        // SAFETY: inputs are static, and invalid calls must not create a UI.
        assert!(unsafe {
            aven_settings_probe::aven_permission_probe_create(bytes(window.as_bytes()), platform)
        }
        .is_null());
    }
    let first = PERMISSION.lines().next().unwrap();
    let second = PERMISSION.lines().nth(1).unwrap();
    for (window, frames) in [
        (PEER, vec![first]),
        (WINDOW, vec![second]),
        (WINDOW, vec![first, ""]),
        (WINDOW, vec![first, second, second]),
    ] {
        let root = permission(window, 2);
        let last = frames.len() - 1;
        for (i, line) in frames.into_iter().enumerate() {
            // SAFETY: the borrowed frame is static and the owned root drops after rejection.
            assert_eq!(
                unsafe { eidos_ui_snapshot(root.0, bytes(line.as_bytes())) },
                i32::from(i != last)
            );
        }
    }
}

const DOWNLOADS: &str =
    include_str!("../../../platforms/desktop/download-view/tests/fixtures/download-v1.jsonl");

fn download_root(window: &str, platform: u32) -> Root {
    // SAFETY: the UUID lives through this call. The owned synthetic root never renders native icons.
    let ptr = unsafe {
        aven_settings_probe::aven_download_probe_create(bytes(window.as_bytes()), platform)
    };
    assert!(!ptr.is_null());
    let mut root = Root(ptr);
    assert!(root.drain().is_empty());
    root
}

fn download_snapshot(root: &mut Root, line: &str) -> bool {
    // SAFETY: the owned root and borrowed snapshot live through this synchronous call.
    unsafe { eidos_ui_snapshot(root.0, bytes(line.as_bytes())) == 1 }
}

#[test]
fn download_actions_are_scoped_single_use_and_cleared() {
    assert_eq!(DOWNLOADS.lines().count(), 2);
    for (platform, index, label, row, verb) in [
        (2, 0, "Pause Example.txt", 21, "pause"),
        (2, 0, "Cancel Example.txt", 21, "cancel"),
        (2, 0, "Resume Résumé.pdf", 22, "resume"),
        #[cfg(target_vendor = "apple")]
        (1, 1, "Pause Download", 31, "resume"),
    ] {
        let mut root = download_root(WINDOW, platform);
        assert!(download_snapshot(
            &mut root,
            DOWNLOADS.lines().nth(index).unwrap()
        ));
        assert!(root.drain().is_empty());
        let id = root.node(label).unwrap();
        let expected = format!(
            "1|{WINDOW}|AAAAAAAA-BBBB-CCCC-DDDD-{:012}|AAAAAAAA-BBBB-CCCC-DDDD-{row:012}|{verb}",
            11 + index
        );
        assert_eq!(root.click(id), [expected.into_bytes()]);
        assert!(root.click(id).is_empty());
        assert!(download_snapshot(&mut root, ""));
        assert!(root.drain().is_empty());
        assert!(root.node(label).is_none());
        assert!(root.click(id).is_empty());
        assert!(!download_snapshot(&mut root, ""));
    }
}

#[test]
fn download_rejects_wrong_owner_platform_reordered_or_modified_frames() {
    for (window, platform) in [(WINDOW, 0), (WINDOW, 3), ("bad", 2)] {
        // SAFETY: static inputs. Invalid calls must return null.
        assert!(unsafe {
            aven_settings_probe::aven_download_probe_create(bytes(window.as_bytes()), platform)
        }
        .is_null());
    }
    let win = DOWNLOADS.lines().next().unwrap();
    let mac = DOWNLOADS.lines().nth(1).unwrap();
    for (window, platform, line) in [
        (PEER, 2, win),
        (WINDOW, 2, mac),
        (WINDOW, 2, ""),
        (WINDOW, 2, &win.replace("0.25", "0.4")),
        #[cfg(target_vendor = "apple")]
        (WINDOW, 1, win),
    ] {
        let mut root = download_root(window, platform);
        assert!(!download_snapshot(&mut root, line));
    }
    let mut root = download_root(WINDOW, 2);
    assert!(download_snapshot(&mut root, win));
    assert!(!download_snapshot(&mut root, win));
}

fn reveal_root(window: &str, platform: u32) -> Option<Root> {
    // SAFETY: the UUID is borrowed for the call and no native icons render.
    let ptr = unsafe {
        aven_settings_probe::aven_download_reveal_probe_create(bytes(window.as_bytes()), platform)
    };
    if ptr.is_null() {
        return None;
    }
    let mut root = Root(ptr);
    assert!(root.drain().is_empty());
    Some(root)
}

#[test]
fn download_reveal_is_scoped_to_one_synthetic_row_and_clear() {
    for (platform, label) in [
        (2, "Show Row 0 in File Explorer"),
        #[cfg(target_vendor = "apple")]
        (1, "Show Row 0 in Finder"),
    ] {
        let mut root = reveal_root(WINDOW, platform).unwrap();
        assert!(root.node(label).is_none());
        assert!(download_snapshot(&mut root, "reveal"));
        assert!(root.drain().is_empty());
        assert_eq!(root.node("Actions for Row 0").is_some(), platform == 2);
        let id = root.node(label).unwrap();
        let expected = format!("1|{WINDOW}|AAAAAAAA-BBBB-CCCC-DDDD-000000000011|AAAAAAAA-BBBB-CCCC-DDDD-000000000050|reveal");
        assert_eq!(root.click(id), [expected.into_bytes()]);
        assert!(root.click(id).is_empty());
        assert!(download_snapshot(&mut root, ""));
        assert!(root.drain().is_empty());
        assert!(root.node(label).is_none());
        assert!(root.node("Actions for Row 0").is_none());
        assert!(root.click(id).is_empty());
        assert!(!download_snapshot(&mut root, "reveal"));
    }
}

#[test]
fn download_reveal_rejects_unknown_owner_platform_payload_and_replay() {
    for (window, platform) in [(WINDOW, 0), (WINDOW, 3), ("bad", 2)] {
        assert!(reveal_root(window, platform).is_none());
    }
    for (window, line) in [
        (PEER, "reveal"),
        (WINDOW, ""),
        (WINDOW, "Reveal"),
        (WINDOW, DOWNLOADS.lines().next().unwrap()),
    ] {
        let mut root = reveal_root(window, 2).unwrap();
        assert!(!download_snapshot(&mut root, line));
    }
    let mut root = reveal_root(WINDOW, 2).unwrap();
    assert!(download_snapshot(&mut root, "reveal"));
    assert!(!download_snapshot(&mut root, "reveal"));
}

const SEARCH: &str =
    include_str!("../../../platforms/desktop/settings-view/tests/fixtures/search-v1.jsonl");

fn search_root(window: &str, session: &str) -> Option<Root> {
    // SAFETY: both buffers live through this call. Headless tests never render the font.
    let ptr = unsafe {
        aven_settings_probe::aven_search_probe_create(
            bytes(window.as_bytes()),
            bytes(session.as_bytes()),
        )
    };
    if ptr.is_null() {
        return None;
    }
    let mut root = Root(ptr);
    assert!(root.drain().is_empty());
    Some(root)
}

fn search_frame(root: &mut Root, frame: &str) -> Option<(u32, u64)> {
    // SAFETY: the root owns the UI and the frame lives through this call.
    assert_eq!(
        unsafe { eidos_ui_snapshot(root.0, bytes(frame.as_bytes())) },
        1
    );
    let mut popup = None;
    let events = root.updates(|command| {
        if command.op == 56 && command.checked == 1 {
            assert!(command.text.len >= 8);
            // SAFETY: copy the Eidos list revision while the batch is borrowed.
            let prefix = unsafe { std::slice::from_raw_parts(command.text.data, 8) };
            popup = Some((command.id, u64::from_le_bytes(prefix.try_into().unwrap())));
        }
    });
    assert!(events.is_empty());
    popup
}

fn search_event(root: &mut Root, field: u32, kind: u32, payload: &[u8]) -> Vec<Vec<u8>> {
    // SAFETY: all inputs live through the synchronous event.
    assert_eq!(
        unsafe { eidos_ui_event(root.0, field, kind, bytes(payload), 0) },
        1
    );
    root.drain()
}

fn packet(revision: u64, index: u32) -> Vec<u8> {
    let mut payload = revision.to_le_bytes().to_vec();
    payload.extend(index.to_le_bytes());
    payload
}

#[test]
fn search_suggestions_route_only_current_submissions_and_back() {
    let catalog = include_str!("../../../platforms/desktop/icons/aven_font_icons.h");
    assert!(catalog.contains(r#"{L"arrow.left", L"\uF018""#));
    assert!(catalog.contains(r#"{L"magnifyingglass", L"\uF132""#));
    let mut root = search_root(WINDOW, PEER).unwrap();
    let mut frames = SEARCH.lines();
    let field = root.node("Find a setting").unwrap();
    let first = search_frame(&mut root, frames.next().unwrap());
    let action = |suffix: &str| format!("1|{WINDOW}|{PEER}|{suffix}").into_bytes();
    // Eidos registers the native suggestion event binding only on Windows.
    #[cfg(target_os = "windows")]
    let chosen = {
        let (id, revision) = first.unwrap();
        assert_eq!(id, field);
        let chosen = packet(revision, 1);
        assert_eq!(search_event(&mut root, field, 10, &chosen), [b"visible:1"]);
        assert!(search_event(&mut root, field, 8, &chosen).is_empty());
        assert_eq!(
            search_event(&mut root, field, 9, &chosen),
            [action("1|pick:1")]
        );
        assert!(search_event(&mut root, field, 9, &chosen).is_empty());
        chosen
    };
    #[cfg(not(target_os = "windows"))]
    {
        assert!(first.is_none());
        assert_eq!(search_event(&mut root, field, 3, b""), [action("1|enter")]);
    }
    assert!(search_frame(&mut root, frames.next().unwrap()).is_none());
    let back = root.node("Back").unwrap();
    assert_eq!(root.click(back), [action("2|back")]);
    let popup = search_frame(&mut root, frames.next().unwrap());
    assert_eq!(
        popup.map(|(id, _)| id),
        cfg!(target_os = "windows").then_some(field)
    );
    assert_eq!(root.node("Find a setting"), Some(field));
    assert!(root.click(back).is_empty());
    assert!(search_event(&mut root, field, 3, b"").is_empty());
    let popup = search_frame(&mut root, frames.next().unwrap());
    assert_eq!(
        popup.map(|(id, _)| id),
        cfg!(target_os = "windows").then_some(field)
    );
    assert_eq!(root.node("Find a setting"), Some(field));
    #[cfg(target_os = "windows")]
    assert!(search_event(&mut root, field, 9, &chosen).is_empty());
    assert_eq!(search_event(&mut root, field, 3, b""), [action("4|enter")]);
    assert!(search_frame(&mut root, frames.next().unwrap()).is_none());
    assert!(frames.next().is_none());
    let last = root.node("Back").unwrap();
    assert!(search_frame(&mut root, "").is_none());
    assert!(root.node("Back").is_none());
    assert!(root.click(last).is_empty());
}

#[test]
fn search_edit_revokes_results_without_forwarding_text() {
    let mut root = search_root(WINDOW, PEER).unwrap();
    search_frame(&mut root, SEARCH.lines().next().unwrap());
    let field = root.node("Find a setting").unwrap();
    assert_eq!(search_event(&mut root, field, 1, b"synthetic"), [b"edit"]);
    assert!(search_event(&mut root, field, 3, b"").is_empty());
}

#[cfg(target_os = "windows")]
#[test]
fn search_dismissal_revokes_results() {
    let mut root = search_root(WINDOW, PEER).unwrap();
    let (field, revision) = search_frame(&mut root, SEARCH.lines().next().unwrap()).unwrap();
    assert_eq!(
        search_event(&mut root, field, 10, &packet(revision, 0)),
        [b"hidden:1"]
    );
    assert!(search_event(&mut root, field, 9, &packet(revision, 0)).is_empty());
    assert!(search_event(&mut root, field, 3, b"").is_empty());
}

#[test]
fn search_rejects_wrong_owner_session_or_sequence() {
    assert!(search_root("", PEER).is_none());
    assert!(search_root(WINDOW, "").is_none());
    let first = SEARCH.lines().next().unwrap();
    for (window, session, frame) in [
        (SESSION, PEER, first),
        (WINDOW, SESSION, first),
        (WINDOW, PEER, SEARCH.lines().nth(1).unwrap()),
        (WINDOW, PEER, ""),
        (WINDOW, PEER, "{}"),
    ] {
        let root = search_root(window, session).unwrap();
        // SAFETY: the frame lives through this call and the rejected root is dropped.
        assert_eq!(
            unsafe { eidos_ui_snapshot(root.0, bytes(frame.as_bytes())) },
            0
        );
    }
}

#[test]
fn closed_search_only_accepts_two_closed_frames_then_clear() {
    let create = || {
        // SAFETY: static identities are readable throughout this call. No native icons render.
        let ptr = unsafe {
            aven_settings_probe::aven_closed_search_probe_create(
                bytes(WINDOW.as_bytes()),
                bytes(PEER.as_bytes()),
            )
        };
        assert!(!ptr.is_null());
        let mut root = Root(ptr);
        assert!(root.drain().is_empty());
        root
    };
    let frames: Vec<_> = SEARCH.lines().collect();
    assert_eq!(frames.len(), 5);
    let mut root = create();
    let field = root.node("Find a setting").unwrap();
    let mut last = None;
    for revision in [2, 5] {
        let frame = frames[revision - 1];
        let data: Value = serde_json::from_str(frame).unwrap();
        assert_eq!(data["rows"], json!([]));
        assert!(data.get("empty").is_none());
        assert!(search_frame(&mut root, frame).is_none());
        assert_eq!(root.node("Find a setting"), Some(field));
        assert!(search_event(&mut root, field, 3, b"").is_empty());
        if let Some(old) = last {
            assert!(root.click(old).is_empty());
        }
        let back = root.node("Back").unwrap();
        let action = format!("1|{WINDOW}|{PEER}|{revision}|back");
        assert_eq!(root.click(back), [action.as_bytes()]);
        assert!(root.click(back).is_empty());
        last = Some(back);
    }
    assert!(search_frame(&mut root, "").is_none());
    assert!(root.node("Back").is_none());
    for frame in [frames[0], frames[2], frames[3], frames[4], ""] {
        let rejected = create();
        // SAFETY: the frame lives through this call. Drop immediately on rejection.
        assert_eq!(
            unsafe { eidos_ui_snapshot(rejected.0, bytes(frame.as_bytes())) },
            0
        );
    }
}

fn about(window: &str, platform: u32) -> Option<Root> {
    // SAFETY: the input lives through this call. Root owns any returned UI.
    let ui =
        unsafe { aven_settings_probe::aven_about_probe_create(bytes(window.as_bytes()), platform) };
    (!ui.is_null()).then(|| Root(ui))
}

fn about_frame(root: &mut Root, input: &[u8]) -> bool {
    // SAFETY: this test owns the UI and keeps input alive throughout the call.
    let accepted = unsafe { eidos_ui_snapshot(root.0, bytes(input)) };
    assert!(root.updates(|cmd| assert_ne!(cmd.op, 9)).is_empty());
    accepted == 1
}

fn about_text(root: &Root) -> Vec<String> {
    // SAFETY: Root holds the live UI on this thread.
    unsafe { (*root.0).inspect() }
        .into_iter()
        .filter(|n| matches!(n.kind, 2 | 3))
        .map(|n| n.text)
        .collect()
}

#[test]
fn about_replaces_selectable_versions_without_invoking_services() {
    use aven_about_view::COPYRIGHT;
    for platform in [1, 2] {
        let mut root = about(WINDOW, platform).unwrap();
        assert!(about_text(&root).is_empty());
        for (frame, app, engine, windows) in [
            (
                b"1",
                "Version 1.2.3",
                "Chromium Engine Version 155.1",
                "Aven 1.2.3\nChromium 155.1\nWindows ARM64",
            ),
            (
                b"2",
                "Version Development",
                "Chromium Engine Not Running · Interface Preview",
                "Aven Development preview\nChromium 155.1\nWindows x64",
            ),
        ] {
            assert!(about_frame(&mut root, frame));
            if platform == 1 {
                assert_eq!(about_text(&root), [app, engine, COPYRIGHT]);
            } else {
                assert_eq!(
                    about_text(&root),
                    [windows, "Copy version information", "", COPYRIGHT]
                );
            }
        }
        assert!(about_frame(&mut root, b""));
        assert!(about_text(&root).is_empty());
        assert!(!about_frame(&mut root, b"1"));
    }
}

#[test]
fn about_rejects_bad_identity_platform_and_retires_on_sequence_error() {
    for (window, platform) in [
        (WINDOW, 0),
        (WINDOW, 3),
        ("bad", 1),
        (&WINDOW.to_lowercase(), 2),
    ] {
        assert!(about(window, platform).is_none());
    }
    for (first, invalid) in [
        (false, ""),
        (false, "2"),
        (false, "1\n"),
        (true, "1"),
        (true, ""),
    ] {
        let mut root = about(PEER, 2).unwrap();
        if first {
            assert!(about_frame(&mut root, b"1"));
        }
        assert!(!about_frame(&mut root, invalid.as_bytes()));
        assert!(about_text(&root).is_empty());
        assert!(!about_frame(&mut root, if first { b"2" } else { b"1" }));
    }
}

fn mac_search_root(window: &str, session: &str) -> Option<Root> {
    // SAFETY: both UUID buffers remain readable, and Root owns a non-null result.
    let ptr = unsafe {
        aven_settings_probe::aven_mac_search_probe_create(
            bytes(window.as_bytes()),
            bytes(session.as_bytes()),
        )
    };
    (!ptr.is_null()).then(|| Root(ptr))
}

#[test]
fn mac_search_keyed_rows_and_bare_submission_are_terminal() {
    for action in ["pick:0", "pick:1", "enter"] {
        let mut root = mac_search_root(WINDOW, PEER).unwrap();
        assert!(root.node("Find a setting").is_none());
        assert!(search_frame(&mut root, "1").is_none());
        let field = root.node("Find a setting").unwrap();
        assert_eq!(search_event(&mut root, field, 1, b"synthetic"), [b"edit:1"]);
        if action != "enter" {
            let (_, old) = search_frame(&mut root, "2").unwrap();
            assert_eq!(
                search_event(&mut root, field, 10, &packet(old, 1)),
                [b"visible:2"]
            );
            assert!(search_event(&mut root, field, 3, b"").is_empty());
            assert_eq!(
                search_event(&mut root, field, 10, &packet(old, 0)),
                [b"hidden:2"]
            );
        }
        let (id, rev) = search_frame(&mut root, "3").unwrap();
        assert_eq!(field, id);
        let events = if action == "enter" {
            search_event(&mut root, field, 3, b"")
        } else {
            let row = packet(rev, u32::from(action == "pick:1"));
            assert!(search_event(&mut root, field, 8, &row).is_empty());
            search_event(&mut root, field, 9, &row)
        };
        assert_eq!(
            events,
            [format!("1|{WINDOW}|{PEER}|3|{action}").into_bytes()]
        );
        assert!(root.node("Find a setting").is_none());
        assert!(search_frame(&mut root, "").is_none());
    }
}

#[test]
fn mac_search_escape_and_back_allow_clear() {
    let mut root = mac_search_root(WINDOW, PEER).unwrap();
    search_frame(&mut root, "1");
    let field = root.node("Find a setting").unwrap();
    assert_eq!(
        search_event(&mut root, field, 11, &packet(1, 0)),
        [b"escape:1"]
    );
    assert!(root.node("Find a setting").is_none());
    search_frame(&mut root, "");
    let mut root = mac_search_root(WINDOW, PEER).unwrap();
    search_frame(&mut root, "B");
    // SAFETY: inspect the live, test-owned root synchronously.
    let back = unsafe { (*root.0).inspect() }
        .into_iter()
        .find(|node| node.text == "Back")
        .unwrap()
        .id;
    assert_eq!(
        root.click(back),
        [format!("1|{WINDOW}|{PEER}|1|back").into_bytes()]
    );
    assert!(root.click(back).is_empty());
    search_frame(&mut root, "");
}

#[test]
fn mac_search_rejects_foreign_owners_bad_sequences_and_replays() {
    for (window, session) in [(WINDOW, SESSION), (SESSION, PEER), ("", PEER), (WINDOW, "")] {
        assert!(mac_search_root(window, session).is_none());
    }
    for (prefix, bad) in [
        ("", ""),
        ("", "2"),
        ("", "3"),
        ("", "1\n"),
        ("1", "1"),
        ("1", "B"),
        ("B", "3"),
        ("12", "2"),
        ("13", "3"),
        ("13", "2"),
        ("13", "\0"),
    ] {
        let mut root = mac_search_root(WINDOW, PEER).unwrap();
        for step in prefix.as_bytes() {
            search_frame(&mut root, &char::from(*step).to_string());
        }
        for rejected in [bad, "1", ""] {
            // SAFETY: test-owned root and input live through dispatch.
            assert_eq!(
                unsafe { eidos_ui_snapshot(root.0, bytes(rejected.as_bytes())) },
                0
            );
            assert!(root.drain().is_empty());
            assert!(root.node("Find a setting").is_none());
        }
    }
}

fn mac_session(window: &str, session: &str) -> Option<Root> {
    // SAFETY: UUID buffers live through creation, then Root owns the returned UI.
    let ptr = unsafe {
        aven_settings_probe::aven_mac_search_session_create(
            bytes(window.as_bytes()),
            bytes(session.as_bytes()),
        )
    };
    (!ptr.is_null()).then(|| Root(ptr))
}

fn session_packet(revision: u64, frame: &str) -> Vec<u8> {
    let mut input = revision.to_le_bytes().to_vec();
    input.extend(frame.as_bytes());
    input
}

fn deliver_session(root: &mut Root, input: &[u8]) -> bool {
    // SAFETY: the test owns the root and packet throughout synchronous dispatch.
    let result = unsafe { eidos_ui_snapshot(root.0, bytes(input)) };
    assert!(root.drain().is_empty());
    result == 1
}

#[test]
fn mac_session_uses_current_owner_and_never_echoes_the_editor() {
    let mut root = mac_session(SESSION, WINDOW).unwrap();
    let frame = |index: usize| {
        SEARCH
            .lines()
            .nth(index - 1)
            .unwrap()
            .replace(WINDOW, SESSION)
            .replace(PEER, WINDOW)
    };
    assert!(deliver_session(&mut root, &session_packet(2, &frame(2))));
    let field = root.node("Find a setting").unwrap();
    assert_eq!(search_event(&mut root, field, 1, b"synthetic"), [b"edit:2"]);
    assert!(deliver_session(&mut root, &session_packet(4, &frame(4))));
    assert_eq!(
        search_event(&mut root, field, 3, b""),
        [format!("1|{SESSION}|{WINDOW}|4|enter").into_bytes()]
    );
    assert!(root.node("Find a setting").is_none());
    assert!(deliver_session(&mut root, &session_packet(5, "")));
    assert!(!deliver_session(&mut root, &session_packet(6, "")));
}

#[test]
fn mac_session_invalid_or_stale_packets_permanently_retire() {
    assert!(mac_session(&WINDOW.to_lowercase(), PEER).is_none());
    assert!(mac_session(WINDOW, "").is_none());
    let first = SEARCH.lines().next().unwrap();
    let next = SEARCH.lines().nth(1).unwrap();
    for bad in [
        vec![],
        vec![1; 7],
        session_packet(0, ""),
        session_packet(1, ""),
        session_packet(1, first),
        session_packet(2, first),
        session_packet(2, "{"),
        session_packet(2, &next.replace(WINDOW, SESSION)),
        session_packet(2, &next.replace(PEER, SESSION)),
    ] {
        let mut root = mac_session(WINDOW, PEER).unwrap();
        assert!(deliver_session(&mut root, &session_packet(1, first)));
        assert!(!deliver_session(&mut root, &bad));
        assert!(root.node("Find a setting").is_none());
        assert!(!deliver_session(&mut root, &session_packet(2, next)));
        assert!(!deliver_session(&mut root, &session_packet(3, "")));
    }
}

#[test]
fn mac_session_clear_and_reopen_require_a_new_root() {
    let first = SEARCH.lines().next().unwrap();
    let mut old = mac_session(WINDOW, PEER).unwrap();
    assert!(deliver_session(&mut old, &session_packet(1, first)));
    assert!(deliver_session(&mut old, &session_packet(2, "")));
    assert!(old.node("Find a setting").is_none());
    assert!(!deliver_session(
        &mut old,
        &session_packet(4, SEARCH.lines().nth(3).unwrap())
    ));
    let mut fresh = mac_session(WINDOW, SESSION).unwrap();
    assert!(deliver_session(
        &mut fresh,
        &session_packet(1, &first.replace(PEER, SESSION))
    ));
    let field = fresh.node("Find a setting").unwrap();
    assert_eq!(
        search_event(&mut fresh, field, 9, &packet(1, 1)),
        [format!("1|{WINDOW}|{SESSION}|1|pick:1").into_bytes()]
    );
    assert!(!deliver_session(
        &mut fresh,
        &session_packet(2, &SEARCH.lines().nth(1).unwrap().replace(PEER, SESSION))
    ));
}

fn archive_root(session: &str, platform: u32) -> Option<Root> {
    // SAFETY: the session lives through the call and Root owns the new UI.
    let ui = unsafe {
        aven_settings_probe::aven_archive_probe_create(bytes(session.as_bytes()), platform)
    };
    (!ui.is_null()).then(|| Root(ui))
}

fn probe_step(root: &mut Root, frame: &[u8]) -> bool {
    // SAFETY: this UI is used on its creator thread with a live buffer.
    let accepted = unsafe { eidos_ui_snapshot(root.0, bytes(frame)) };
    assert!(root.drain().is_empty());
    accepted == 1
}

#[test]
fn archive_activation_is_scoped_once_then_pending_empty_and_clear() {
    let fixture: Value = serde_json::from_str(include_str!(
        "../../../platforms/desktop/library-view/tests/fixtures/archive-v1.json"
    ))
    .unwrap();
    let first: Value = serde_json::from_str(
        include_str!("fixtures/archive-v1.jsonl")
            .lines()
            .next()
            .unwrap(),
    )
    .unwrap();
    assert_eq!(first, fixture["frame"]);
    for (platform, empty) in [(1, "No Archived Tabs"), (2, "No Matches")] {
        let mut root = archive_root(WINDOW, platform).unwrap();
        assert!(root.drain().is_empty());
        assert!(probe_step(&mut root, b"1"));
        let selected = root.node("Restore 東京, archive.invalid · recent").unwrap();
        let other = root
            .node("Restore Archived Tab, archive.invalid · earlier")
            .unwrap();
        let unavailable = root
            .node("Restore Internal, settings · earlier · Unavailable")
            .unwrap();
        assert!(root.click(unavailable).is_empty());
        assert_eq!(
            root.click(selected),
            [fixture["intent"].as_str().unwrap().as_bytes()]
        );
        assert!(root.click(other).is_empty());
        assert!(probe_step(&mut root, b"2"));
        assert!(root.click(other).is_empty());
        assert!(probe_step(&mut root, b"3"));
        // SAFETY: root owns this UI until the end of the loop.
        let nodes = unsafe { (*root.0).inspect() };
        assert!(nodes.iter().any(|n| n.text == empty));
        assert!(!nodes.iter().any(|n| n.id == other || n.id == selected));
        assert!(probe_step(&mut root, b""));
        assert!(!probe_step(&mut root, b"1"));
    }
}

#[test]
fn archive_rejects_invalid_owners_and_retires_on_bad_delivery() {
    assert!(archive_root(SESSION, 1).is_none());
    assert!(archive_root("", 2).is_none());
    assert!(archive_root(WINDOW, 0).is_none());
    for bad in [b"".as_slice(), b"1", b"3", b"2\0"] {
        let mut root = archive_root(WINDOW, 1).unwrap();
        assert!(probe_step(&mut root, b"1"));
        let old = root.node("Restore 東京, archive.invalid · recent").unwrap();
        assert!(!probe_step(&mut root, bad));
        assert!(root.click(old).is_empty());
        assert!(!probe_step(&mut root, b"2"));
    }
}

fn command_root(session: &str, platform: u32) -> Option<Root> {
    // SAFETY: session lives for this call and Root owns the new UI.
    let ui = unsafe {
        aven_settings_probe::aven_command_probe_create(bytes(session.as_bytes()), platform)
    };
    (!ui.is_null()).then(|| Root(ui))
}

fn plain_tab(root: &mut Root, field: u32) -> bool {
    let mut handled = 0;
    // SAFETY: the test owns both UI and response for this synchronous call.
    assert_eq!(
        unsafe { eidos::eidos_ui_plain_tab(root.0, field, &mut handled) },
        1
    );
    handled == 1
}

#[test]
fn command_tab_requires_a_current_committed_frame() {
    for platform in [1, 2] {
        let mut root = command_root(WINDOW, platform).unwrap();
        assert!(probe_step(&mut root, b"1"));
        let field = root.node("Search or Enter URL").unwrap();
        let old = root.node("New Document").unwrap();
        assert!(!plain_tab(&mut root, field));
        let supports_tab = cfg!(any(target_os = "macos", windows));
        if supports_tab {
            assert_eq!(root.drain(), [b"pass:1:0"]);
        } else {
            assert!(root.drain().is_empty());
        }
        // SAFETY: UI and buffers live through each synthetic event.
        unsafe { eidos_ui_event(root.0, field, 1, bytes("に".as_bytes()), 1) };
        assert!(!plain_tab(&mut root, field));
        assert!(root.drain().is_empty());
        unsafe { eidos_ui_event(root.0, field, 1, bytes("日本".as_bytes()), 2) };
        assert_eq!(root.drain(), [b"edit:1:1"]);
        assert!(!plain_tab(&mut root, field));
        assert!(root.click(old).is_empty());
        assert!(probe_step(&mut root, b"2T"));
        let current = root.node("Docs, Search provider").unwrap();
        assert!(root.click(old).is_empty());
        assert_eq!(plain_tab(&mut root, field), supports_tab);
        if supports_tab {
            assert_eq!(root.drain(), [b"tab:2:1"]);
        } else {
            assert!(root.drain().is_empty());
            assert_eq!(root.click(current), [b"select:2:1"]);
        }
        assert!(!plain_tab(&mut root, field));
        assert!(root.click(current).is_empty());
        assert!(probe_step(&mut root, b""));
        assert!(!probe_step(&mut root, b"1"));
    }
}

#[test]
fn command_rejects_wrong_owners_replays_and_repeat_submit() {
    assert!(command_root(SESSION, 1).is_none());
    assert!(command_root(WINDOW, 0).is_none());
    for platform in [1, 2] {
        let mut root = command_root(WINDOW, platform).unwrap();
        assert!(probe_step(&mut root, b"1T"));
        let field = root.node("Search or Enter URL").unwrap();
        // SAFETY: root owns the UI through both events.
        for _ in 0..2 {
            unsafe { eidos_ui_event(root.0, field, 3, bytes(&[]), 1) };
        }
        assert_eq!(root.drain(), [b"submit:1:0:1000"]);
        assert!(!probe_step(&mut root, b"1T"));
        assert!(!plain_tab(&mut root, field));
        assert!(root.drain().is_empty());
    }
}

fn switcher_root(window: &str, session: &str) -> Option<Root> {
    // SAFETY: both identities outlive this call and Root owns a non-null result.
    let ui = unsafe {
        aven_settings_probe::aven_switcher_probe_create(
            bytes(window.as_bytes()),
            bytes(session.as_bytes()),
        )
    };
    (!ui.is_null()).then(|| Root(ui))
}

#[test]
fn switcher_requires_ordered_frames_and_retires_stale_controls() {
    assert!(switcher_root(SESSION, WINDOW).is_none());
    assert!(switcher_root(WINDOW, PEER).is_none());
    let mut root = switcher_root(WINDOW, SESSION).unwrap();
    let mut old = None;
    for step in b"1234" {
        assert!(probe_step(&mut root, &[*step]));
        let title = root.node("Number of tabs").unwrap();
        assert_ne!(old, Some(title));
        old = Some(title);
    }
    assert!(probe_step(&mut root, b""));
    assert!(root.node("Number of tabs").is_none());
    assert!(!probe_step(&mut root, b"1"));
    for bad in [b"".as_slice(), b"1", b"3", b"2\0"] {
        let mut root = switcher_root(WINDOW, SESSION).unwrap();
        assert!(probe_step(&mut root, b"1"));
        assert!(!probe_step(&mut root, bad));
        assert!(root.node("Number of tabs").is_none());
        assert!(!probe_step(&mut root, b"2"));
    }
}

fn recent_root(window: &str, session: &str) -> Option<Root> {
    // SAFETY: both identities outlive this call and Root owns a non-null result.
    let ui = unsafe {
        aven_settings_probe::aven_recent_probe_create(
            bytes(window.as_bytes()),
            bytes(session.as_bytes()),
        )
    };
    (!ui.is_null()).then(|| Root(ui))
}

#[test]
fn recent_list_selects_once_per_revision_and_retires_old_rows() {
    assert!(recent_root(SESSION, WINDOW).is_none());
    assert!(recent_root(WINDOW, PEER).is_none());
    let mut root = recent_root(WINDOW, SESSION).unwrap();
    let first = "Same, General, 1 of 2";
    let second = "Same, General, 2 of 2";
    assert!(probe_step(&mut root, b"1"));
    let old = root.node(first).unwrap();
    let pick = root.node(second).unwrap();
    assert_eq!(
        root.click(pick),
        [format!("1|{WINDOW}|{SESSION}|1|pick|1").into_bytes()]
    );
    assert!(root.click(old).is_empty());
    assert!(probe_step(&mut root, b"2"));
    assert!(root.click(old).is_empty());
    let current = root.node(first).unwrap();
    assert_eq!(
        root.click(current),
        [format!("1|{WINDOW}|{SESSION}|2|pick|0").into_bytes()]
    );
    assert!(probe_step(&mut root, b"3"));
    let last = root.node("Last, More, 1 of 1").unwrap();
    assert!(root.node(first).is_none());
    assert!(probe_step(&mut root, b""));
    assert!(root.click(last).is_empty());
    assert!(root.node("Last, More, 1 of 1").is_none());
    assert!(!probe_step(&mut root, b"1"));
}

#[test]
fn startup_publishes_committed_changes_only_from_current_enabled_switches() {
    // SAFETY: both buffers remain valid through construction. Root owns the returned UI.
    let ui = unsafe {
        aven_settings_probe::aven_startup_probe_create(
            bytes(WINDOW.as_bytes()),
            bytes(SESSION.as_bytes()),
        )
    };
    assert!(!ui.is_null());
    let mut root = Root(ui);
    let restore = "Restore browsing windows when Aven opens";
    let warning = "Warn before quitting";
    let toggle = |root: &mut Root, id, value| {
        // SAFETY: the root owns this UI. A native switch edit borrows no text.
        unsafe { eidos_ui_event(root.0, id, 2, bytes(&[]), value) };
        root.drain()
    };
    assert!(probe_step(&mut root, b"1"));
    let old = root.node(restore).unwrap();
    let other = root.node(warning).unwrap();
    assert_eq!(
        toggle(&mut root, old, 0),
        [format!("1|{WINDOW}|{SESSION}|1|restore|0").into_bytes()]
    );
    assert!(toggle(&mut root, other, 0).is_empty());
    assert!(probe_step(&mut root, b"2"));
    assert!(toggle(&mut root, old, 1).is_empty());
    let current = root.node(warning).unwrap();
    assert_eq!(
        toggle(&mut root, current, 0),
        [format!("1|{WINDOW}|{SESSION}|2|warn|0").into_bytes()]
    );
    for (step, label, value) in [(b"3", restore, 1), (b"4", warning, 0)] {
        assert!(probe_step(&mut root, step));
        let disabled = root.node(label).unwrap();
        assert!(toggle(&mut root, disabled, value).is_empty());
    }
    assert!(probe_step(&mut root, b""));
    assert!(root.node(restore).is_none() && root.node(warning).is_none());
    assert!(!probe_step(&mut root, b"1"));
}

#[test]
fn reveal_targets_only_current_headings_and_emits_no_preference_changes() {
    // SAFETY: the identity buffers outlive creation and Root owns the result.
    let ui = unsafe {
        aven_settings_probe::aven_reveal_probe_create(
            bytes(WINDOW.as_bytes()),
            bytes(SESSION.as_bytes()),
        )
    };
    assert!(!ui.is_null());
    let mut root = Root(ui);
    for (step, title) in [
        (1, None),
        (2, Some("Tab switcher")),
        (3, None),
        (4, None),
        (5, Some("Tab switcher")),
        (6, Some("Startup")),
    ] {
        // SAFETY: same-thread snapshot and inspection with no intervening mutation.
        assert_eq!(
            unsafe { eidos_ui_snapshot(root.0, bytes(&[b'0' + step])) },
            1
        );
        let mut targets = Vec::new();
        let edits = root.updates(|cmd| {
            if cmd.op == 64 {
                targets.push(cmd.id);
            }
        });
        assert!(edits.is_empty());
        // SAFETY: this root remains live on its creator thread.
        let nodes = unsafe { (*root.0).inspect() };
        let expected = title.map(|name| nodes.iter().find(|n| n.text == name).unwrap().id);
        assert_eq!(targets.as_slice(), expected.as_slice());
    }
    assert!(probe_step(&mut root, b""));
    assert!(root.node("View").is_none());
    assert!(root.node("Warn before quitting").is_none());
    assert!(!probe_step(&mut root, b"1"));
}

fn sidebar_settings_root(window: &str, session: &str) -> Option<Root> {
    // SAFETY: both identities outlive this call and Root owns a non-null result.
    let ui = unsafe {
        aven_settings_probe::aven_sidebar_settings_probe_create(
            bytes(window.as_bytes()),
            bytes(session.as_bytes()),
        )
    };
    (!ui.is_null()).then(|| Root(ui))
}

#[test]
fn sidebar_settings_require_exact_scope_and_order() {
    assert!(sidebar_settings_root(SESSION, WINDOW).is_none());
    assert!(sidebar_settings_root(WINDOW, PEER).is_none());
    assert!(sidebar_settings_root("", SESSION).is_none());
    for bad in [b"".as_slice(), b"1", b"3", b"2\0"] {
        let mut root = sidebar_settings_root(WINDOW, SESSION).unwrap();
        assert!(probe_step(&mut root, b"1"));
        assert!(!probe_step(&mut root, bad));
        assert!(root.node("Sidebar position").is_none());
        assert!(root.node("Show full URL in the address bar").is_none());
        assert!(!probe_step(&mut root, b"2"));
    }
}

#[test]
fn sidebar_settings_revoke_missing_controls_and_emit_one_current_edit() {
    let mut root = sidebar_settings_root(WINDOW, SESSION).unwrap();
    let position = "Sidebar position";
    let url = "Show full URL in the address bar";
    let pick = |root: &mut Root, id, index: u32| {
        let payload = [1u64.to_le_bytes().as_slice(), &index.to_le_bytes()].concat();
        // SAFETY: the owned UI and choice v1 payload outlive synchronous dispatch.
        unsafe { eidos::eidos_ui_extension_event(root.0, id, bytes(&payload)) };
        root.drain()
    };
    let toggle = |root: &mut Root, id| {
        // SAFETY: the live UI accepts this synchronous switch event without text.
        unsafe { eidos_ui_event(root.0, id, 2, bytes(&[]), 1) };
        root.drain()
    };
    let blank = |root: &Root| root.node(position).is_none() && root.node(url).is_none();
    assert!(blank(&root));
    assert!(probe_step(&mut root, b"1"));
    let first = root.node(position).unwrap();
    let other = root.node(url).unwrap();
    assert_eq!(
        pick(&mut root, first, 1),
        [format!("1|{WINDOW}|{SESSION}|1|position|right").into_bytes()]
    );
    assert!(toggle(&mut root, other).is_empty());
    assert!(probe_step(&mut root, b"2"));
    assert!(blank(&root));
    assert!(pick(&mut root, first, 0).is_empty());
    assert!(probe_step(&mut root, b"3"));
    assert!(root.node(position).is_none());
    assert!(toggle(&mut root, other).is_empty());
    let address = root.node(url).unwrap();
    assert_eq!(
        toggle(&mut root, address),
        [format!("1|{WINDOW}|{SESSION}|3|fullURL|1").into_bytes()]
    );
    assert!(probe_step(&mut root, b"4"));
    assert!(root.node(url).is_none());
    let menu = root.node(position).unwrap();
    assert_eq!(
        pick(&mut root, menu, 0),
        [format!("1|{WINDOW}|{SESSION}|4|position|left").into_bytes()]
    );
    assert!(probe_step(&mut root, b"5"));
    assert!(toggle(&mut root, address).is_empty());
    assert!(pick(&mut root, menu, 1).is_empty());
    let final_menu = root.node(position).unwrap();
    assert!(root.node(url).is_some());
    assert!(probe_step(&mut root, b""));
    assert!(blank(&root));
    assert!(pick(&mut root, final_menu, 1).is_empty());
    assert!(!probe_step(&mut root, b"1"));
}

const SWITCHER_SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000004";

const DEFAULT_SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000005";

fn general_root(window: &str, sessions: [&str; 4]) -> Option<Root> {
    let [startup, default_browser, sidebar, switcher] =
        sessions.map(|session| bytes(session.as_bytes()));
    // SAFETY: all buffers live through the call and Root owns the result.
    let ui = unsafe {
        aven_settings_probe::aven_general_pane_create(
            bytes(window.as_bytes()),
            startup,
            default_browser,
            sidebar,
            switcher,
        )
    };
    (!ui.is_null()).then(|| Root(ui))
}

fn general_frames(revision: u64) -> Vec<u8> {
    let frames = [
        json!({"version":1,"window":WINDOW,"session":SESSION,"revision":revision,
            "restore":true,"warn":true,"canRestore":true,"canWarn":true}),
        json!({"version":1,"window":WINDOW,"session":DEFAULT_SESSION,"revision":revision,
            "status":"macOS","canOpen":true}),
        json!({"version":1,"window":WINDOW,"session":PEER,"revision":revision,
            "position":"right","fullURL":false}),
        json!({"version":1,"window":WINDOW,"session":SWITCHER_SESSION,"revision":revision,
            "layout":"list","scope":"allSpaces","count":5}),
    ];
    let mut data = vec![1];
    data.extend(revision.to_le_bytes());
    data.extend(frames.map(|f| f.to_string()).join("\n").bytes());
    data
}

fn reveal_request(revision: u64, heading: u8) -> Vec<u8> {
    let mut data = vec![2];
    data.extend(revision.to_le_bytes());
    data.push(heading);
    data
}

#[test]
fn general_pane_reveals_each_current_heading_once_without_focus_or_edits() {
    let mut root =
        general_root(WINDOW, [SESSION, DEFAULT_SESSION, PEER, SWITCHER_SESSION]).unwrap();
    assert!(probe_step(&mut root, &general_frames(1)));
    let old = root.node("Show full URL in the address bar").unwrap();
    assert!(probe_step(&mut root, &general_frames(2)));
    // SAFETY: the root is live and the synthetic switch uses no borrowed text.
    unsafe { eidos_ui_event(root.0, old, 2, bytes(&[]), 1) };
    assert!(root.drain().is_empty());
    // SAFETY: inspect owned values on the root's creating thread.
    let nodes = unsafe { (*root.0).inspect() };
    let mut scrolls = nodes.iter().filter(|n| n.kind == 6);
    let scroll = scrolls.next().unwrap().id;
    assert!(scrolls.next().is_none());
    for (index, title) in [
        (0, "Startup"),
        (1, "Default browser"),
        (2, "Sidebar and address bar"),
        (3, "Tab switcher"),
    ] {
        let heading = nodes.iter().find(|n| n.text == title).unwrap().id;
        let request = reveal_request(2, index);
        // SAFETY: the request lives through synchronous dispatch.
        assert_eq!(unsafe { eidos_ui_snapshot(root.0, bytes(&request)) }, 1);
        let mut targets = Vec::new();
        let edits = root.updates(|cmd| {
            assert_ne!(cmd.op, 13);
            if cmd.op == 64 {
                targets.push((cmd.id, cmd.index));
            }
        });
        assert!(edits.is_empty());
        assert_eq!(targets, [(heading, scroll)]);
    }
    assert!(!probe_step(&mut root, &reveal_request(2, 3)));
    assert!(root.node("View").is_none());
    assert!(!probe_step(&mut root, &general_frames(3)));
}

#[test]
fn general_pane_forwards_raw_edits_and_clears_all_groups() {
    let mut root =
        general_root(WINDOW, [SESSION, DEFAULT_SESSION, PEER, SWITCHER_SESSION]).unwrap();
    assert!(probe_step(&mut root, &general_frames(1)));
    let make_default = root.node("Make Aven the default browser").unwrap();
    assert_eq!(
        root.click(make_default),
        [format!("1|{WINDOW}|{DEFAULT_SESSION}|1|default|open").into_bytes()]
    );
    assert!(root.click(make_default).is_empty());
    for (label, value, session, change) in [
        ("Warn before quitting", 0, SESSION, "warn|0"),
        ("Show full URL in the address bar", 1, PEER, "fullURL|1"),
    ] {
        let id = root.node(label).unwrap();
        // SAFETY: dispatch to this thread's live UI without text.
        unsafe { eidos_ui_event(root.0, id, 2, bytes(&[]), value) };
        assert_eq!(
            root.drain(),
            [format!("1|{WINDOW}|{session}|1|{change}").into_bytes()]
        );
    }
    let id = root.node("View").unwrap();
    let payload = [1u64.to_le_bytes().as_slice(), &1u32.to_le_bytes()].concat();
    // SAFETY: the UI and menu payload live through synchronous dispatch.
    unsafe { eidos::eidos_ui_extension_event(root.0, id, bytes(&payload)) };
    assert_eq!(
        root.drain(),
        [format!("1|{WINDOW}|{SWITCHER_SESSION}|1|layout|gallery").into_bytes()]
    );
    assert!(probe_step(&mut root, b""));
    assert!(root.node("Make Aven the default browser").is_none());
    assert!(root.click(make_default).is_empty());
    assert!(root.node("View").is_none());
    assert!(root.node("Sidebar position").is_none());
    assert!(root.node("Warn before quitting").is_none());
    assert!(!probe_step(&mut root, &general_frames(2)));
}

#[test]
fn general_pane_rejects_malformed_stale_or_partial_delivery_permanently() {
    for ids in [
        [SESSION, SESSION, PEER, SWITCHER_SESSION],
        [SESSION, "bad", PEER, SWITCHER_SESSION],
        [SESSION, DEFAULT_SESSION, SESSION, PEER],
        [SESSION, DEFAULT_SESSION, PEER, SESSION],
        [SESSION, DEFAULT_SESSION, PEER, PEER],
    ] {
        assert!(general_root(WINDOW, ids).is_none());
    }
    let ids = [SESSION, DEFAULT_SESSION, PEER, SWITCHER_SESSION];
    assert!(general_root("bad", ids).is_none());
    let mut cross =
        general_root(WINDOW, [SESSION, DEFAULT_SESSION, SWITCHER_SESSION, PEER]).unwrap();
    assert!(!probe_step(&mut cross, &general_frames(1)));
    assert!(cross.node("Warn before quitting").is_none());
    drop(cross);
    let mut missing = general_frames(2);
    let first = missing.iter().position(|b| *b == 10).unwrap();
    let second = missing[first + 1..].iter().position(|b| *b == 10).unwrap();
    missing.drain(first..=first + second);
    let mut trailing = general_frames(2);
    trailing.push(b'\n');
    let mut truncated = general_frames(2);
    truncated.pop();
    let mut mismatched = general_frames(2);
    mismatched[1] = 3;
    for invalid in [
        missing,
        trailing,
        truncated,
        mismatched,
        vec![1],
        vec![3; 10],
        general_frames(1),
        reveal_request(0, 0),
        reveal_request(1, 4),
    ] {
        let mut root = general_root(WINDOW, ids).unwrap();
        assert!(probe_step(&mut root, &general_frames(1)));
        assert!(!probe_step(&mut root, &invalid));
        assert!(root.node("Warn before quitting").is_none());
        assert!(root.node("Make Aven the default browser").is_none());
        assert!(root.node("Sidebar position").is_none());
        assert!(root.node("View").is_none());
        assert!(!probe_step(&mut root, &general_frames(4)));
    }
}

#[test]
fn command_overlay_factory_requires_a_window_and_supported_platform() {
    use aven_settings_probe::aven_command_overlay_probe_create;
    // SAFETY: all buffers live for the call. Root owns each successful creation on this thread.
    unsafe {
        assert!(aven_command_overlay_probe_create(bytes(b"bad"), 1).is_null());
        let window = WINDOW.as_bytes();
        assert!(aven_command_overlay_probe_create(bytes(window), 3).is_null());
        for platform in [1, 2] {
            let ptr = aven_command_overlay_probe_create(bytes(window), platform);
            assert!(!ptr.is_null());
            let mut root = Root(ptr);
            let mut slots = 0;
            assert!(root
                .updates(|cmd| {
                    if cmd.op == 0 && cmd.kind == 9 {
                        slots += 1;
                    }
                    assert_ne!(cmd.kind, 22);
                })
                .is_empty());
            assert_eq!(slots, 1);
        }
    }
}

const UPDATES_SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000007";

fn updates_root(session: &str) -> Option<Root> {
    // SAFETY: the input slices live through construction. Root owns the successful result.
    let ptr = unsafe {
        aven_settings_probe::aven_general_updates_create(
            bytes(WINDOW.as_bytes()),
            bytes(SESSION.as_bytes()),
            bytes(DEFAULT_SESSION.as_bytes()),
            bytes(PEER.as_bytes()),
            bytes(SWITCHER_SESSION.as_bytes()),
            bytes(TRANSPARENCY_SESSION.as_bytes()),
            bytes(session.as_bytes()),
        )
    };
    (!ptr.is_null()).then(|| Root(ptr))
}

fn updates_frames(revision: u64, automatic: bool) -> Vec<u8> {
    let mut data = transparency_frames(revision);
    data.push(b'\n');
    data.extend(
        json!({"version":1,"window":WINDOW,"session":UPDATES_SESSION,"revision":revision,
        "automatic":automatic,"canAutomatic":true,"action":"none","canPerform":false,"status":""})
        .to_string()
        .bytes(),
    );
    data
}

#[test]
fn general_updates_reveals_without_focus_and_retires_old_switches() {
    let mut root = updates_root(UPDATES_SESSION).unwrap();
    assert!(probe_step(&mut root, &updates_frames(1, true)));
    // SAFETY: inspect owned values on the creating thread.
    let nodes = unsafe { (*root.0).inspect() };
    assert!(nodes.iter().any(|n| n.text == "Web transparency"));
    let heading = nodes.iter().find(|n| n.text == "Updates").unwrap().id;
    let scroll = nodes.iter().find(|n| n.kind == 6).unwrap().id;
    let request = reveal_request(1, 5);
    // SAFETY: synchronous dispatch only borrows the request during this call.
    assert_eq!(unsafe { eidos_ui_snapshot(root.0, bytes(&request)) }, 1);
    let mut targets = Vec::new();
    assert!(root
        .updates(|cmd| {
            assert_ne!(cmd.op, 13);
            if cmd.op == 64 {
                targets.push((cmd.id, cmd.index));
            }
        })
        .is_empty());
    assert_eq!(targets, [(heading, scroll)]);
    let label = "Download updates automatically";
    for (revision, value) in [(1, 0), (2, 1)] {
        let id = root.node(label).unwrap();
        // SAFETY: dispatch a synthetic toggle to the live root.
        unsafe { eidos_ui_event(root.0, id, 2, bytes(&[]), value) };
        assert_eq!(
            root.drain(),
            [format!("1|{WINDOW}|{UPDATES_SESSION}|{revision}|automatic|{value}").into_bytes()]
        );
        assert!(probe_step(
            &mut root,
            &updates_frames(revision + 1, value == 1)
        ));
        // SAFETY: replay the retired node identifier on the same live root.
        unsafe { eidos_ui_event(root.0, id, 2, bytes(&[]), value) };
        assert!(root.drain().is_empty());
    }
    assert!(probe_step(&mut root, b""));
    assert!(root.node(label).is_none());
    assert!(!probe_step(&mut root, &updates_frames(4, true)));
}

#[test]
fn general_updates_requires_six_distinct_sessions_and_complete_fresh_frames() {
    for session in [
        SESSION,
        DEFAULT_SESSION,
        PEER,
        SWITCHER_SESSION,
        TRANSPARENCY_SESSION,
        "bad",
    ] {
        assert!(updates_root(session).is_none());
    }
    let mut old = transparency_root(TRANSPARENCY_SESSION).unwrap();
    assert!(!probe_step(&mut old, &updates_frames(1, true)));
    let mut extra = updates_frames(2, true);
    extra.extend(b"\n{}");
    let mut partial = updates_frames(2, true);
    partial.pop();
    for invalid in [
        extra,
        partial,
        transparency_frames(2),
        updates_frames(1, false),
        reveal_request(2, 5),
        reveal_request(1, 6),
        reveal_request(1, 5),
    ] {
        let mut root = updates_root(UPDATES_SESSION).unwrap();
        assert!(probe_step(&mut root, &updates_frames(1, true)));
        assert!(probe_step(&mut root, &reveal_request(1, 5)));
        assert!(!probe_step(&mut root, &invalid));
        assert!(root.node("Download updates automatically").is_none());
        assert!(root.node("View").is_none());
    }
}

const TRANSPARENCY_SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000006";

fn transparency_root(session: &str) -> Option<Root> {
    // SAFETY: the input slices live through construction. Root owns the successful result.
    let ptr = unsafe {
        aven_settings_probe::aven_general_transparency_create(
            bytes(WINDOW.as_bytes()),
            bytes(SESSION.as_bytes()),
            bytes(DEFAULT_SESSION.as_bytes()),
            bytes(PEER.as_bytes()),
            bytes(SWITCHER_SESSION.as_bytes()),
            bytes(session.as_bytes()),
        )
    };
    (!ptr.is_null()).then(|| Root(ptr))
}

fn transparency_frames(revision: u64) -> Vec<u8> {
    let mut data = general_frames(revision);
    data.push(b'\n');
    data.extend(
        json!({"version":1,"window":WINDOW,"session":TRANSPARENCY_SESSION,
        "revision":revision,"enabled":false,"readable":true})
        .to_string()
        .bytes(),
    );
    data
}

#[test]
fn general_transparency_reveals_and_forwards_scoped_actions_then_retires() {
    let mut root = transparency_root(TRANSPARENCY_SESSION).unwrap();
    assert!(probe_step(&mut root, &transparency_frames(1)));
    // SAFETY: inspect owned values on the root's creating thread.
    let nodes = unsafe { (*root.0).inspect() };
    let title = |text: &str| nodes.iter().find(|n| n.text == text).unwrap().id;
    let scroll = nodes.iter().find(|n| n.kind == 6).unwrap().id;
    let request = reveal_request(1, 4);
    // SAFETY: synchronous dispatch borrows this request only for the call.
    assert_eq!(unsafe { eidos_ui_snapshot(root.0, bytes(&request)) }, 1);
    let mut targets = Vec::new();
    assert!(root
        .updates(|cmd| {
            assert_ne!(cmd.op, 13);
            if cmd.op == 64 {
                targets.push((cmd.id, cmd.index));
            }
        })
        .is_empty());
    assert_eq!(targets, [(title("Web transparency"), scroll)]);
    let open = title("Site Transparency");
    assert_eq!(
        root.click(open),
        [format!("1|{WINDOW}|{TRANSPARENCY_SESSION}|1|sites|open").into_bytes()]
    );
    assert!(root.click(open).is_empty());
    assert!(probe_step(&mut root, &transparency_frames(2)));
    assert!(root.click(open).is_empty());
    let toggle = root.node("Make supported websites transparent").unwrap();
    // SAFETY: dispatch a synthetic switch event without text to the live root.
    unsafe { eidos_ui_event(root.0, toggle, 2, bytes(&[]), 1) };
    assert_eq!(
        root.drain(),
        [format!("1|{WINDOW}|{TRANSPARENCY_SESSION}|2|transparency|1").into_bytes()]
    );
    assert!(probe_step(&mut root, b""));
    assert!(root.node("Make supported websites transparent").is_none());
    assert!(root.node("Warn before quitting").is_none());
    assert!(!probe_step(&mut root, &transparency_frames(3)));
}

#[test]
fn general_transparency_requires_five_distinct_sessions_and_exact_frames() {
    for session in [SESSION, DEFAULT_SESSION, PEER, SWITCHER_SESSION, "bad"] {
        assert!(transparency_root(session).is_none());
    }
    let mut old = general_root(WINDOW, [SESSION, DEFAULT_SESSION, PEER, SWITCHER_SESSION]).unwrap();
    assert!(!probe_step(&mut old, &transparency_frames(1)));
    let mut extra = transparency_frames(2);
    extra.extend(b"\n{}");
    let mut stale = transparency_frames(1);
    stale[1] = 2;
    let mut partial = transparency_frames(2);
    partial.pop();
    let mut swapped = transparency_frames(2);
    let mut lines = swapped[9..].split(|b| *b == b'\n').collect::<Vec<_>>();
    lines.swap(3, 4);
    let reordered = lines.join(&b'\n');
    swapped.truncate(9);
    swapped.extend(reordered);
    for invalid in [
        general_frames(2),
        extra,
        partial,
        stale,
        swapped,
        transparency_frames(1),
        reveal_request(1, 5),
        reveal_request(2, 4),
    ] {
        let mut root = transparency_root(TRANSPARENCY_SESSION).unwrap();
        assert!(probe_step(&mut root, &transparency_frames(1)));
        assert!(!probe_step(&mut root, &invalid));
        assert!(root.node("Make supported websites transparent").is_none());
        assert!(root.node("View").is_none());
        assert!(!probe_step(&mut root, &transparency_frames(3)));
    }
    let mut root = transparency_root(TRANSPARENCY_SESSION).unwrap();
    assert!(probe_step(&mut root, &transparency_frames(1)));
    assert!(probe_step(&mut root, &reveal_request(1, 4)));
    assert!(!probe_step(&mut root, &reveal_request(1, 4)));
}

#[test]
fn page_editor_emits_only_scoped_edit_markers_and_current_dismissal() {
    use aven_settings_probe::aven_command_editor_probe_create;
    const OWNER: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000000";
    const OPEN: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000081";
    let frames =
        include_str!("../../../platforms/desktop/desktop-view/tests/fixtures/window-v1.jsonl");
    let create = |owner: &str, platform| {
        // SAFETY: the input lives through creation and Root owns each valid result.
        let ptr = unsafe { aven_command_editor_probe_create(bytes(owner.as_bytes()), platform) };
        if ptr.is_null() {
            None
        } else {
            Some(Root(ptr))
        }
    };
    assert!(create("bad", 1).is_none());
    assert!(create(OWNER, 3).is_none());
    for platform in [1, 2] {
        let mut root = create(OWNER, platform).unwrap();
        let mut field = None;
        let expected = |kind: &str, revision: usize, payload: String| {
            json!({
                "version":1,"window":OWNER,"space":WINDOW,"kind":kind,"revision":revision,"payload":payload
            })
        };
        for (index, (line, toolbar)) in frames.lines().zip(TOOLBAR.lines()).take(2).enumerate() {
            let revision = index + 1;
            let mut frame: Value = serde_json::from_str(line).unwrap();
            let mut bar: Value = serde_json::from_str(&toolbar.replace(WINDOW, OWNER)).unwrap();
            bar["page"] = json!(1);
            frame["content"]["toolbar"] = bar;
            frame["content"]["find"] = Value::Null;
            frame["content"]["commands"]["generation"] = json!(index);
            assert!(probe_step(&mut root, &serde_json::to_vec(&frame).unwrap()));
            let id = root.node("Command query").unwrap();
            assert_eq!(*field.get_or_insert(id), id);
            let draft = ["local", "local2"][index];
            let events = search_event(&mut root, id, 1, draft.as_bytes());
            assert_eq!(events.len(), 1);
            assert_eq!(
                serde_json::from_slice::<Value>(&events[0]).unwrap(),
                expected(
                    "editor",
                    revision,
                    format!("1|{OPEN}|1|{revision}|{revision}|edit")
                )
            );
        }
        // SAFETY: the root owns this UI on the test thread.
        let shield = unsafe { (*root.0).inspect() }
            .into_iter()
            .find(|node| node.kind == 22)
            .unwrap()
            .id;
        let messages = root.click(shield);
        assert_eq!(messages.len(), 1);
        assert_eq!(
            serde_json::from_slice::<Value>(&messages[0]).unwrap(),
            expected("dismiss", 2, format!("2|{OPEN}|1|2|2"))
        );
        assert!(root.click(shield).is_empty());
        assert!(root.node("Command query").is_none());
        assert!(probe_step(
            &mut root,
            frames.lines().nth(2).unwrap().as_bytes()
        ));
    }
}

fn archive_search_root() -> Root {
    let ptr = aven_settings_probe::aven_archive_search_probe_create();
    assert!(!ptr.is_null());
    Root(ptr)
}

#[test]
fn archive_search_retains_the_editor_and_emits_only_fixed_markers() {
    let mut root = archive_search_root();
    const LABEL: &str = "Search Archived Tabs…";
    const RESTORE: &str = "Restore 東京, archive.invalid · recent";
    assert!(probe_step(&mut root, b"initial"));
    let field = root.node(LABEL).unwrap();
    let original = root.node(RESTORE).unwrap();
    assert_eq!(
        search_event(&mut root, field, 1, "東京".as_bytes()),
        [b"edit:1".to_vec()]
    );
    assert!(root.click(original).is_empty());
    assert!(probe_step(&mut root, b"match"));
    let matching = root.node(RESTORE).unwrap();
    assert_ne!(matching, original);
    assert!(probe_step(&mut root, b"refresh"));
    assert_eq!(root.node(RESTORE), Some(matching));
    assert_eq!(root.node(LABEL), Some(field));
    assert_eq!(
        search_event(&mut root, field, 1, "東京x".as_bytes()),
        [b"edit:2".to_vec()]
    );
    assert!(root.click(matching).is_empty());
    let inspect = |root: &Root| {
        // SAFETY: copy the node snapshots on the owning thread.
        unsafe { (*root.0).inspect() }
    };
    for step in ["empty", "empty-again"] {
        assert!(probe_step(&mut root, step.as_bytes()));
        assert_eq!(root.node(LABEL), Some(field));
        assert!(root.node(RESTORE).is_none());
        assert_eq!(
            inspect(&root)
                .iter()
                .filter(|n| n.text == "No Archived Tabs")
                .count(),
            1
        );
    }
    let clear = inspect(&root)
        .into_iter()
        .find(|n| n.text == "Clear Search")
        .unwrap()
        .id;
    assert_eq!(root.click(clear), [b"clear:3".to_vec()]);
    assert!(probe_step(&mut root, b"reset"));
    assert!(inspect(&root)
        .iter()
        .any(|n| n.id == field && n.text.is_empty()));
    assert!(root.click(matching).is_empty());
    let fresh = root.node(RESTORE).unwrap();
    assert_eq!(root.click(fresh), [b"restore:3".to_vec()]);
    assert!(root.click(fresh).is_empty());
    assert!(probe_step(&mut root, b"close"));
    assert!(root.node(LABEL).is_none());
    assert!(root.node(RESTORE).is_none());
    assert!(!probe_step(&mut root, b"initial"));
}

#[test]
fn archive_search_refuses_unexpected_text_or_steps_without_echo() {
    let mut root = archive_search_root();
    assert!(!probe_step(&mut root, b"match"));
    assert!(!probe_step(&mut root, b"initial"));
    let mut root = archive_search_root();
    assert!(probe_step(&mut root, b"initial"));
    let field = root.node("Search Archived Tabs…").unwrap();
    assert!(search_event(&mut root, field, 1, b"unexpected").is_empty());
    assert!(!probe_step(&mut root, b"match"));
    assert!(root.node("Search Archived Tabs…").is_none());
}

#[test]
fn preset_capture_accepts_one_fixed_selection_and_reveals_it_without_focus() {
    use aven_settings_probe::aven_preset_capture_create as create;
    for (platform, width, height) in [
        (0, 412, 230),
        (1, 360, 190),
        (2, 412, 230),
        (1, 411, 230),
        (2, 0, 190),
    ] {
        assert!(create(platform, width, height).is_null());
    }
    for (platform, height) in [(1, 230), (2, 190)] {
        for width in [360, 412] {
            for (input, label) in [(b"0", "Circle"), (b"1", "Person")] {
                let mut root = Root(create(platform, width, height));
                assert!(!root.0.is_null());
                assert!(root.node("Circle").is_none());
                assert_eq!(unsafe { eidos_ui_snapshot(root.0, bytes(input)) }, 1);
                let selected = root.node(label).unwrap();
                let mut tiles = Vec::new();
                let mut checked = Vec::new();
                let mut scroll = None;
                let mut reveal = None;
                assert!(root
                    .updates(|c| match c.op {
                        0 if c.kind == 15 => {
                            assert_eq!(c.index, 9, "expected a content toggle");
                            tiles.push(c.id);
                        }
                        13 => panic!("unexpected preset focus request"),
                        64 => {
                            assert_eq!((c.id, c.checked), (selected, 1));
                            assert!(reveal.replace(c.index).is_none());
                        }
                        81 => {
                            assert_eq!(c.checked, u8::from(c.id == selected));
                            checked.push(c.id);
                        }
                        83 => {
                            assert!(scroll.replace(c.id).is_none());
                            assert_eq!(c.text.len, 5);
                            // SAFETY: Eidos retains text for this borrowed batch.
                            let label =
                                unsafe { std::slice::from_raw_parts(c.text.data, c.text.len) };
                            assert_eq!(label, b"Icons");
                        }
                        _ => {}
                    })
                    .is_empty());
                tiles.sort_unstable();
                checked.sort_unstable();
                assert_eq!(tiles.len(), 84);
                assert_eq!(checked, tiles);
                assert_eq!(reveal, Some(scroll.unwrap()));
                let nodes = unsafe { (*root.0).inspect() };
                assert_eq!(nodes.iter().filter(|n| n.kind == 15).count(), 84);
                assert_eq!(nodes.iter().any(|n| n.text == "Icon"), platform == 1);
                assert!(!nodes.iter().any(|n| n.text == "Use Default"));
                let home = root.node("Home").unwrap();
                assert!(root.click(home).is_empty());
                assert_eq!(unsafe { eidos_ui_snapshot(root.0, bytes(b"0")) }, 0);
            }
        }
    }
    for input in [b"".as_slice(), b"2", b"01"] {
        let root = Root(create(1, 360, 230));
        assert!(!root.0.is_null());
        assert_eq!(unsafe { eidos_ui_snapshot(root.0, bytes(input)) }, 0);
        assert!(root.node("Circle").is_none());
    }
}

#[test]
fn glance_requires_the_current_address_then_the_current_primary() {
    use aven_settings_probe::aven_glance_probe_create;
    assert!(aven_glance_probe_create(0).is_null());
    for platform in [1, 2] {
        let ptr = aven_glance_probe_create(platform);
        assert!(!ptr.is_null());
        let mut root = Root(ptr);
        let show = |root: &mut Root, step| {
            assert_eq!(unsafe { eidos_ui_snapshot(root.0, bytes(step)) }, 1);
            assert!(root.drain().is_empty());
        };
        let chooser = |root: &Root| {
            // Root owns the UI until after inspection. Copy only the node ID.
            unsafe { (*root.0).inspect() }
                .into_iter()
                .find(|n| n.text == "Choose Space")
                .map(|n| n.id)
        };
        show(&mut root, b"1");
        assert!(chooser(&root).is_some());
        let edit = root
            .node(if platform == 1 {
                "Address bar"
            } else {
                "glance.invalid"
            })
            .unwrap();
        assert!(root.click(root.node("Open in Work").unwrap()).is_empty());
        assert_eq!(root.click(edit), [b"edit"]);
        assert!(chooser(&root).is_none());
        show(&mut root, b"2");
        assert!(root.click(edit).is_empty());
        let current = root
            .node(if platform == 1 {
                "Address bar"
            } else {
                "Not secure, glance.invalid"
            })
            .unwrap();
        assert!(root.click(current).is_empty());
        let primary = root.node("Open in Work").unwrap();
        assert_eq!(root.click(primary), [b"promote"]);
        assert!(chooser(&root).is_none());
        show(&mut root, b"3");
        assert!(root.click(primary).is_empty());
        let menu = chooser(&root).unwrap();
        // The live UI must reject the click itself, even if no host intent is emitted.
        assert_eq!(unsafe { eidos_ui_event(root.0, menu, 0, bytes(&[]), 0) }, 0);
        assert!(root.drain().is_empty());
        show(&mut root, b"4");
        assert!(root.node("Open in Work").is_none());
        assert!(root.click(edit).is_empty());
    }
}

#[test]
fn download_filter_probes_accept_only_their_own_sequence_and_retire_search() {
    use aven_settings_probe::{
        aven_download_empty_probe_create, aven_download_filter_probe_create,
    };
    for empty in [false, true] {
        let create = |window: &str, platform| {
            let factory = if empty {
                aven_download_empty_probe_create
            } else {
                aven_download_filter_probe_create
            };
            // SAFETY: The UUID lives through this call. Root owns the non-null result.
            let ptr = unsafe { factory(bytes(window.as_bytes()), platform) };
            (!ptr.is_null()).then(|| Root(ptr))
        };
        for (window, platform) in [(PEER, 2), ("bad", 2), (WINDOW, 3)] {
            assert!(create(window, platform).is_none());
        }
        for platform in [
            2,
            #[cfg(target_vendor = "apple")]
            1,
        ] {
            let first = if empty { "empty" } else { "rows" };
            let mut root = create(WINDOW, platform).unwrap();
            assert!(root.drain().is_empty());
            assert!(download_snapshot(&mut root, first));
            assert!(root.drain().is_empty());
            let label = if platform == 1 {
                "Search Downloads…"
            } else {
                "Search Downloads"
            };
            let search = root.node(label).unwrap();
            let filter = root.node("Filter Downloads").unwrap();
            assert_eq!(root.node("Clear Search").is_some(), !empty);
            if !empty {
                assert!(download_snapshot(&mut root, "matches"));
                assert!(root.drain().is_empty());
                assert_eq!(root.node(label), Some(search));
                assert_eq!(root.node("Filter Downloads"), Some(filter));
            }
            assert!(download_snapshot(&mut root, ""));
            assert!(root.drain().is_empty());
            assert!(root.node(label).is_none());
            assert!(root.node("Filter Downloads").is_none());
            assert!(!download_snapshot(&mut root, first));

            let mut wrong = create(WINDOW, platform).unwrap();
            assert!(wrong.drain().is_empty());
            assert!(!download_snapshot(
                &mut wrong,
                if empty { "rows" } else { "empty" }
            ));
            assert!(wrong.drain().is_empty());
            assert!(wrong.node(label).is_none());
            assert!(!download_snapshot(&mut wrong, first));
        }
    }
}

#[test]
fn regular_window_footer_samples_route_once_and_revoke() {
    use aven_settings_probe::{aven_footer_probe_create, aven_footer_probe_sample};
    for (platform, outer) in [(1, "View Library"), (2, "Downloads")] {
        let mut root = Root(aven_footer_probe_create(platform));
        assert!(!root.0.is_null());
        let mut retired = None;
        for step in 1..=5 {
            let frame = aven_footer_probe_sample(platform, step, 0);
            assert_eq!(
                unsafe { eidos_ui_snapshot(root.0, frame) },
                1,
                "platform {platform}, step {step}"
            );
            assert!(root.drain().is_empty());
            if let Some(id) = retired.take() {
                assert!(root.click(id).is_empty());
            }
            if step == 5 {
                assert_eq!(root.node(outer), None);
                break;
            }
            let label = [outer, "Create New", "Space Home", "Space Work"][step as usize - 1];
            let id = root.node(label).unwrap();
            retired = Some(id);
            if step < 4 {
                let event = aven_footer_probe_sample(platform, step, 1);
                assert!(event.len > 0 && !event.data.is_null());
                // SAFETY: our synthetic factory returns a static, immutable sample.
                let expected = unsafe { std::slice::from_raw_parts(event.data, event.len) };
                assert_eq!(root.click(id), [expected]);
            }
        }
    }
}
