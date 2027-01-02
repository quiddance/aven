use aven_desktop_view::{mount_window, mount_window_with_toolbar};
use aven_toolbar_view::Host;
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

fn back_button(ui: &Ui) -> u32 {
    ui.inspect()
        .into_iter()
        .find(|n| n.text == "Back")
        .unwrap()
        .id
}

fn integrated(host: Host) -> Ui {
    let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
    mount_window_with_toolbar(&mut ui, WINDOW.into(), host).unwrap();
    ui
}

fn combined(revision: u64) -> Value {
    let mut value = frame(WINDOW, revision);
    let raw = include_str!("../../toolbar-view/tests/fixtures/toolbar-v1.jsonl")
        .lines()
        .nth(revision as usize - 1)
        .unwrap();
    let mut toolbar: Value = serde_json::from_str(&raw.replace(SPACE, WINDOW)).unwrap();
    toolbar["revision"] = json!(revision + 10);
    toolbar["page"] = json!(7);
    value["content"]["toolbar"] = toolbar;
    value
}

#[test]
fn both_toolbar_placements_preserve_editor_and_commands_across_refresh() {
    for (host, label) in [(Host::Mac, "Address bar"), (Host::Windows, "example.test")] {
        let mut ui = integrated(host);
        let first = combined(1);
        assert!(send(&mut ui, &first));
        let field = node(&ui, "Find in page").id;
        let row = node(&ui, "New Document").id;
        let address = node(&ui, label).id;
        let back = back_button(&ui);
        assert_eq!(event(&mut ui, address, 0, ""), 1);
        event(&mut ui, back, 0, "");
        let token = first["content"]["toolbar"]["address"]["token"]
            .as_str()
            .unwrap();
        assert_eq!(
            drain(&mut ui),
            [
                json!({"version":1,"window":WINDOW,"space":SPACE,"revision":1,"kind":"toolbar","payload":format!("1|{WINDOW}|{token}|edit-current")})
            ]
        );
        assert_eq!(event(&mut ui, field, 1, "東京"), 1);
        assert_eq!(drain(&mut ui)[0]["kind"], "find");
        let mut next = combined(2);
        next["content"]["find"]["state"]["query_revision"] = json!(2);
        assert!(send(&mut ui, &next));
        assert_eq!(node(&ui, "Find in page").id, field);
        assert_eq!(node(&ui, "Find in page").text, "東京");
        assert_eq!(node(&ui, "New Document").id, row);
        assert_eq!(back_button(&ui), back);
        assert_eq!(event(&mut ui, back, 0, ""), 1);
        assert_eq!(event(&mut ui, row, 0, ""), 1);
        let events = drain(&mut ui);
        let token = next["content"]["toolbar"]["navigation"]["token"]
            .as_str()
            .unwrap();
        assert_eq!(events[0]["payload"], format!("1|{WINDOW}|{token}|back"));
        assert_eq!(events[0]["revision"], 2);
        assert_eq!(events[1]["kind"], "commands");
        assert!(send(&mut ui, &clear(3)));
        assert_eq!(event(&mut ui, back, 0, ""), 0);
        assert_eq!(event(&mut ui, address, 0, ""), 0);
        assert!(drain(&mut ui).is_empty());
    }
}

#[test]
fn a_continuing_editor_requires_the_same_navigation_page() {
    for host in [Host::Mac, Host::Windows] {
        for address_only in [false, true] {
            let mut ui = integrated(host);
            assert!(send(&mut ui, &combined(1)));
            let field = node(&ui, "Find in page").id;
            let mut next = combined(2);
            next["content"]["toolbar"]["page"] = json!(8);
            if address_only {
                next["content"]["toolbar"]["navigation"] = Value::Null;
            }
            assert!(!send(&mut ui, &next));
            assert_eq!(event(&mut ui, field, 1, "stale"), 0);
            assert!(drain(&mut ui).is_empty());
            assert!(send(&mut ui, &clear(3)));
        }
        let mut ui = integrated(host);
        let mut first = combined(1);
        first["content"]["toolbar"]["navigation"] = Value::Null;
        assert!(!send(&mut ui, &first));

        let mut ui = integrated(host);
        assert!(send(&mut ui, &combined(1)));
        let old = node(&ui, "Find in page").id;
        let mut next = combined(2);
        next["content"]["toolbar"]["page"] = json!(8);
        next["content"]["find"]["document"] = json!(2);
        next["content"]["find"]["state"]["generation"] = json!(2);
        next["content"]["find"]["state"]["replace_query"] = json!("replacement");
        assert!(send(&mut ui, &next));
        let field = node(&ui, "Find in page");
        assert_ne!(field.id, old);
        assert_eq!(field.text, "replacement");
    }
}

