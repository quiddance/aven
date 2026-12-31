use aven_desktop_view::mount_window;
use eidos::{eidos_ui_event, eidos_ui_snapshot, eidos_ui_updates, Bytes, Commands, Ui};
use serde_json::{json, Value};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000000";
const OTHER: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000012";
const SPACE: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const TOKEN: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000042";
const OPEN: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000081";

fn frame(window: &str, revision: u64) -> Value {
    let sidebar: Value = serde_json::from_str(
        &include_str!("../../sidebar-ui/tests/fixtures/sidebar-v1.json").replace(WINDOW, window),
    )
    .unwrap();
    let mut rows: Vec<Value> = serde_json::from_str(include_str!(
        "../../command-ui/tests/fixtures/command-v1.json"
    ))
    .unwrap();
    rows[0]["session"] = json!(OPEN);
    rows[0]["revision"] = json!(revision);
    let mut find = json!({"generation":1,"query_revision":1,"count":"1 of 2","next":true,"previous":true,"close":true});
    if revision == 1 {
        find["replace_query"] = json!("seed")
    }
    json!({"version":1,"window":window,"revision":revision,"content":{
        "space":SPACE,"sidebar_token":TOKEN,"sidebar":sidebar,
        "find":{"document":1,"state":find},
        "commands":{"opening":1,"session":OPEN,"revision":revision,"state":rows[0]}
    }})
}

fn clear(revision: u64) -> Value {
    json!({"version":1,"window":WINDOW,"revision":revision,"content":null})
}

fn mount(window: &str) -> Ui {
    let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
    mount_window(&mut ui, window.into()).unwrap();
    ui
}

fn bytes(text: &str) -> Bytes {
    Bytes {
        data: text.as_ptr(),
        len: text.len(),
    }
}

fn deliver(ui: &mut Ui, text: &str) -> bool {
    // SAFETY: the UI and borrowed payload stay live on the owning thread until return.
    unsafe { eidos_ui_snapshot(ui, bytes(text)) == 1 }
}

fn send(ui: &mut Ui, frame: &Value) -> bool {
    deliver(ui, &frame.to_string())
}

fn node(ui: &Ui, name: &str) -> eidos::NodeSnapshot {
    ui.inspect().into_iter().find(|n| n.label == name).unwrap()
}

fn event(ui: &mut Ui, id: u32, kind: u32, text: &str) -> i32 {
    // SAFETY: dispatch is synchronous and borrows only test-owned data on this thread.
    unsafe { eidos_ui_event(ui, id, kind, bytes(text), 0) }
}

fn drain(ui: &mut Ui) -> Vec<Value> {
    let mut batch = Commands::default();
    let mut intents = Vec::new();
    // SAFETY: copy the command payloads before the next mutation of this owned surface.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut batch), 1);
        for index in 0..batch.len {
            let cmd = &*batch.data.add(index);
            if cmd.op == 30 {
                assert!(cmd.text.len > 0);
                let text = std::slice::from_raw_parts(cmd.text.data, cmd.text.len);
                intents.push(serde_json::from_slice(text).unwrap());
            }
        }
    }
    intents
}

#[test]
fn actual_bytes_drive_two_roots_and_emit_existing_scoped_payloads() {
    let mut ui = mount(WINDOW);
    let mut other = mount(OTHER);
    let first = frame(WINDOW, 1);
    assert!(!send(&mut other, &first));
    assert!(send(&mut other, &frame(OTHER, 1)));
    assert!(send(&mut ui, &first));
    let field = node(&ui, "Find in page");
    assert_eq!(field.text, "seed");
    let row = node(&ui, "New Document").id;
    let tab = node(&ui, "Regular").id;
    let next = node(&ui, "Find Next").id;
    assert_eq!(event(&mut ui, field.id, 1, "東京"), 1);
    for id in [next, row, tab] {
        assert_eq!(event(&mut ui, id, 0, ""), 1);
    }
    assert!(drain(&mut other).is_empty());
    let intents = drain(&mut ui);
    assert_eq!(intents.len(), 4);
    for item in &intents {
        assert_eq!(item["window"], WINDOW);
        assert_eq!(item["space"], SPACE);
        assert_eq!(item["revision"], 1);
        assert_eq!(item["version"], 1);
    }
    let payload =
        |i: usize| serde_json::from_str::<Value>(intents[i]["payload"].as_str().unwrap()).unwrap();
    assert_eq!(intents[0]["kind"], "find");
    assert_eq!(
        payload(0),
        json!({"generation":1,"query_revision":2,"edit":"東京"})
    );
    assert_eq!(
        payload(1),
        json!({"generation":1,"query_revision":2,"action":"find.next"})
    );
    assert_eq!(intents[2]["kind"], "commands");
    assert_eq!(
        intents[2]["payload"],
        include_str!("fixtures/command-selection-v1.jsonl")
            .lines()
            .next()
            .unwrap()
    );
    assert_eq!(intents[3]["kind"], "sidebar");
    assert!(intents[3]["payload"]
        .as_str()
        .unwrap()
        .starts_with(&format!("1|{WINDOW}|{SPACE}|{TOKEN}|tab|")));
    let mut second = frame(WINDOW, 2);
    assert!(!send(&mut ui, &second));
    second["content"]["find"]["state"]["query_revision"] = json!(2);
    second["content"]["find"]["state"]["count"] = json!("2 of 2");
    assert!(send(&mut ui, &second));
    assert_eq!(node(&ui, "Find in page").id, field.id);
    assert_eq!(node(&ui, "Find in page").text, "東京");
    assert_eq!(node(&ui, "New Document").id, row);
    assert_eq!(node(&other, "Find in page").text, "seed");
    assert!(send(&mut ui, &clear(3)));
    assert!(!send(&mut ui, &second));
    assert_eq!(event(&mut ui, row, 0, ""), 0);
    assert_eq!(event(&mut ui, field.id, 1, "late"), 0);
    assert!(drain(&mut ui).is_empty());
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.text.is_empty() && n.label.is_empty()));
    assert_eq!(node(&other, "Find in page").text, "seed");
}

