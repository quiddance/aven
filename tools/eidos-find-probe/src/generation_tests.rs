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