#[test]
fn toolbar_is_required_only_when_mounted_and_rejection_retires_all_targets() {
    let mut legacy = mount(WINDOW);
    assert!(!send(&mut legacy, &combined(1)));
    let mut null = combined(2);
    null["content"]["toolbar"] = Value::Null;
    assert!(!send(&mut legacy, &null));
    let mut stale = combined(2);
    stale["content"]["toolbar"]["revision"] = json!(11);
    let mut foreign = combined(2);
    foreign["content"]["toolbar"]["window"] = json!(OTHER);
    let mut bad = combined(2);
    bad["content"]["toolbar"]["navigation"]["window"] = json!(OTHER);
    let mut wrong = combined(2);
    wrong["window"] = json!(OTHER);
    let mut live = integrated(Host::Windows);
    assert!(send(&mut live, &combined(1)));
    let back = back_button(&live);
    assert!(!send(&mut live, &wrong));
    assert!(!send(&mut live, &combined(1)));
    assert_eq!(event(&mut live, back, 0, ""), 1);
    assert_eq!(drain(&mut live)[0]["kind"], "toolbar");
    let duplicate = combined(2)
        .to_string()
        .replace("\"page\":7", "\"page\":7,\"page\":7");
    for raw in [frame(WINDOW, 2), null, stale, foreign, bad]
        .map(|v| v.to_string())
        .into_iter()
        .chain([duplicate, "{".into()])
    {
        let mut ui = integrated(Host::Mac);
        assert!(send(&mut ui, &combined(1)));
        let ids = ["Address bar", "Regular", "New Document", "Find Next"]
            .map(|label| node(&ui, label).id);
        let back = back_button(&ui);
        assert!(!deliver(&mut ui, &raw));
        assert_eq!(event(&mut ui, back, 0, ""), 0);
        if raw != "{" {
            assert!(!send(&mut ui, &clear(2)));
        }
        for id in ids {
            assert_eq!(event(&mut ui, id, 0, ""), 0);
        }
        assert!(drain(&mut ui).is_empty());
        assert!(ui
            .inspect()
            .iter()
            .all(|n| n.label.is_empty() && n.text.is_empty()));
        assert!(send(&mut ui, &clear(3)));
    }
}

fn page_updates(ui: &mut Ui, id: u32) -> (Vec<u64>, Vec<bool>) {
    let mut batch = Commands::default();
    let mut keys = Vec::new();
    let mut visibility = Vec::new();
    // SAFETY: inspect command storage only during this synchronous UI borrow.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut batch), 1);
        for index in 0..batch.len {
            let cmd = &*batch.data.add(index);
            if cmd.id != id {
                continue;
            }
            match cmd.op {
                0 | 8 => {
                    let ext = cmd.native_extension;
                    assert_eq!(ext.version, 1);
                    assert_eq!(ext.name.len, b"space.aven.page".len());
                    assert_eq!(
                        std::slice::from_raw_parts(ext.name.data, ext.name.len),
                        b"space.aven.page"
                    );
                    assert_eq!(ext.properties.len, 8);
                    let bytes = std::slice::from_raw_parts(ext.properties.data, 8);
                    keys.push(u64::from_le_bytes(bytes.try_into().unwrap()));
                }
                13 => panic!("unexpected page focus"),
                36 => visibility.push(cmd.checked != 0),
                _ => {}
            }
        }
    }
    (keys, visibility)
}

fn layout(ui: &mut Ui, width: f32, height: f32) -> Vec<eidos::Frame> {
    let mut frames = eidos::Frames::default();
    // SAFETY: copy geometry before any subsequent mutation of this owned UI.
    unsafe {
        assert_eq!(
            eidos::eidos_ui_layout(ui, width, height, None, std::ptr::null_mut(), &mut frames),
            1
        );
        (0..frames.len)
            .map(|index| *frames.data.add(index))
            .collect()
    }
}

fn page_size(ui: &mut Ui, id: u32, width: f32, height: f32) -> (f32, f32) {
    let page = layout(ui, width, height)
        .into_iter()
        .find(|f| f.id == id)
        .expect("missing page geometry");
    (page.width, page.height)
}

