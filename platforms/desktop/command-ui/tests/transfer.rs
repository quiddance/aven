use aven_command_ui::CommandRows;
use serde_json::{json, Value};

const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";

fn frames() -> Vec<Value> {
    serde_json::from_str(include_str!("fixtures/command-v1.json")).unwrap()
}

#[test]
fn shared_sequence_includes_disabled_selection_and_denial() {
    let data = frames();
    let mut model = CommandRows::new(SESSION).unwrap();
    assert!(model.replace(1, Some(&serde_json::to_vec(&data[0]).unwrap())));
    let rows = model.rows().unwrap();
    assert_eq!(rows.list.len(), 1);
    assert!(rows.list[0].selected && rows.list[0].enabled);
    assert_eq!(rows.frequent.len(), 1);
    assert_eq!(rows.frequent[0].title, "東京");
    assert_eq!(rows.frequent[0].detail, "https://example.test/news");
    assert!(!rows.frequent[0].selected);
    assert!(model.replace(2, Some(&serde_json::to_vec(&data[1]).unwrap())));
    let rows = model.rows().unwrap();
    assert!(rows.frequent.is_empty());
    assert!(rows.list[0].selected && !rows.list[0].enabled);
    assert!(data[2].is_null());
    assert!(!model.replace(3, None));
    assert!(model.rows().is_none());
    assert!(!model.replace(2, Some(&serde_json::to_vec(&data[1]).unwrap())));
    assert!(model.rows().is_none());
}

#[test]
fn invalid_or_stale_payloads_clear_and_consume_the_revision() {
    let data = frames();
    let first = serde_json::to_vec(&data[0]).unwrap();
    let second = serde_json::to_vec(&data[1]).unwrap();
    let invalid: &[fn(&mut Value)] = &[
        |v| v["version"] = json!(2),
        |v| v["session"] = json!("AAAAAAAA-BBBB-CCCC-DDDD-000000000002"),
        |v| v["revision"] = json!(1),
        |v| v["list"][0]["handle"] = json!(0),
        |v| v["list"][0]["selected"] = json!(false),
        |v| {
            let mut duplicate = v["list"][0].clone();
            duplicate["handle"] = json!(4);
            v["list"].as_array_mut().unwrap().push(duplicate);
        },
        |v| v["list"][0]["hint"] = json!("bad\0hint"),
        |v| v["list"][0]["target"] = json!("hidden"),
        |v| v["url"] = json!("https://private.test/"),
        |v| v["frequent"] = v["list"].clone(),
        |v| {
            v["frequent"] = v["list"].clone();
            v["frequent"][0]["selected"] = json!(false);
        },
        |v| {
            v["frequent"] = v["list"].clone();
            v["frequent"][0]["handle"] = json!(4);
        },
    ];
    for mutate in invalid {
        let mut model = CommandRows::new(SESSION).unwrap();
        assert!(model.replace(1, Some(&first)));
        let mut bad = data[1].clone();
        mutate(&mut bad);
        assert!(!model.replace(2, Some(&serde_json::to_vec(&bad).unwrap())));
        assert!(model.rows().is_none());
        assert!(!model.replace(2, Some(&second)));
    }
}

#[test]
fn an_empty_list_is_distinct_from_a_missing_frame() {
    let mut model = CommandRows::new(SESSION).unwrap();
    let mut frame = frames().remove(0);
    frame["list"] = json!([]);
    assert!(model.replace(1, Some(&serde_json::to_vec(&frame).unwrap())));
    let rows = model.rows().unwrap();
    assert!(rows.list.is_empty());
    assert_eq!(rows.frequent.len(), 1);
    assert!(!rows.frequent[0].selected);
    assert!(!model.replace(2, Some(b"{")));
    assert!(model.rows().is_none());
}

#[test]
fn status_must_describe_the_list_and_use_only_the_matching_fields() {
    for status in [
        Value::Null,
        json!([false, "start"]),
        json!({"empty":"start"}),
        json!({"historyUnavailable":true}),
        json!({"historyUnavailable":false}),
        json!({"historyUnavailable":false,"empty":null}),
        json!({"historyUnavailable":false,"empty":"start","split":"full"}),
        json!({"historyUnavailable":false,"empty":"other"}),
        json!({"historyUnavailable":true,"empty":"query"}),
        json!({"historyUnavailable":true,"empty":"commands"}),
        json!({"historyUnavailable":true,"empty":"provider","provider":"Docs"}),
        json!({"historyUnavailable":false,"empty":"start","extra":true}),
        json!({"historyUnavailable":false,"empty":"commands","provider":"Name"}),
        json!({"historyUnavailable":false,"empty":"provider"}),
        json!({"historyUnavailable":false,"empty":"provider","provider":null}),
        json!({"historyUnavailable":false,"empty":"provider","provider":" "}),
        json!({"historyUnavailable":false,"empty":"provider","provider":"A\nB"}),
    ] {
        let mut model = CommandRows::new(SESSION).unwrap();
        let mut data = frames().remove(0);
        data["list"] = json!([]);
        data["status"] = status;
        assert!(!model.replace(1, Some(&serde_json::to_vec(&data).unwrap())));
        assert!(model.rows().is_none());
    }
    for status in [
        json!({"historyUnavailable":false}),
        json!({"historyUnavailable":true,"empty":"start"}),
        json!({"historyUnavailable":true,"provider":null}),
        json!({"historyUnavailable":true,"empty":null}),
        json!({"historyUnavailable":true,"split":null}),
        json!({"historyUnavailable":true,"split":"unknown"}),
    ] {
        let mut model = CommandRows::new(SESSION).unwrap();
        let mut data = frames().remove(0);
        data["status"] = status;
        assert!(!model.replace(1, Some(&serde_json::to_vec(&data).unwrap())));
    }
}

#[test]
fn split_guidance_requires_an_enabled_selected_result() {
    let mut model = CommandRows::new(SESSION).unwrap();
    let mut data = frames().remove(0);
    data["status"] = json!({"historyUnavailable":false,"split":"ready"});
    assert!(model.replace(1, Some(&serde_json::to_vec(&data).unwrap())));
    data["revision"] = json!(2);
    data["list"][0]["enabled"] = json!(false);
    assert!(!model.replace(2, Some(&serde_json::to_vec(&data).unwrap())));
    assert!(model.rows().is_none());
}
