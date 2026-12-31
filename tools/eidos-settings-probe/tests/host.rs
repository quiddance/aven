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
        let mut commands = Commands::default();
        let mut result = Vec::new();
        unsafe {
            assert_eq!(eidos_ui_updates(self.0, &mut commands), 1);
            for index in 0..commands.len {
                let cmd = &*commands.data.add(index);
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