fn page_frame(n: u64, key: u64) -> Value {
    let mut frame = combined(n);
    frame["content"]["find"] = Value::Null;
    frame["content"]["commands"] = Value::Null;
    frame["content"]["toolbar"]["page"] = json!(key);
    frame
}

#[test]
fn page_slot_retains_identity_and_tracks_accepted_navigation_only() {
    for host in [Host::Mac, Host::Windows] {
        let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
        aven_desktop_view::mount_window_with_page(&mut ui, WINDOW.into(), host).unwrap();
        let slot = |ui: &Ui| {
            let nodes = ui.inspect();
            let mut slots = nodes.iter().filter(|n| n.kind == 9);
            let page = slots.next().unwrap();
            assert_eq!(page.label, "");
            assert!(slots.next().is_none());
            page.id
        };
        let id = slot(&ui);
        assert_eq!(page_updates(&mut ui, id), (vec![0], vec![false]));
        assert!(send(&mut ui, &page_frame(1, 7)));
        assert_eq!(page_updates(&mut ui, id), (vec![7], vec![true]));
        let small = page_size(&mut ui, id, 720., 500.);
        let large = page_size(&mut ui, id, 1200., 800.);
        assert!(
            small.0 > 0. && small.1 > 0. && large.0 > small.0 && large.1 > small.1,
            "{small:?} {large:?}"
        );
        assert!(send(&mut ui, &page_frame(2, 7)));
        assert_eq!(page_updates(&mut ui, id), (vec![], vec![]));
        assert!(send(&mut ui, &page_frame(3, 0x0102030405060708)));
        assert_eq!(
            page_updates(&mut ui, id),
            (vec![0x0102030405060708], vec![])
        );
        let mut address = page_frame(4, 0x0102030405060709);
        address["content"]["toolbar"]["navigation"] = Value::Null;
        assert!(send(&mut ui, &address));
        assert_eq!(page_updates(&mut ui, id), (vec![0], vec![false]));
        assert!(send(&mut ui, &page_frame(5, 0x010203040506070a)));
        assert_eq!(
            page_updates(&mut ui, id),
            (vec![0x010203040506070a], vec![true])
        );
        assert_eq!(slot(&ui), id);
        assert!(send(&mut ui, &clear(6)));
        assert_eq!(page_updates(&mut ui, id), (vec![0], vec![false]));
        assert_eq!(slot(&ui), id);
    }
}

#[test]
fn page_slot_rejects_input_and_revokes_only_on_current_or_unidentifiable_failure() {
    for host in [Host::Mac, Host::Windows] {
        for malformed in [false, true] {
            let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
            aven_desktop_view::mount_window_with_page(&mut ui, WINDOW.into(), host).unwrap();
            let id = ui.inspect().into_iter().find(|n| n.kind == 9).unwrap().id;
            page_updates(&mut ui, id);
            assert!(send(&mut ui, &combined(1)));
            assert_eq!(page_updates(&mut ui, id), (vec![7], vec![true]));
            // SAFETY: payload and UI remain live during synchronous dispatch.
            unsafe {
                assert_eq!(
                    eidos::eidos_ui_extension_event(&mut ui, id, bytes("ignored")),
                    0
                );
            }
            assert!(drain(&mut ui).is_empty());
            assert!(!send(&mut ui, &clear(1)));
            let mut foreign = clear(2);
            foreign["window"] = json!(OTHER);
            assert!(!send(&mut ui, &foreign));
            assert_eq!(page_updates(&mut ui, id), (vec![], vec![]));
            if malformed {
                assert!(!deliver(&mut ui, "{"));
            } else {
                // The toolbar accepts a new page, but the editor still belongs to the old one.
                let mut next = combined(2);
                next["content"]["toolbar"]["page"] = json!(8);
                assert!(!send(&mut ui, &next));
            }
            assert_eq!(page_updates(&mut ui, id), (vec![0], vec![false]));
            assert!(send(&mut ui, &clear(3)));
            assert_eq!(page_updates(&mut ui, id), (vec![], vec![]));
        }
    }
}

