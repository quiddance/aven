use super::*;

const HEADER: &str = "Folder Работа › 東京, Collapsed";

fn folder(style: &str, n: usize) -> Value {
    json!({"version":1,"session":id(100+n),"revision":1,"window":id(0),"space":id(1),
        "presentation":id(200+n),"folder":id(5),"style":style,"create":true,
        "top":true,"destinations":["Same","Same"]})
}

fn show(view: &SidebarView, n: usize, menu: &Value) -> bool {
    view.apply_with_folder_menu(
        &id(0),
        &id(1),
        Some((&id(200 + n), DATA, menu.to_string().as_bytes())),
    )
}

#[test]
fn folder_commands_follow_native_order_and_address_duplicate_destinations_by_index() {
    for style in ["mac", "windows"] {
        let mut actions = ["rename", "icon", "new", "top", "move|0", "move|1", "remove"];
        if style == "windows" {
            actions[..3].rotate_right(1);
        }
        for (i, command) in actions.into_iter().enumerate() {
            let (mut ui, view, events) = mount();
            assert!(show(&view, 1, &folder(style, 1)));
            let mut tree = vec![
                (0, 1, 0, 1, "Rename…"),
                (0, 2, 0, 1, "Change Icon…"),
                (0, 3, 0, 1, "New Subfolder"),
            ];
            if style == "windows" {
                tree = vec![
                    (0, 1, 0, 1, "New Subfolder"),
                    (0, 2, 0, 1, "Rename…"),
                    (0, 3, 0, 1, "Change Icon…"),
                ];
            }
            tree.extend([(2, 0, 0, 1, "Move Folder to"), (0, 4, 1, 1, "Top Level")]);
            if style == "mac" {
                tree.push((1, 0, 1, 0, ""));
            }
            tree.extend([
                (0, 5, 1, 1, "Same"),
                (0, 6, 1, 1, "Same"),
                (1, 0, 0, 0, ""),
                (0, 7, 0, 1, "Remove Folder, Move Contents Up"),
            ]);
            menu_model::assert_tree(&mut ui, &tree);
            let header = node(&ui, HEADER);
            let opened = open(&mut ui, header);
            invoke(&mut ui, &opened, 1 + i as u32);
            invoke(&mut ui, &opened, 7);
            assert_eq!(
                events.take(),
                [format!("1|{}|1|{command}", id(101)).into_bytes()]
            );
            assert!(!show(&view, 1, &folder(style, 1)));
        }
    }
}

#[test]
fn top_only_and_unavailable_creation_keep_host_specific_visibility() {
    for style in ["mac", "windows"] {
        let (mut ui, view, events) = mount();
        let mut menu = folder(style, 1);
        menu["create"] = json!(false);
        menu["destinations"] = json!([]);
        assert!(show(&view, 1, &menu));
        let mut tree = vec![(0, 1, 0, 1, "Rename…"), (0, 2, 0, 1, "Change Icon…")];
        let top = if style == "mac" {
            tree.push((0, 3, 0, 0, "New Subfolder"));
            4
        } else {
            3
        };
        tree.extend([
            (2, 0, 0, 1, "Move Folder to"),
            (0, top, 1, 1, "Top Level"),
            (1, 0, 0, 0, ""),
            (0, top + 1, 0, 1, "Remove Folder, Move Contents Up"),
        ]);
        menu_model::assert_tree(&mut ui, &tree);
        let header = node(&ui, HEADER);
        let opened = open(&mut ui, header);
        invoke(&mut ui, &opened, 3);
        if style == "mac" {
            assert!(events.borrow().is_empty());
        } else {
            assert_eq!(events.take(), [format!("1|{}|1|top", id(101)).into_bytes()]);
        }
    }
}

#[test]
fn replaced_folder_menu_and_competing_activation_cannot_dispatch() {
    let (mut ui, view, events) = mount();
    assert!(show(&view, 1, &folder("mac", 1)));
    let header = node(&ui, HEADER);
    let stale = open(&mut ui, header);
    batch(|| {
        assert!(show(&view, 2, &folder("mac", 2)));
        invoke(&mut ui, &stale, 7);
    });
    assert_eq!(header, node(&ui, HEADER));
    assert!(events.borrow().is_empty());
    let current = open(&mut ui, header);
    batch(|| {
        click(&mut ui, header);
        invoke(&mut ui, &current, 7);
    });
    assert_eq!(
        events.take(),
        [format!("1|{}|{}|{}|folder|{}", id(0), id(1), id(202), id(5)).into_bytes()]
    );
    let mut tab = frame(3);
    tab["session"] = json!(id(102));
    assert!(!apply(&view, 3, &tab));
    assert!(apply(&view, 3, &frame(3)));
    let mut reused = folder("windows", 4);
    reused["session"] = json!(id(103));
    assert!(!show(&view, 4, &reused));
}

