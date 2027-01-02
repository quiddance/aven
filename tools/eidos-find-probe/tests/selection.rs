use aven_find_probe::eidos_app_create;
use eidos::{
    eidos_ui_destroy, eidos_ui_event, eidos_ui_snapshot, eidos_ui_updates, Bytes, Commands, Ui,
};
use std::collections::BTreeMap;

// Public include/eidos_ui.h. Copy only the relevant commands while each batch is live.
#[derive(Debug, PartialEq)]
enum Update {
    Visible(u32, bool),
    SelectAll(u32),
    Intent(String),
}
use Update::*;

struct Root {
    ui: *mut Ui,
    ids: BTreeMap<String, u32>,
    row: u32,
}

fn bytes(value: &str) -> Bytes {
    Bytes {
        data: value.as_ptr(),
        len: value.len(),
    }
}

// One owned root per factory call, always accessed on the creating test thread.
// Payloads live through the call. No command pointers escape drain.
impl Root {
    fn new() -> Self {
        let ui = eidos_app_create();
        assert!(!ui.is_null());
        let mut root = Self {
            ui,
            ids: BTreeMap::new(),
            row: 0,
        };
        let initial = root.drain();
        assert_eq!(root.ids.len(), 5);
        let query = root.ids["find.query"];
        let nodes = unsafe { (*ui).inspect() };
        root.row = nodes
            .iter()
            .find(|node| node.id == query)
            .unwrap()
            .parent
            .unwrap();
        assert_eq!(initial, [Visible(root.ids["find.count"], false)]);
        root
    }

    fn snapshot(&mut self, extra: &str) -> Vec<Update> {
        let data = format!(r#"{{"previous":false,"next":false,"close":true,{extra}}}"#);
        assert_eq!(unsafe { eidos_ui_snapshot(self.ui, bytes(&data)) }, 1);
        self.drain()
    }

    fn edit(&mut self, phase: u8) -> Vec<Update> {
        assert_eq!(
            unsafe { eidos_ui_event(self.ui, self.ids["find.query"], 1, bytes("東"), phase) },
            1
        );
        self.drain()
    }

    fn drain(&mut self) -> Vec<Update> {
        let mut batch = Commands::default();
        let mut updates = Vec::new();
        unsafe {
            assert_eq!(eidos_ui_updates(self.ui, &mut batch), 1);
            for index in 0..batch.len {
                let cmd = &*batch.data.add(index);
                match cmd.op {
                    1 => panic!("unexpected removal of retained control"),
                    13 => {
                        assert_eq!(cmd.index, 1);
                        updates.push(SelectAll(cmd.id));
                    }
                    36 => {
                        assert_eq!(cmd.index, 3);
                        updates.push(Visible(cmd.id, cmd.checked == 1));
                    }
                    30 | 45 => {
                        assert!(cmd.text.len > 0);
                        let payload = std::slice::from_raw_parts(cmd.text.data, cmd.text.len);
                        let text = std::str::from_utf8(payload).unwrap().to_owned();
                        if cmd.op == 30 {
                            updates.push(Intent(text));
                        } else {
                            assert!(self.ids.insert(text, cmd.id).is_none());
                        }
                    }
                    _ => {}
                }
            }
        }
        updates
    }
}

impl Drop for Root {
    fn drop(&mut self) {
        unsafe { eidos_ui_destroy(self.ui) };
    }
}

const SELECT: &str = r#""count":"","select_all":true"#;

#[test]
fn retained_row_reveals_before_repeated_selection() {
    let mut root = Root::new();
    let count = root.ids["find.count"];
    let query = root.ids["find.query"];
    assert_eq!(root.snapshot(r#""count":"0 of 0""#), [Visible(count, true)]);
    assert_eq!(root.snapshot(r#""count":"""#), [Visible(count, false)]);
    assert_eq!(
        root.snapshot(r#""count":"","shown":false,"select_all":true"#),
        [Visible(root.row, false)]
    );
    assert_eq!(
        root.snapshot(SELECT),
        [Visible(root.row, true), SelectAll(query)]
    );
    assert_eq!(root.snapshot(SELECT), [SelectAll(query)]);
    assert!(root.snapshot(r#""count":"""#).is_empty());
    assert_eq!(root.snapshot(r#""count":"2 of 3""#), [Visible(count, true)]);
}

#[test]
fn composition_suppresses_selection_only_on_its_own_surface() {
    let mut root = Root::new();
    let mut peer = Root::new();
    assert!(root.edit(1).is_empty());
    assert!(root.snapshot(SELECT).is_empty());
    assert_eq!(peer.snapshot(SELECT), [SelectAll(peer.ids["find.query"])]);
    assert_eq!(root.edit(2), [Intent(r#"{"edit":"東"}"#.into())]);
    assert_eq!(root.snapshot(SELECT), [SelectAll(root.ids["find.query"])]);
}