#[test]
fn page_replacement_or_interruption_cancels_queued_focus_before_rebinding() {
    let mut moved = page_frame(3, 7);
    moved["content"]["space"] = json!(OTHER);
    moved["content"]["sidebar"]["space"] = json!(OTHER);
    let mut editing = page_frame(3, 7);
    editing["content"]["find"] = combined(1)["content"]["find"].take();
    let mut selecting = page_frame(3, 7);
    selecting["content"]["commands"] = combined(3)["content"]["commands"].take();
    selecting["content"]["commands"]["opening"] = json!(3);
    for next in [moved, editing, selecting, page_frame(3, 8), clear(3)] {
        for host in [Host::Mac, Host::Windows] {
            let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
            aven_desktop_view::mount_window_with_page(&mut ui, WINDOW.into(), host).unwrap();
            let id = ui.inspect().into_iter().find(|n| n.kind == 9).unwrap().id;
            assert!(send(&mut ui, &page_frame(1, 7)));
            page_updates(&mut ui, id);
            let mut request = page_frame(2, 7);
            request["content"]["focus_page"] = json!(7);
            assert!(send(&mut ui, &request));
            assert!(send(&mut ui, &next));
            assert_canceled_focus(&mut ui, id);
        }
    }
}

fn assert_canceled_focus(ui: &mut Ui, id: u32) {
    let mut commands = Commands::default();
    let mut steps = Vec::new();
    // SAFETY: copy opcodes while this root still owns the command batch.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        for index in 0..commands.len {
            let cmd = &*commands.data.add(index);
            if cmd.id == id && matches!(cmd.op, 13 | 65 | 8) {
                steps.push(cmd.op);
            }
        }
    }
    assert_eq!(&steps[..2], &[13, 65]);
    assert!(steps[2..].iter().all(|op| *op == 8));
}

#[test]
fn explicit_focus_is_a_single_request_for_a_retained_visible_page() {
    let request = |n, key, focus: Value| {
        let mut frame = page_frame(n, key);
        frame["content"]["focus_page"] = focus;
        frame
    };
    for host in [Host::Mac, Host::Windows] {
        let mut legacy = integrated(host);
        assert!(send(&mut legacy, &page_frame(1, 7)));
        assert!(!send(&mut legacy, &request(2, 7, json!(7))));
        let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
        aven_desktop_view::mount_window_with_page(&mut ui, WINDOW.into(), host).unwrap();
        let id = ui.inspect().into_iter().find(|n| n.kind == 9).unwrap().id;
        page_updates(&mut ui, id);
        assert!(send(&mut ui, &page_frame(1, 7)));
        page_updates(&mut ui, id);
        assert!(send(&mut ui, &request(2, 7, json!(7))));
        let mut commands = Commands::default();
        let mut targets = Vec::new();
        // SAFETY: copy scalar command fields before making another call on this UI.
        unsafe {
            assert_eq!(eidos_ui_updates(&mut ui, &mut commands), 1);
            for index in 0..commands.len {
                let cmd = &*commands.data.add(index);
                if cmd.op == 13 {
                    targets.push(cmd.id);
                }
            }
        }
        assert_eq!(targets, [id]);
        assert!(send(&mut ui, &page_frame(3, 7)));
        page_updates(&mut ui, id);
        assert!(send(&mut ui, &clear(4)));
        assert!(!send(&mut ui, &request(5, 7, json!(7))));
        page_updates(&mut ui, id);
        let mut moved = request(2, 7, json!(7));
        moved["content"]["space"] = json!(OTHER);
        moved["content"]["sidebar"]["space"] = json!(OTHER);
        let mut editing = request(2, 7, json!(7));
        editing["content"]["find"] = combined(1)["content"]["find"].take();
        let mut selecting = request(2, 7, json!(7));
        selecting["content"]["commands"] = combined(2)["content"]["commands"].take();
        selecting["content"]["commands"]["opening"] = json!(2);
        for bad in [
            moved,
            editing,
            selecting,
            request(1, 7, json!(7)),
            request(2, 8, json!(7)),
            request(2, 8, json!(8)),
            request(2, 7, json!(9)),
            request(2, 7, json!(0)),
            request(2, 7, Value::Null),
        ] {
            // The delivery must be valid in every respect except the focus request.
            if bad["revision"] == 2 {
                let mut ordinary = bad.clone();
                ordinary["content"]
                    .as_object_mut()
                    .unwrap()
                    .remove("focus_page");
                let mut peer = Ui::new("Window", "space.aven.synthetic", 900., 700.);
                aven_desktop_view::mount_window_with_page(&mut peer, WINDOW.into(), host).unwrap();
                assert!(send(&mut peer, &page_frame(1, 7)));
                assert!(send(&mut peer, &ordinary));
            }
            let mut root = Ui::new("Window", "space.aven.synthetic", 900., 700.);
            aven_desktop_view::mount_window_with_page(&mut root, WINDOW.into(), host).unwrap();
            let slot = root.inspect().into_iter().find(|n| n.kind == 9).unwrap().id;
            if bad["revision"] != 1 {
                assert!(send(&mut root, &page_frame(1, 7)));
            }
            assert!(!send(&mut root, &bad));
            page_updates(&mut root, slot);
        }
    }
}

