use aven_sidebar_ui::{Key, Layout, Row, Sidebar};
use serde_json::{json, Value};

const W: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000000";
const S: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const DATA: &[u8] = include_bytes!("fixtures/sidebar-v1.json");

#[test]
fn shared_swift_fixture_preserves_order_depth_and_pane_selection() {
    let mut sidebar = Sidebar::default();
    assert!(sidebar.replace(W, S, Some(DATA)));
    let view = sidebar.snapshot().unwrap();
    assert!(!view.pins_collapsed);
    let [Row::Essential { .. }, Row::Pin { .. }, Row::Folder {
        id: root,
        plain: true,
        parent: None,
        ..
    }, Row::Folder {
        id: child,
        plain: true,
        parent: Some(parent),
        path,
        depth: 1,
        collapsed: true,
        ..
    }, Row::FolderPin {
        tab,
        folder,
        depth: 2,
    }, Row::Divider {}, Row::NewTab {}, Row::Regular { .. }, Row::Split {
        layout: Layout::SideBySide,
        panes,
        ..
    }] = &view.rows[..]
    else {
        panic!("unexpected row sequence");
    };
    assert!(root == parent && child == folder);
    assert_eq!(path, "Работа › 東京");
    assert_eq!(tab.title, "📂 \"Notes\"");
    assert!(tab.selected && !tab.active);
    assert_eq!(panes[0].title, "Left");
    assert!(panes[0].selected && !panes[0].active);
    assert_eq!(panes[1].title, "Right");
    assert!(panes[1].active && !panes[1].selected);
    assert!(view.rows[4].key() == Key::Tab(&tab.id));
    assert!(view.rows[8].tabs().len() == 2);
}

#[test]
fn lost_access_or_wrong_scope_clears_the_previous_snapshot() {
    let mut sidebar = Sidebar::default();
    for (window, space, bytes) in [
        (W, S, None),
        (S, S, Some(DATA)),
        (W, W, Some(DATA)),
        (W, S, Some(&b"{"[..])),
    ] {
        assert!(sidebar.replace(W, S, Some(DATA)));
        assert!(!sidebar.replace(window, space, bytes));
        assert!(sidebar.snapshot().is_none());
    }
}

#[test]
fn unsupported_or_ambiguous_input_does_not_keep_old_rows() {
    let mut sidebar = Sidebar::default();
    for (path, replacement) in [
        ("/version", json!(2)),
        ("/rows/2/folder/plain", json!(false)),
        ("/rows/2/folder/plain", json!(null)),
        ("/rows/2/folder/live", json!(true)),
        ("/rows/2/folder/name", json!("name\0tail")),
        ("/rows/3/folder/path", json!("path\0tail")),
        ("/rows/4/folderPin/tab/title", json!("tab\0tail")),
        ("/rows/8/split/panes/0/title", json!("pane\0tail")),
        ("/rows/7", json!({"divider": {}})),
        ("/rows/7/regular/tab/id", json!("invalid")),
        ("/rows/7/regular/tab/active", json!(true)),
        ("/rows/8/split/panes", json!([])),
        ("/rows/8/split/layout", json!("unknown")),
        (
            "/rows/8/split/panes/1/id",
            json!("AAAAAAAA-BBBB-CCCC-DDDD-000000000008"),
        ),
        ("/rows/0", json!({"unknown": {}})),
        ("/rows/1", json!({"pin": {"extra": 1}})),
    ] {
        let mut wire: Value = serde_json::from_slice(DATA).unwrap();
        *wire.pointer_mut(path).unwrap() = replacement;
        let bytes = serde_json::to_vec(&wire).unwrap();
        assert!(sidebar.replace(W, S, Some(DATA)));
        assert!(!sidebar.replace(W, S, Some(&bytes)), "{path}");
        assert!(sidebar.snapshot().is_none());
    }
}

#[test]
fn layout_names_and_pane_counts_match_swift() {
    let layouts: std::collections::BTreeMap<String, usize> =
        serde_json::from_str(include_str!("fixtures/layouts-v1.json")).unwrap();
    let mut sidebar = Sidebar::default();
    for (name, count) in layouts {
        let mut wire: Value = serde_json::from_slice(DATA).unwrap();
        let split = &mut wire["rows"][8]["split"];
        split["layout"] = json!(name);
        let panes = split["panes"].as_array_mut().unwrap();
        while panes.len() < count {
            let mut extra = panes[0].clone();
            extra["id"] = json!(format!(
                "AAAAAAAA-BBBB-CCCC-DDDD-00000000001{}",
                panes.len()
            ));
            panes.push(extra);
        }
        assert!(
            sidebar.replace(W, S, Some(&serde_json::to_vec(&wire).unwrap())),
            "{name}"
        );
        wire["rows"][8]["split"]["panes"]
            .as_array_mut()
            .unwrap()
            .pop();
        assert!(
            !sidebar.replace(W, S, Some(&serde_json::to_vec(&wire).unwrap())),
            "{name}"
        );
        assert!(sidebar.snapshot().is_none());
    }
}
