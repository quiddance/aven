use super::*;
use eidos::{
    eidos_ui_destroy, eidos_ui_event, eidos_ui_lifecycle, eidos_ui_snapshot, eidos_ui_updates,
    Bytes, Commands,
};

fn bytes(value: &str) -> Bytes {
    Bytes {
        data: value.as_ptr(),
        len: value.len(),
    }
}

// Only synthetic values. The extra fragment lets us exercise malformed numbers
// and duplicate keys without first normalizing them through a JSON value.
struct Root(*mut Ui);
impl Root {
    fn new() -> Self {
        let root = eidos::create_app(surface);
        assert!(!root.is_null());
        let mut root = Self(root);
        assert!(root.drain().is_empty());
        root
    }

    fn snapshot(&mut self, extra: &str, accepted: bool) {
        let data = format!(r#"{{"count":"","previous":true,"next":true,"close":true{extra}}}"#);
        assert_eq!(
            unsafe { eidos_ui_snapshot(self.0, bytes(&data)) },
            i32::from(accepted)
        );
    }

    fn bind(&mut self, generation: u64) {
        self.snapshot(
            &format!(r#","generation":{generation},"replace_query":"""#),
            true,
        );
    }

    fn query(&self) -> eidos::NodeSnapshot {
        unsafe { (*self.0).inspect() }
            .into_iter()
            .find(|node| node.label == "Find in page")
            .unwrap()
    }

    fn event(&mut self, kind: u32, value: &str) {
        let id = if kind == 0 {
            unsafe { (*self.0).inspect() }
                .into_iter()
                .find(|n| n.text == "Find Next")
                .unwrap()
                .id
        } else {
            self.query().id
        };
        assert_eq!(
            unsafe { eidos_ui_event(self.0, id, kind, bytes(value), 0) },
            1
        );
    }

    // The factory result stays on this thread. Copy all queued intents before
    // the next mutation, including those emitted before a synthetic rebind.
    fn drain(&mut self) -> Vec<Value> {
        let mut batch = Commands::default();
        let mut result = Vec::new();
        unsafe {
            assert_eq!(eidos_ui_updates(self.0, &mut batch), 1);
            for i in 0..batch.len {
                let command = &*batch.data.add(i);
                if command.op == 30 {
                    assert!(command.text.len > 0);
                    let data = std::slice::from_raw_parts(command.text.data, command.text.len);
                    result.push(serde_json::from_slice(data).unwrap());
                }
            }
        }
        result
    }
}

impl Drop for Root {
    fn drop(&mut self) {
        unsafe { eidos_ui_destroy(self.0) };
    }
}

#[test]
fn queued_payloads_keep_the_emitting_generation() {
    let mut a = Root::new();
    let mut b = Root::new();
    a.bind(1);
    b.bind(8);
    a.event(1, "first");
    a.event(3, "");
    b.event(0, "");
    a.bind(2);
    assert_eq!(a.query().text, "");
    a.event(0, "");
    assert_eq!(
        a.drain(),
        [
            json!({"generation":1,"edit":"first"}),
            json!({"generation":1,"submit":{"shift":false,"control":false,"alt":false,"command":false}}),
            json!({"generation":2,"action":"find.next"}),
        ]
    );
    assert_eq!(b.drain(), [json!({"generation":8,"action":"find.next"})]);
    a.snapshot(r#","generation":2,"shown":false"#, true);
    a.event(1, "hidden");
    assert!(a.drain().is_empty());
    a.bind(3);
    a.event(1, "queued");
    assert_eq!(unsafe { eidos_ui_lifecycle(a.0, 5) }, 1);
    a.event(1, "late");
    assert_eq!(a.drain(), [json!({"generation":3,"edit":"queued"})]);
    drop(a);
    assert!(b.drain().is_empty());
}

#[test]
fn invalid_transitions_preserve_draft_and_binding() {
    let mut root = Root::new();
    root.snapshot(r#","generation":2"#, false);
    root.snapshot(r#","generation":null,"replace_query":"bad""#, false);
    root.event(1, "legacy");
    assert_eq!(root.drain(), [json!({"edit":"legacy"})]);
    root.bind(2);
    root.event(1, "current");
    root.snapshot(r#","generation":2"#, true);
    assert_eq!(root.drain(), [json!({"generation":2,"edit":"current"})]);
    for invalid in [
        "",
        r#","replace_query":"bad""#,
        r#","generation":3"#,
        r#","generation":3,"replace_query":null"#,
        r#","generation":3,"replace_query":"bad\u0000""#,
        r#","generation":1,"replace_query":"bad""#,
        r#","generation":3,"generation":4,"replace_query":"bad""#,
        r#","generation":18446744073709551616,"replace_query":"bad""#,
    ] {
        root.snapshot(invalid, false);
        assert_eq!(root.query().text, "current");
        root.event(0, "");
        assert_eq!(root.drain(), [json!({"generation":2,"action":"find.next"})]);
    }
}

#[test]
fn max_generation_survives_edit_delivery_failure() {
    let mut root = Root::new();
    for bad in ["0", "-1", "1.5", "true", r#""1""#] {
        root.snapshot(&format!(r#","generation":{bad},"replace_query":"""#), false);
    }
    root.bind(u64::MAX);
    root.event(1, &"a".repeat(1024 * 1024));
    assert_eq!(
        root.drain(),
        [json!({"generation":u64::MAX,"error":"edit-undelivered"})]
    );
}

impl Root {
    fn click(&mut self, label: &str, enabled: bool) -> Vec<Value> {
        let id = unsafe { (*self.0).inspect() }
            .into_iter()
            .find(|n| n.text == label)
            .unwrap()
            .id;
        assert_eq!(
            unsafe { eidos_ui_event(self.0, id, 0, Bytes::default(), 0) },
            i32::from(enabled)
        );
        self.drain()
    }

    fn assert_blocked(&mut self) {
        for button in ["Find Next", "Find Previous"] {
            assert!(self.click(button, false).is_empty());
        }
        self.event(3, "");
        assert!(self.drain().is_empty());
    }
}

#[test]
fn escaped_overflow_blocks_only_navigation_until_a_new_legacy_edit() {
    let mut a = Root::new();
    let mut b = Root::new();
    for root in [&mut a, &mut b] {
        root.snapshot("", true);
        assert!(root.drain().is_empty());
    }
    // Small enough before JSON escaping, too large after serialization.
    a.event(1, &"\"".repeat(512 * 1024));
    assert_eq!(a.drain(), [json!({"error":"edit-undelivered"})]);
    a.assert_blocked();
    let refresh = r#"{"count":"1 of 2","previous":true,"next":false,"close":true}"#;
    assert_eq!(unsafe { eidos_ui_snapshot(a.0, bytes(refresh)) }, 1);
    assert!(a.drain().is_empty());
    a.assert_blocked();
    assert_eq!(
        a.click("Close Find", true),
        [json!({"action":"find.close"})]
    );
    assert_eq!(b.click("Find Next", true), [json!({"action":"find.next"})]);
    a.event(1, "new");
    assert_eq!(a.drain(), [json!({"edit":"new"})]);
    assert!(a.click("Find Next", false).is_empty());
    assert_eq!(
        a.click("Find Previous", true),
        [json!({"action":"find.previous"})]
    );
    a.event(3, "");
    assert_eq!(a.drain()[0]["submit"]["shift"], false);
}

#[test]
fn scoped_recovery_requires_authoritative_replacement_or_accepted_edit() {
    let mut root = Root::new();
    root.snapshot(r#","query_revision":1,"replace_query":"x""#, false);
    root.snapshot(
        r#","generation":2,"query_revision":1,"replace_query":"x""#,
        true,
    );
    assert!(root.drain().is_empty());
    let queued = root.click("Find Next", true);
    root.event(1, &"a".repeat(1024 * 1024));
    assert_eq!(
        root.drain(),
        [json!({"generation":2,"query_revision":2,"error":"edit-undelivered"})]
    );
    assert_eq!(
        queued,
        [json!({"generation":2,"query_revision":1,"action":"find.next"})]
    );
    for invalid in [
        r#","generation":2,"query_revision":1"#,
        r#","generation":2,"query_revision":3"#,
        r#","generation":2,"query_revision":2,"replace_query":"stale""#,
        r#","generation":3,"replace_query":"downgrade""#,
        r#","generation":3,"query_revision":0,"replace_query":"bad""#,
    ] {
        root.snapshot(invalid, false);
        assert!(root.drain().is_empty());
        root.assert_blocked();
    }
    root.snapshot(r#","generation":2,"query_revision":2"#, true);
    assert!(root.drain().is_empty());
    root.assert_blocked();
    assert_eq!(
        root.click("Close Find", true),
        [json!({"generation":2,"action":"find.close"})]
    );
    root.snapshot(
        r#","generation":2,"query_revision":3,"replace_query":"seed""#,
        true,
    );
    assert!(root.drain().is_empty());
    assert_eq!(root.query().text, "seed");
    assert_eq!(
        root.click("Find Next", true),
        [json!({"generation":2,"query_revision":3,"action":"find.next"})]
    );
    root.event(1, "changed");
    assert_eq!(
        root.drain(),
        [json!({"generation":2,"query_revision":4,"edit":"changed"})]
    );
    root.event(3, "");
    assert_eq!(
        root.drain(),
        [
            json!({"generation":2,"query_revision":4,"submit":{"shift":false,"command":false,"alt":false,"control":false}})
        ]
    );
}

#[test]
fn revision_exhaustion_cannot_wrap_or_recover_in_place() {
    let mut root = Root::new();
    root.snapshot(
        &format!(
            r#","generation":1,"query_revision":{},"replace_query":"seed""#,
            u64::MAX
        ),
        true,
    );
    assert!(root.drain().is_empty());
    root.event(1, "new");
    assert_eq!(
        root.drain(),
        [json!({"generation":1,"query_revision":u64::MAX,"error":"edit-undelivered"})]
    );
    root.assert_blocked();
    root.snapshot(
        r#","generation":2,"query_revision":1,"replace_query":"seed""#,
        true,
    );
    assert!(root.drain().is_empty());
    assert_eq!(
        root.click("Find Next", true),
        [json!({"generation":2,"query_revision":1,"action":"find.next"})]
    );
}

#[test]
fn stale_counts_cannot_reenable_host_disabled_arrows_after_recovery() {
    let mut root = Root::new();
    root.snapshot(
        r#","generation":1,"query_revision":1,"replace_query":"seed""#,
        true,
    );
    assert!(root.drain().is_empty());
    root.event(1, &"a".repeat(1024 * 1024));
    assert_eq!(
        root.drain(),
        [json!({"generation":1,"query_revision":2,"error":"edit-undelivered"})]
    );
    let disabled = r#"{"generation":1,"query_revision":2,"count":"0 of 0","previous":false,"next":false,"close":true}"#;
    assert_eq!(unsafe { eidos_ui_snapshot(root.0, bytes(disabled)) }, 1);
    assert!(root.drain().is_empty());
    root.assert_blocked();
    root.event(1, "new");
    assert_eq!(
        root.drain(),
        [json!({"generation":1,"query_revision":3,"edit":"new"})]
    );
    let stale = r#"{"generation":1,"query_revision":2,"count":"1 of 2","previous":true,"next":true,"close":true}"#;
    assert_eq!(unsafe { eidos_ui_snapshot(root.0, bytes(stale)) }, 0);
    assert!(root.drain().is_empty());
    for name in ["Find Previous", "Find Next"] {
        assert!(root.click(name, false).is_empty());
    }
    root.event(3, "");
    assert_eq!(root.drain()[0]["query_revision"], 3);
}