#[path = "support/overlays.rs"]
mod overlays;

#[path = "support/editor.rs"]
mod editor;

fn heading() -> Value {
    json!({"name":"Research","icon":"\u{F042}","collapsed":false})
}

#[test]
fn toolbar_and_page_hosts_route_the_current_disclosure_through_sidebar() {
    for host in [Host::Mac, Host::Windows] {
        for page in [false, true] {
            let mut ui = if page {
                let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
                aven_desktop_view::mount_window_with_page(&mut ui, WINDOW.into(), host).unwrap();
                ui
            } else {
                integrated(host)
            };
            let mut first = page_frame(1, 7);
            first["content"]["heading"] = heading();
            assert!(send(&mut ui, &first));
            assert!(drain(&mut ui).is_empty());
            let frames = layout(&mut ui, 900., 700.);
            let [tile, title, pin] = ["Essential Mail", "Research", "Pinned"].map(|label| {
                let id = node(&ui, label).id;
                frames.iter().find(|f| f.id == id).unwrap()
            });
            assert!(tile.height > 0. && tile.y + tile.height <= title.y);
            assert!(title.height > 0. && title.y + title.height <= pin.y);
            let id = node(&ui, "Research").id;
            assert!(!send(&mut ui, &clear(1)));
            assert_eq!(event(&mut ui, id, 0, ""), 1);
            event(&mut ui, id, 0, "");
            assert_eq!(
                drain(&mut ui),
                [json!({"version":1,"window":WINDOW,"space":SPACE,
                "revision":1,"kind":"sidebar","payload":format!("1|{WINDOW}|{SPACE}|{TOKEN}|pins|0")})]
            );

            let mut next = page_frame(2, 7);
            next["content"]["heading"] = heading();
            next["content"]["sidebar_token"] = json!(OTHER);
            next["content"]["heading"]["collapsed"] = json!(true);
            next["content"]["sidebar"]["pinsCollapsed"] = json!(true);
            assert!(send(&mut ui, &next));
            let live = node(&ui, "Research").id;
            assert!(!send(&mut ui, &first));
            assert_eq!(event(&mut ui, live, 0, ""), 1);
            assert_eq!(
                drain(&mut ui),
                [json!({"version":1,"window":WINDOW,"space":SPACE,
                "revision":2,"kind":"sidebar","payload":format!("1|{WINDOW}|{SPACE}|{OTHER}|pins|1")})]
            );
            assert!(send(&mut ui, &clear(3)));
            assert!(!ui.inspect().iter().any(|n| n.label == "Research"));
            assert_eq!(event(&mut ui, live, 0, ""), 0);
            assert!(drain(&mut ui).is_empty());
        }
    }
}

#[test]
fn omission_retires_only_the_heading_and_requires_a_trusted_placement() {
    let mut legacy = mount(WINDOW);
    let mut unsupported = frame(WINDOW, 1);
    unsupported["content"]["heading"] = heading();
    assert!(!send(&mut legacy, &unsupported));
    let mut ui = integrated(Host::Mac);
    let mut first = combined(1);
    first["content"]["heading"] = heading();
    assert!(send(&mut ui, &first));
    let old = node(&ui, "Research").id;
    let row = node(&ui, "Regular").id;
    assert!(send(&mut ui, &combined(2)));
    assert_eq!(event(&mut ui, old, 0, ""), 0);
    assert_eq!(event(&mut ui, row, 0, ""), 1);
    assert_eq!(drain(&mut ui).len(), 1);
}