#[test]
fn malformed_nested_frames_do_not_partially_replace_controls() {
    let mut ui = mount(WINDOW);
    assert!(send(&mut ui, &frame(WINDOW, 1)));
    let old = node(&ui, "Find in page");
    let row = node(&ui, "New Document");
    let mut next = frame(WINDOW, 2);
    next["content"]["find"]["state"]["generation"] = json!(2);
    next["content"]["find"]["state"]["replace_query"] = json!("new");
    let invalid: &[fn(&mut Value)] = &[
        |v| {
            v.as_object_mut().unwrap().remove("content");
        },
        |v| v["version"] = json!(2),
        |v| v["content"]["sidebar"]["space"] = json!(OTHER),
        |v| v["content"]["sidebar_token"] = json!("bad"),
        |v| v["content"]["find"]["state"]["count"] = json!("bad\0label"),
        |v| v["content"]["find"]["state"]["query_revision"] = json!(null),
        |v| v["content"]["commands"]["session"] = json!(OTHER),
        |v| v["content"]["commands"]["state"]["revision"] = json!(1),
        |v| v["content"]["commands"]["state"]["list"][0]["handle"] = json!(0),
        |v| {
            v["content"]["commands"]["revision"] = json!(1);
            v["content"]["commands"]["state"]["revision"] = json!(1);
        },
    ];
    for mutate in invalid {
        let mut bad = next.clone();
        mutate(&mut bad);
        assert!(!send(&mut ui, &bad));
    }
    for key in ["generation", "handle", "pinsCollapsed", "revision"] {
        let data = next.to_string();
        let bad = data.replacen(
            &format!("\"{key}\":"),
            &format!("\"{key}\":1,\"{key}\":"),
            1,
        );
        assert_ne!(data, bad);
        assert!(!deliver(&mut ui, &bad));
    }
    assert_eq!(node(&ui, "Find in page").id, old.id);
    assert_eq!(node(&ui, "Find in page").text, "seed");
    assert_eq!(node(&ui, "New Document").id, row.id);
    assert!(send(&mut ui, &next));
    assert_ne!(node(&ui, "Find in page").id, old.id);
    assert_eq!(node(&ui, "Find in page").text, "new");
    assert_eq!(event(&mut ui, old.id, 1, "late"), 0);
    let mut stale = frame(WINDOW, 3);
    stale["content"]["find"]["state"]["replace_query"] = json!("stale");
    assert!(!send(&mut ui, &stale));
    assert!(send(&mut ui, &clear(4)));
    next["revision"] = json!(5);
    assert!(!send(&mut ui, &next));
}

#[test]
fn absence_retires_both_openings_and_old_frames_cannot_reopen_them() {
    let mut ui = mount(WINDOW);
    assert!(send(&mut ui, &frame(WINDOW, 1)));
    let mut closed = frame(WINDOW, 2);
    closed["content"]["find"] = Value::Null;
    closed["content"]["commands"] = Value::Null;
    assert!(send(&mut ui, &closed));
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.label != "Find in page" && n.label != "New Document"));
    let mut next = frame(WINDOW, 3);
    next["content"]["find"]["state"]["replace_query"] = json!("new");
    assert!(!send(&mut ui, &next));
    next["content"]["find"]["state"]["generation"] = json!(2);
    assert!(!send(&mut ui, &next));
    next["content"]["commands"]["opening"] = json!(3);
    next["content"]["commands"]["session"] = json!(OTHER);
    next["content"]["commands"]["state"]["session"] = json!(OTHER);
    assert!(send(&mut ui, &next));
    assert_eq!(node(&ui, "Find in page").text, "new");
}