#[test]
fn malformed_live_and_oversized_folder_menus_fail_closed() {
    let (mut ui, view, events) = mount();
    for (field, value) in [
        ("version", json!(0)),
        ("revision", json!(2)),
        ("session", json!(id(5))),
        ("window", json!(id(99))),
        ("space", json!(id(99))),
        ("folder", json!(id(7))),
        ("presentation", json!(id(99))),
        ("style", json!("Mac")),
        ("top", json!(false)),
        ("create", Value::Null),
        ("extra", json!(false)),
        ("destinations", json!([" "])),
        ("destinations", json!(["x\u{2028}y"])),
        ("destinations", json!(["é".repeat(129)])),
        ("destinations", json!(vec!["x"; 249])),
        ("destinations", json!(vec!["x".repeat(256); 245])),
    ] {
        let mut bad = folder("mac", 1);
        bad[field] = value;
        assert!(!show(&view, 1, &bad), "{field}");
    }
    let mut empty = folder("mac", 1);
    empty["folder"] = json!(id(4));
    empty["top"] = json!(false);
    empty["destinations"] = json!([]);
    assert!(!show(&view, 1, &empty));
    assert!(show(&view, 1, &folder("mac", 1)));
    let header = node(&ui, HEADER);
    let stale = open(&mut ui, header);
    let mut data: Value = serde_json::from_slice(DATA).unwrap();
    let target = &mut data["rows"][3]["folder"];
    target.as_object_mut().unwrap().remove("plain");
    target["live"] = json!(true);
    assert!(!view.apply_with_folder_menu(
        &id(0),
        &id(1),
        Some((
            &id(202),
            data.to_string().as_bytes(),
            folder("mac", 2).to_string().as_bytes()
        ))
    ));
    invoke(&mut ui, &stale, 7);
    assert!(events.borrow().is_empty());
    assert!(!ui.inspect().iter().any(|n| n.label == HEADER));
}

#[test]
fn windows_without_destinations_keeps_separator_and_removal() {
    let (mut ui, view, events) = mount();
    let mut menu = folder("windows", 1);
    menu["folder"] = json!(id(4));
    menu["top"] = json!(false);
    menu["destinations"] = json!([]);
    assert!(show(&view, 1, &menu));
    menu_model::assert_tree(
        &mut ui,
        &[
            (0, 1, 0, 1, "New Subfolder"),
            (0, 2, 0, 1, "Rename…"),
            (0, 3, 0, 1, "Change Icon…"),
            (1, 0, 0, 0, ""),
            (0, 4, 0, 1, "Remove Folder, Move Contents Up"),
        ],
    );
    let header = node(&ui, "Folder Работа, Collapsed");
    let opened = open(&mut ui, header);
    invoke(&mut ui, &opened, 4);
    assert_eq!(
        events.take(),
        [format!("1|{}|1|remove", id(101)).into_bytes()]
    );
}

// Guard the platform on either delivery order.
#[test]
fn folder_menu_and_decorations_must_share_one_platform() {
    use aven_sidebar_view::footer::Platform;
    let frame = json!({"version":1,"window":id(0),"space":id(1),"presentation":id(201),
        "revision":1,"style":"mac","counts":[]})
    .to_string();
    let (_ui, view, _) = mount();
    assert!(view.apply(&id(0), &id(1), Some((&id(201), DATA))));
    assert!(view.apply_counts(Platform::Mac, &id(201), 1, Some(frame.as_bytes())));
    assert!(!show(&view, 1, &folder("windows", 1)));

    let (_ui, view, _) = mount();
    assert!(show(&view, 1, &folder("windows", 1)));
    assert!(!view.apply_counts(Platform::Mac, &id(201), 1, Some(frame.as_bytes())));
    assert!(show(&view, 2, &folder("mac", 2)));
}