#[test]
fn invalid_heading_retires_the_entire_current_frame() {
    let invalid = [
        json!(null),
        json!(["Research", "\u{F042}", false]),
        json!({}),
        json!({"name":"Research","icon":"\u{F042}","collapsed":false,"platform":"Mac"}),
        json!({"name":"Research","icon":"\u{F042}","collapsed":true}),
        json!({"name":"Research","icon":"\u{F042}","collapsed":0}),
        json!({"name":"  ","icon":"\u{F042}","collapsed":false}),
        json!({"name":"Bad\nName","icon":"\u{F042}","collapsed":false}),
    ];
    let icons = ["", "x", "\u{F900}", "\u{F042}\u{F043}"]
        .map(|icon| json!({"name":"Research","icon":icon,"collapsed":false}));
    for bad in invalid.into_iter().chain(icons) {
        let mut ui = integrated(Host::Windows);
        let mut first = combined(1);
        first["content"]["heading"] = heading();
        assert!(send(&mut ui, &first));
        let ids = [
            "Research",
            "Regular",
            "New Document",
            "Find Next",
            "example.test",
        ]
        .map(|label| node(&ui, label).id);
        let mut next = combined(2);
        next["content"]["heading"] = bad;
        assert!(!send(&mut ui, &next));
        for id in ids {
            assert_eq!(event(&mut ui, id, 0, ""), 0);
        }
        assert!(drain(&mut ui).is_empty());
        assert!(!send(&mut ui, &combined(2)));
    }
}

#[path = "../../sidebar-view/tests/support/tab_menu.rs"]
mod tab_menu;

fn menu_frame(revision: u64) -> Value {
    let mut frame = page_frame(revision, 7);
    let content = &mut frame["content"];
    let presentation = format!("AAAAAAAA-BBBB-CCCC-DDDD-0000000001{revision:02}");
    let session = format!("AAAAAAAA-BBBB-CCCC-DDDD-0000000002{revision:02}");
    content["heading"] = heading();
    content["sidebar_token"] = json!(presentation);
    content["tab_menu"] = json!({
        "version":1, "session":session, "revision":1, "window":WINDOW,
        "space":SPACE, "presentation":presentation, "tab":"AAAAAAAA-BBBB-CCCC-DDDD-000000000007",
        "duplicate":true, "newWindow":"enabled"
    });
    frame
}

#[test]
fn tab_actions_use_current_root_scope_and_existing_menu_payloads() {
    for host in [Host::Mac, Host::Windows] {
        for page in [true, false] {
            let mut ui = if page {
                let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
                aven_desktop_view::mount_window_with_page(&mut ui, WINDOW.into(), host).unwrap();
                ui
            } else {
                integrated(host)
            };
            let first = menu_frame(1);
            assert!(send(&mut ui, &first));
            let target = node(&ui, "Regular").id;
            let stale = tab_menu::open(&mut ui, target);
            let mut second = menu_frame(2);
            second["content"]["tab_menu"]["moveTo"] = json!({
                "version":1,"revision":1,"session":OPEN,"current":0,
                "spaces":[{"name":"Research","enabled":false},{"name":"Work","enabled":true}]
            });
            assert!(send(&mut ui, &second));
            assert_eq!(target, node(&ui, "Regular").id);
            assert!(!send(&mut ui, &first));
            let current = tab_menu::open(&mut ui, target);
            tab_menu::invoke(&mut ui, &stale, 1);
            tab_menu::invoke(&mut ui, &current, 4);
            tab_menu::invoke(&mut ui, &current, 2);
            assert_eq!(
                drain(&mut ui),
                [json!({
                    "version":1,"window":WINDOW,"space":SPACE,"revision":2,
                    "kind":"tabMenu","payload":format!("1|{OPEN}|1|move|1")
                })]
            );
            let back = back_button(&ui);
            let disclosure = node(&ui, "Research").id;
            assert_eq!(event(&mut ui, back, 0, ""), 1);
            assert_eq!(event(&mut ui, disclosure, 0, ""), 1);
            let events = drain(&mut ui);
            assert_eq!(events.len(), 2);
            assert_eq!(events[0]["kind"], "toolbar");
            assert_eq!(events[1]["kind"], "sidebar");
            let third = menu_frame(3);
            assert!(send(&mut ui, &third));
            let target = node(&ui, "Regular").id;
            let menu = tab_menu::open(&mut ui, target);
            tab_menu::invoke(&mut ui, &menu, 1);
            let session = third["content"]["tab_menu"]["session"].as_str().unwrap();
            assert_eq!(
                drain(&mut ui),
                [json!({
                    "version":1,"window":WINDOW,"space":SPACE,"revision":3,
                    "kind":"tabMenu","payload":format!("1|{session}|1|duplicate")
                })]
            );
        }
    }
}

