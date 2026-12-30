use aven_find_probe::eidos_app_create;
use eidos::{
    eidos_ui_destroy, eidos_ui_event, eidos_ui_snapshot, eidos_ui_updates, Bytes, Commands, Ui,
};
use serde_json::{json, Value};
use std::collections::BTreeMap;

// Public include/eidos_ui.h event and update codes at the documented draft.
const CLICK: u32 = 0;
const EDIT: u32 = 1;
const SUBMIT: u32 = 3;
const INTENT: u32 = 30;
const AUTOMATION_ID: u32 = 45;

struct Root {
    ui: *mut Ui,
    ids: BTreeMap<String, u32>,
}

fn bytes(text: &str) -> Bytes {
    Bytes {
        data: text.as_ptr(),
        len: text.len(),
    }
}

// Each root owns a live factory result on this test thread. ABI inputs live
// through each call. No borrowed outputs survive a mutation or destruction.
impl Root {
    fn new() -> Self {
        let ui = eidos_app_create();
        assert!(!ui.is_null());
        let mut root = Self {
            ui,
            ids: BTreeMap::new(),
        };
        assert!(root.drain().is_empty());
        assert_eq!(root.ids.len(), 5);
        assert_eq!(root.node("find.query").label, "Find in page");
        assert_eq!(root.node("find.previous").text, "Find Previous");
        assert_eq!(root.node("find.next").text, "Find Next");
        assert_eq!(root.node("find.close").text, "Close Find");
        assert_eq!(root.node("find.count").text, "");
        root
    }

    fn node(&self, name: &str) -> eidos::NodeSnapshot {
        unsafe { (*self.ui).inspect() }
            .into_iter()
            .find(|n| n.id == self.ids[name])
            .unwrap()
    }

    fn snapshot(&mut self, text: &str) -> i32 {
        let status = unsafe { eidos_ui_snapshot(self.ui, bytes(text)) };
        assert!(self.drain().is_empty());
        status
    }

    fn event(&mut self, name: &str, kind: u32, text: &str, flags: u8) -> Vec<Value> {
        assert_eq!(
            unsafe { eidos_ui_event(self.ui, self.ids[name], kind, bytes(text), flags) },
            1
        );
        self.drain()
    }

    fn assert_disabled(&mut self, name: &str) {
        assert_eq!(
            unsafe { eidos_ui_event(self.ui, self.ids[name], CLICK, Bytes::default(), 0) },
            0
        );
        assert!(self.drain().is_empty());
    }

    fn drain(&mut self) -> Vec<Value> {
        let mut batch = Commands::default();
        let mut intents = Vec::new();
        unsafe {
            assert_eq!(eidos_ui_updates(self.ui, &mut batch), 1);
            for i in 0..batch.len {
                let cmd = &*batch.data.add(i);
                if matches!(cmd.op, INTENT | AUTOMATION_ID) {
                    assert!(cmd.text.len > 0);
                    let payload = std::slice::from_raw_parts(cmd.text.data, cmd.text.len);
                    if cmd.op == INTENT {
                        intents.push(serde_json::from_slice(payload).unwrap());
                    } else {
                        let name = std::str::from_utf8(payload).unwrap();
                        assert!(self.ids.insert(name.to_owned(), cmd.id).is_none());
                    }
                }
            }
        }
        intents
    }
}

impl Drop for Root {
    fn drop(&mut self) {
        unsafe { eidos_ui_destroy(self.ui) };
    }
}

const COUNTS: &str = r#"{"count":"1 of 2","previous":false,"next":true,"close":true}"#;

#[test]
fn composition_survives_count_update_and_stays_local() {
    let mut a = Root::new();
    let mut b = Root::new();
    assert!(a.event("find.query", EDIT, "東", 1).is_empty());
    assert!(a.event("find.query", SUBMIT, "", 0).is_empty());
    assert_eq!(a.snapshot(COUNTS), 1);
    assert_eq!(a.node("find.query").text, "東");
    assert_eq!(a.node("find.count").text, "1 of 2");
    assert_eq!(b.node("find.query").text, "");
    assert_eq!(b.node("find.count").text, "");
    assert!(a.event("find.query", EDIT, "東京", 1).is_empty());
    assert_eq!(
        a.event("find.query", EDIT, "東京", 2),
        [json!({"edit":"東京"})]
    );
    assert_eq!(
        a.event("find.query", SUBMIT, "", 1),
        [json!({"submit":{"shift":true,"control":false,"alt":false,"command":false}})]
    );
    drop(a);
    assert_eq!(
        b.event("find.query", EDIT, "sample", 0),
        [json!({"edit":"sample"})]
    );
}

#[test]
fn host_controls_availability_and_replacement() {
    let mut root = Root::new();
    for id in ["find.previous", "find.next", "find.close"] {
        root.assert_disabled(id);
    }
    assert_eq!(root.snapshot(COUNTS), 1);
    root.assert_disabled("find.previous");
    for id in ["find.next", "find.close"] {
        assert_eq!(root.event(id, CLICK, "", 0), [json!({"action":id})]);
    }
    assert_eq!(
        root.snapshot(
            r#"{"count":"","previous":true,"next":false,"close":false,"replace_query":"test"}"#
        ),
        1
    );
    assert_eq!(root.node("find.query").text, "test");
    root.assert_disabled("find.next");
    assert_eq!(
        root.event("find.previous", CLICK, "", 0),
        [json!({"action":"find.previous"})]
    );
}

#[test]
fn invalid_snapshot_is_atomic() {
    let mut root = Root::new();
    assert_eq!(root.snapshot(COUNTS), 1);
    for invalid in [
        "{",
        r#"{"count":"bad"}"#,
        r#"{"count":"bad","previous":true,"next":false,"close":false,"replace_query":"\u0000"}"#,
    ] {
        assert_eq!(root.snapshot(invalid), 0);
        assert_eq!(root.node("find.count").text, "1 of 2");
        assert_eq!(root.node("find.query").text, "");
        root.assert_disabled("find.previous");
    }
    assert_eq!(
        root.snapshot(r#"{"count":"2 of 2","previous":true,"next":false,"close":true}"#),
        1
    );
    assert_eq!(root.node("find.count").text, "2 of 2");
    assert_eq!(
        root.event("find.previous", CLICK, "", 0),
        [json!({"action":"find.previous"})]
    );
}

#[test]
fn oversized_edit_reports_failed_delivery() {
    let mut root = Root::new();
    assert_eq!(
        root.event("find.query", EDIT, &"a".repeat(1024 * 1024), 0),
        [json!({"error":"edit-undelivered"})]
    );
}

#[test]
fn repeated_submit_and_empty_edit_are_distinct() {
    let mut root = Root::new();
    assert_eq!(
        root.event("find.query", EDIT, "query", 0),
        [json!({"edit":"query"})]
    );
    for _ in 0..2 {
        assert_eq!(
            root.event("find.query", SUBMIT, "", 0),
            [json!({"submit":{"shift":false,"control":false,"alt":false,"command":false}})]
        );
    }
    assert_eq!(root.event("find.query", EDIT, "", 0), [json!({"edit":""})]);
    assert_eq!(root.node("find.query").text, "");
}

#[test]
fn closing_one_root_with_pending_edits_does_not_redirect_them() {
    let mut other = Root::new();
    let root = Root::new();
    // Close without fetching this surface's queued intent.
    assert_eq!(
        unsafe { eidos_ui_event(root.ui, root.ids["find.query"], EDIT, bytes("pending"), 0) },
        1
    );
    drop(root);
    assert!(other.drain().is_empty());
    assert_eq!(other.node("find.query").text, "");
    assert_eq!(
        other.event("find.query", EDIT, "new", 0),
        [json!({"edit":"new"})]
    );
}