#[test]
fn tab_menu_requires_current_toolbar_heading_and_unobstructed_rows() {
    let mut legacy = mount(WINDOW);
    let mut unsupported = menu_frame(1);
    unsupported["content"]
        .as_object_mut()
        .unwrap()
        .remove("toolbar");
    assert!(!send(&mut legacy, &unsupported));
    for field in [
        "heading",
        "toolbar",
        "tab_menu",
        "presentation",
        "collapsed",
        "commands",
        "empty",
        "focus_page",
    ] {
        let mut ui = integrated(Host::Mac);
        assert!(send(&mut ui, &menu_frame(1)));
        let target = node(&ui, "Regular").id;
        let pending = tab_menu::open(&mut ui, target);
        let mut next = menu_frame(2);
        let content = &mut next["content"];
        match field {
            "heading" | "toolbar" => {
                content.as_object_mut().unwrap().remove(field);
            }
            "tab_menu" => content[field] = Value::Null,
            "presentation" => content["tab_menu"][field] = json!(TOKEN),
            "collapsed" => content["heading"][field] = json!(true),
            "commands" => {
                content[field] = combined(2)["content"][field].clone();
                content[field]["opening"] = json!(2);
            }
            "empty" => content[field] = json!({"title":"Search","width":500}),
            "focus_page" => content[field] = json!(7),
            _ => unreachable!(),
        }
        assert!(!send(&mut ui, &next), "{field}");
        tab_menu::invoke(&mut ui, &pending, 1);
        assert!(drain(&mut ui).is_empty());
        assert!(!ui
            .inspect()
            .iter()
            .any(|n| matches!(n.label.as_str(), "Research" | "Regular" | "Address bar")));
    }
}

#[test]
fn menu_omission_and_revocation_leave_no_secondary_route() {
    let mut ui = integrated(Host::Windows);
    assert!(send(&mut ui, &menu_frame(1)));
    let target = node(&ui, "Regular").id;
    let pending = tab_menu::open(&mut ui, target);
    let mut next = page_frame(2, 7);
    next["content"]["heading"] = heading();
    assert!(send(&mut ui, &next));
    tab_menu::invoke(&mut ui, &pending, 2);
    let row = node(&ui, "Regular").id;
    assert_eq!(event(&mut ui, row, 0, ""), 1);
    let events = drain(&mut ui);
    assert_eq!(events.len(), 1);
    assert_eq!(events[0]["kind"], "sidebar");
    assert_eq!(events[0]["revision"], 2);
    assert!(send(&mut ui, &menu_frame(3)));
    let target = node(&ui, "Regular").id;
    let pending = tab_menu::open(&mut ui, target);
    assert!(send(&mut ui, &clear(4)));
    tab_menu::invoke(&mut ui, &pending, 1);
    assert!(drain(&mut ui).is_empty());
}

#[test]
fn sibling_actions_retire_pending_choices_without_changing_their_own_route() {
    for (label, kind) in [
        ("Address bar", "toolbar"),
        ("Research", "sidebar"),
        ("Find Next", "find"),
    ] {
        let mut ui = integrated(Host::Mac);
        let mut frame = menu_frame(1);
        frame["content"]["find"] = combined(1)["content"]["find"].clone();
        assert!(send(&mut ui, &frame));
        let row = node(&ui, "Regular").id;
        let pending = tab_menu::open(&mut ui, row);
        let sibling = node(&ui, label).id;
        eidos::batch(|| {
            assert_eq!(event(&mut ui, sibling, 0, ""), 1);
            tab_menu::invoke(&mut ui, &pending, 1);
        });
        let events = drain(&mut ui);
        assert_eq!(events.len(), 1);
        assert_eq!(events[0]["kind"], kind);
    }
}

#[path = "support/rename.rs"]
mod rename;

#[path = "support/tab_icon.rs"]
mod tab_icon;

#[path = "support/decoration_updates.rs"]
mod decoration_updates;
#[path = "support/decorations.rs"]
mod decorations;

#[path = "support/folder_menu.rs"]
mod folder_menu;

#[path = "support/artwork.rs"]
mod artwork;

#[path = "support/page_loading.rs"]
mod page_loading;

#[path = "support/footer.rs"]
mod footer;

#[path = "support/sidebar_scroll.rs"]
mod sidebar_scroll;

#[path = "support/archive.rs"]
mod archive;

#[path = "support/downloads.rs"]
mod downloads;
