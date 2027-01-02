#[path = "../../settings-view/tests/support/menu_model.rs"]
mod menu_model;
#[path = "support/tab_menu.rs"]
mod tab_menu;

use aven_sidebar_view::SidebarView;
use eidos::{batch, eidos_ui_event, Bytes, Ui};
use menu_model::assert_menu;
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};
use tab_menu::{invoke, open};

const DATA: &[u8] = include_bytes!("../../sidebar-ui/tests/fixtures/sidebar-v1.json");
type Events = Rc<RefCell<Vec<Vec<u8>>>>;

fn id(n: usize) -> String {
    format!("AAAAAAAA-BBBB-CCCC-DDDD-{n:012}")
}

fn frame(n: usize) -> Value {
    json!({"version":1, "session":id(100+n), "revision":1, "window":id(0),
           "space":id(1), "presentation":id(200+n), "tab":id(7),
           "duplicate":true, "newWindow":"enabled"})
}

fn mount() -> (Ui, SidebarView, Events) {
    let mut ui = Ui::new("Sidebar", "space.aven.component", 320., 720.);
    let events = Events::default();
    let left = events.clone();
    let menu = events.clone();
    let view = SidebarView::mount_with_tab_menu(
        &mut ui,
        move |intent| left.borrow_mut().push(intent.wire()),
        move |event| menu.borrow_mut().push(event.to_vec()),
    );
    ui.on_snapshot(|_| Ok(()));
    (ui, view, events)
}

fn apply(view: &SidebarView, n: usize, menu: &Value) -> bool {
    view.apply_with_tab_menu(
        &id(0),
        &id(1),
        Some((&id(200 + n), DATA, menu.to_string().as_bytes())),
    )
}

fn node(ui: &Ui, label: &str) -> u32 {
    ui.inspect()
        .into_iter()
        .find(|n| n.label == label)
        .unwrap()
        .id
}

#[test]
fn changing_attachment_replaces_only_the_addressed_button() {
    let (mut ui, view, events) = mount();
    assert!(view.apply(&id(0), &id(1), Some((&id(40), DATA))));
    let plain = node(&ui, "Regular");
    let others = || {
        [
            "Essential Mail",
            "Pinned",
            "New Tab",
            "Split View, Right, Active",
        ]
    };
    let before = others().map(|label| node(&ui, label));
    assert!(apply(&view, 1, &frame(1)));
    let target = node(&ui, "Regular");
    assert_ne!(target, plain);
    assert_eq!(before, others().map(|label| node(&ui, label)));
    assert_menu(
        &mut ui,
        &[(1, 1, "Duplicate"), (2, 1, "Show in New Window")],
    );
    let old = open(&mut ui, target);
    assert!(apply(&view, 2, &frame(2)));
    assert_eq!(target, node(&ui, "Regular"));
    let current = open(&mut ui, target);
    invoke(&mut ui, &old, 2);
    assert!(events.borrow().is_empty());
    invoke(&mut ui, &current, 2);
    invoke(&mut ui, &current, 1);
    assert_eq!(
        *events.borrow(),
        [format!("1|{}|1|window", id(102)).into_bytes()]
    );
    assert_ne!(target, node(&ui, "Regular"));
    assert_eq!(before, others().map(|label| node(&ui, label)));
    assert!(!apply(&view, 2, &frame(2)));
}

fn click(ui: &mut Ui, target: u32) {
    // SAFETY: the test owns the live UI and sends a synchronous click.
    unsafe {
        assert_eq!(eidos_ui_event(ui, target, 0, Bytes::default(), 0), 1);
    }
}

#[test]
fn a_consumed_menu_revokes_an_already_queued_click_on_the_same_row() {
    for (action, command) in [(1, "duplicate"), (2, "window")] {
        let (mut ui, view, events) = mount();
        assert!(apply(&view, 1, &frame(1)));
        let target = node(&ui, "Regular");
        let menu = open(&mut ui, target);
        batch(|| {
            invoke(&mut ui, &menu, action);
            click(&mut ui, target);
        });
        assert_eq!(
            *events.borrow(),
            [format!("1|{}|1|{command}", id(101)).into_bytes()]
        );
        let fresh = node(&ui, "Regular");
        assert_ne!(fresh, target);
        click(&mut ui, fresh);
        assert_eq!(
            events.borrow()[1],
            format!("1|{}|{}|{}|tab|{}", id(0), id(1), id(201), id(7)).into_bytes()
        );
    }
}

#[test]
fn a_queued_choice_cannot_cross_refresh_click_or_retirement() {
    let (mut ui, view, events) = mount();
    assert!(apply(&view, 1, &frame(1)));
    let target = node(&ui, "Regular");
    let old = open(&mut ui, target);
    batch(|| {
        assert!(apply(&view, 2, &frame(2)));
        invoke(&mut ui, &old, 1);
    });
    assert!(events.borrow().is_empty());
    let current = open(&mut ui, target);
    batch(|| {
        click(&mut ui, target);
        invoke(&mut ui, &current, 2);
    });
    assert_eq!(
        *events.borrow(),
        [format!("1|{}|{}|{}|tab|{}", id(0), id(1), id(202), id(7)).into_bytes()]
    );
    events.borrow_mut().clear();
    assert!(apply(&view, 3, &frame(3)));
    let target = node(&ui, "Regular");
    let last = open(&mut ui, target);
    batch(|| {
        drop(view);
        invoke(&mut ui, &last, 1);
    });
    assert!(events.borrow().is_empty());
}

#[test]
fn hidden_and_disabled_window_actions_are_inert() {
    for state in ["hidden", "disabled"] {
        let (mut ui, view, events) = mount();
        let mut menu = frame(1);
        menu["newWindow"] = json!(state);
        assert!(apply(&view, 1, &menu));
        let mut entries = vec![(1, 1, "Duplicate")];
        if state == "disabled" {
            entries.push((2, 0, "Show in New Window"));
        }
        assert_menu(&mut ui, &entries);
        let target = node(&ui, "Regular");
        let first = open(&mut ui, target);
        invoke(&mut ui, &first, 2);
        assert!(events.borrow().is_empty());
        let next = open(&mut ui, target);
        invoke(&mut ui, &next, 1);
        assert_eq!(
            *events.borrow(),
            [format!("1|{}|1|duplicate", id(101)).into_bytes()]
        );
    }
}

#[test]
fn invalid_or_mismatched_delivery_clears_menu_and_rows() {
    let (mut ui, view, events) = mount();
    let mut good = frame(1);
    good["duplicate"] = json!(false);
    assert!(apply(&view, 1, &good));
    assert_menu(
        &mut ui,
        &[(1, 0, "Duplicate"), (2, 1, "Show in New Window")],
    );
    let target = node(&ui, "Regular");
    let pending = open(&mut ui, target);
    for (field, value) in [
        ("window", json!(id(99))),
        ("space", json!(id(99))),
        ("session", json!(id(101))),
        ("presentation", json!(id(201))),
        ("session", json!(id(102).to_lowercase())),
        ("version", json!(2)),
        ("revision", json!(2)),
        ("duplicate", json!(1)),
        ("newWindow", json!("other")),
        ("extra", json!(true)),
    ] {
        let mut invalid = frame(2);
        invalid[field] = value;
        assert!(!apply(&view, 2, &invalid));
    }
    invoke(&mut ui, &pending, 2);
    assert!(events.borrow().is_empty());
    assert!(!ui.inspect().iter().any(|node| node.label == "Regular"));
    for tab in [2, 3, 4, 5, 6, 8, 9, 10, 99] {
        let mut invalid = frame(2);
        invalid["tab"] = json!(id(tab));
        assert!(!apply(&view, 2, &invalid));
    }
    let oversized = format!("{:4097}", frame(2).to_string());
    assert!(!view.apply_with_tab_menu(
        &id(0),
        &id(1),
        Some((&id(202), DATA, oversized.as_bytes()))
    ));
    assert!(apply(&view, 2, &frame(2)));
    let target = node(&ui, "Regular");
    let current = open(&mut ui, target);
    assert!(!view.apply_with_tab_menu(&id(0), &id(1), None));
    invoke(&mut ui, &current, 1);
    assert!(events.borrow().is_empty());
}

fn with_moves(n: usize) -> Value {
    let mut menu = frame(n);
    menu["moveTo"] = json!({"version":1,"revision":1,"session":id(300+n),"current":0,
        "spaces":[{"name":"Work","enabled":false},{"name":"Work","enabled":true}]});
    menu
}

#[test]
fn destinations_share_the_row_opening_but_emit_their_own_session() {
    for (action, session, command) in [(1, 101, "duplicate"), (4, 301, "move|1"), (5, 301, "new")] {
        let (mut ui, view, events) = mount();
        assert!(apply(&view, 1, &with_moves(1)));
        let target = node(&ui, "Regular");
        menu_model::assert_tree(
            &mut ui,
            &[
                (0, 1, 0, 1, "Duplicate"),
                (0, 2, 0, 1, "Show in New Window"),
                (2, 0, 0, 1, "Move to"),
                (0, 3, 1, 6, "Work"),
                (0, 4, 1, 1, "Work"),
                (1, 0, 1, 0, ""),
                (0, 5, 1, 1, "New Space…"),
            ],
        );
        let disabled = open(&mut ui, target);
        invoke(&mut ui, &disabled, 3);
        assert!(events.borrow().is_empty());
        let current = open(&mut ui, target);
        batch(|| {
            invoke(&mut ui, &current, action);
            click(&mut ui, target);
            invoke(&mut ui, &current, if action == 1 { 4 } else { 1 });
        });
        assert_eq!(
            *events.borrow(),
            [format!("1|{}|1|{command}", id(session)).into_bytes()]
        );
        assert_ne!(node(&ui, "Regular"), target);
    }
}

#[test]
fn replacement_retires_even_batched_destination_choices() {
    let (mut ui, view, events) = mount();
    assert!(apply(&view, 1, &with_moves(1)));
    let target = node(&ui, "Regular");
    let old = open(&mut ui, target);
    batch(|| {
        assert!(apply(&view, 2, &with_moves(2)));
        invoke(&mut ui, &old, 4);
    });
    assert!(events.borrow().is_empty());
    assert_eq!(node(&ui, "Regular"), target);
    let next = open(&mut ui, target);
    assert!(apply(&view, 3, &frame(3)));
    invoke(&mut ui, &next, 5);
    assert!(events.borrow().is_empty());
    let mut reuse = with_moves(4);
    reuse["moveTo"]["session"] = json!(id(103));
    assert!(!apply(&view, 4, &reuse));
}

#[test]
fn malformed_or_over_budget_submenu_retires_the_entire_menu() {
    let (mut ui, view, events) = mount();
    assert!(apply(&view, 1, &with_moves(1)));
    let target = node(&ui, "Regular");
    let old = open(&mut ui, target);
    for (field, value) in [
        ("session", json!(id(102))),
        ("session", json!(id(301))),
        ("revision", json!(2)),
        ("version", json!(2)),
        ("extra", json!(0)),
        ("current", json!(2)),
        ("spaces", json!([["Work", true]])),
        ("spaces", json!([{"name":"Work\u{2028}","enabled":true}])),
        (
            "spaces",
            json!(vec![json!({"name":"x","enabled":true}); 252]),
        ),
        (
            "spaces",
            json!(vec![json!({"name":"x".repeat(256),"enabled":true}); 251]),
        ),
    ] {
        let mut invalid = with_moves(2);
        invalid["moveTo"][field] = value;
        assert!(!apply(&view, 2, &invalid));
    }
    for invalid in [
        Value::Null,
        json!([1,id(302),1,[{"name":"Work","enabled":true}],0]),
    ] {
        let mut menu = frame(2);
        menu["moveTo"] = invalid;
        assert!(!apply(&view, 2, &menu));
    }
    invoke(&mut ui, &old, 2);
    assert!(events.borrow().is_empty());
    let mut menu = with_moves(2);
    menu["newWindow"] = json!("hidden");
    menu["moveTo"]["spaces"] = json!(vec![json!({"name":"Work","enabled":true}); 252]);
    let mut oversized = menu.to_string();
    oversized.push_str(&" ".repeat(128 * 1024 + 1 - oversized.len()));
    assert!(!view.apply_with_tab_menu(
        &id(0),
        &id(1),
        Some((&id(202), DATA, oversized.as_bytes()))
    ));
    assert!(apply(&view, 2, &menu));
    let target = node(&ui, "Regular");
    let current = open(&mut ui, target);
    invoke(&mut ui, &current, 254);
    assert_eq!(
        *events.borrow(),
        [format!("1|{}|1|new", id(302)).into_bytes()]
    );
}

fn with_profiles(n: usize) -> Value {
    let mut menu = with_moves(n);
    menu["websiteProfile"] = json!({"version":1,"revision":1,"session":id(400+n),"enabled":true,
        "profiles":["Personal","Personal"],"selected":1});
    menu
}

#[test]
fn website_choices_keep_owner_order_and_scope_without_consuming_checked_rows() {
    for (action, session, suffix) in [
        (3, 401, "choose|0"),
        (5, 401, "choose|2"),
        (7, 301, "move|1"),
        (8, 301, "new"),
        (2, 101, "window"),
    ] {
        let (mut ui, view, events) = mount();
        assert!(apply(&view, 1, &with_profiles(1)));
        let target = node(&ui, "Regular");
        menu_model::assert_tree(
            &mut ui,
            &[
                (0, 1, 0, 1, "Duplicate"),
                (0, 2, 0, 1, "Show in New Window"),
                (2, 0, 0, 1, "Website Profile"),
                (0, 3, 1, 3, "No Website Rule"),
                (0, 4, 1, 7, "Personal"),
                (0, 5, 1, 3, "Personal"),
                (2, 0, 0, 1, "Move to"),
                (0, 6, 1, 6, "Work"),
                (0, 7, 1, 1, "Work"),
                (1, 0, 1, 0, ""),
                (0, 8, 1, 1, "New Space…"),
            ],
        );
        let first = open(&mut ui, target);
        invoke(&mut ui, &first, 4);
        invoke(&mut ui, &first, 5);
        assert!(events.borrow().is_empty());
        let next = open(&mut ui, target);
        batch(|| {
            invoke(&mut ui, &next, action);
            click(&mut ui, target);
            invoke(&mut ui, &next, 5);
        });
        assert_eq!(
            *events.borrow(),
            [format!("1|{}|1|{suffix}", id(session)).into_bytes()]
        );
    }
}

#[test]
fn profile_only_refresh_retires_previous_choices_even_before_flush() {
    let (mut ui, view, events) = mount();
    assert!(apply(&view, 1, &with_profiles(1)));
    let target = node(&ui, "Regular");
    let old = open(&mut ui, target);
    let mut next = with_profiles(2);
    next.as_object_mut().unwrap().remove("moveTo");
    next["newWindow"] = json!("hidden");
    next["websiteProfile"]["selected"] = json!(0);
    batch(|| {
        assert!(apply(&view, 2, &next));
        invoke(&mut ui, &old, 5);
    });
    assert_eq!(node(&ui, "Regular"), target);
    let checked = open(&mut ui, target);
    invoke(&mut ui, &checked, 2);
    assert!(events.borrow().is_empty());
    let fresh = open(&mut ui, target);
    invoke(&mut ui, &fresh, 3);
    assert_eq!(
        *events.borrow(),
        [format!("1|{}|1|choose|1", id(402)).into_bytes()]
    );
}

#[test]
fn reject_invalid_profiles_cross_session_reuse_and_combined_overflow() {
    let (mut ui, view, events) = mount();
    assert!(apply(&view, 1, &with_profiles(1)));
    let target = node(&ui, "Regular");
    let stale = open(&mut ui, target);
    for path in ["/session", "/websiteProfile/session", "/moveTo/session"] {
        for field in ["window", "space", "tab", "presentation"] {
            let mut invalid = with_profiles(2);
            *invalid.pointer_mut(path).unwrap() = invalid[field].clone();
            assert!(!apply(&view, 2, &invalid), "{path} aliases {field}");
        }
    }
    for (field, value) in [
        ("session", json!(id(102))),
        ("session", json!(id(302))),
        ("session", json!(id(401))),
        ("session", json!(id(301))),
        ("revision", json!(2)),
        ("version", json!(2)),
        ("extra", json!(0)),
        ("selected", json!(3)),
        ("profiles", json!([""])),
        ("profiles", json!(["x".repeat(257)])),
        ("profiles", json!(vec!["Work"; 248])),
    ] {
        let mut invalid = with_profiles(2);
        invalid["websiteProfile"][field] = value;
        assert!(!apply(&view, 2, &invalid));
    }
    for invalid in [
        Value::Null,
        json!([1, id(402), 1, true, ["Work"], 0]),
        json!({"version":1,"session":id(402),"revision":1,"enabled":false,"profiles":[],"selected":0}),
    ] {
        let mut menu = with_profiles(2);
        menu["websiteProfile"] = invalid;
        assert!(!apply(&view, 2, &menu));
    }
    for child in [true, false] {
        let mut menu = with_profiles(2);
        let target = if child {
            &mut menu["moveTo"]
        } else {
            &mut menu
        };
        target["session"] = json!(id(401));
        assert!(!apply(&view, 2, &menu));
    }
    invoke(&mut ui, &stale, 5);
    assert!(events.borrow().is_empty());
    // 256 records with 84 fixed label bytes leave 60,320 bytes for profile labels.
    let mut menu = with_profiles(2);
    menu["websiteProfile"]["profiles"] = json!(vec!["x".repeat(245); 247]);
    menu["websiteProfile"]["profiles"][246] = json!("x".repeat(51));
    assert!(!apply(&view, 2, &menu));
    menu["websiteProfile"]["profiles"][246] = json!("x".repeat(50));
    assert!(apply(&view, 2, &menu));
}

#[test]
fn split_uses_the_parent_session_and_host_order_before_submenus() {
    for (style, split, actions) in [
        (
            "mac",
            1,
            ["Open in Split View", "Duplicate", "Show in New Window"],
        ),
        (
            "windows",
            3,
            ["Duplicate", "Show in New Window", "Open in Split View"],
        ),
    ] {
        let (mut ui, view, events) = mount();
        let mut menu = with_profiles(1);
        menu["splitView"] = json!(style);
        assert!(apply(&view, 1, &menu));
        menu_model::assert_tree(
            &mut ui,
            &[
                (0, 1, 0, 1, actions[0]),
                (0, 2, 0, 1, actions[1]),
                (0, 3, 0, 1, actions[2]),
                (2, 0, 0, 1, "Website Profile"),
                (0, 4, 1, 3, "No Website Rule"),
                (0, 5, 1, 7, "Personal"),
                (0, 6, 1, 3, "Personal"),
                (2, 0, 0, 1, "Move to"),
                (0, 7, 1, 6, "Work"),
                (0, 8, 1, 1, "Work"),
                (1, 0, 1, 0, ""),
                (0, 9, 1, 1, "New Space…"),
            ],
        );
        let target = node(&ui, "Regular");
        let current = open(&mut ui, target);
        batch(|| {
            invoke(&mut ui, &current, split);
            invoke(&mut ui, &current, 6);
            click(&mut ui, target);
        });
        assert_eq!(
            events.take(),
            [format!("1|{}|1|split", id(101)).into_bytes()]
        );
    }
}

#[test]
fn stale_split_cannot_become_a_different_action_after_refresh() {
    let (mut ui, view, events) = mount();
    let mut menu = frame(1);
    menu["splitView"] = json!("windows");
    menu["newWindow"] = json!("hidden");
    assert!(apply(&view, 1, &menu));
    menu_model::assert_menu(
        &mut ui,
        &[(1, 1, "Duplicate"), (2, 1, "Open in Split View")],
    );
    let target = node(&ui, "Regular");
    let stale = open(&mut ui, target);
    batch(|| {
        assert!(apply(&view, 2, &frame(2)));
        invoke(&mut ui, &stale, 2);
    });
    assert_eq!(target, node(&ui, "Regular"));
    let fresh = open(&mut ui, target);
    invoke(&mut ui, &stale, 2);
    invoke(&mut ui, &fresh, 2);
    assert_eq!(
        events.take(),
        [format!("1|{}|1|window", id(102)).into_bytes()]
    );
}

#[test]
fn split_requires_an_exact_style_and_space_in_the_complete_menu() {
    let (_ui, view, _events) = mount();
    for bad in [
        Value::Null,
        json!(true),
        json!("Mac"),
        json!("windows "),
        json!(""),
        json!({"mac":null}),
    ] {
        let mut menu = frame(1);
        menu["splitView"] = bad;
        assert!(!apply(&view, 1, &menu));
    }
    let mut menu = with_profiles(1);
    menu["splitView"] = json!("mac");
    menu["websiteProfile"]["profiles"] = json!(vec!["Work"; 247]);
    assert!(!apply(&view, 1, &menu));
    // 256 records. The additional 18-byte action leaves 60,302 bytes for profile labels.
    menu["websiteProfile"]["profiles"] = json!(vec!["x".repeat(246); 246]);
    menu["websiteProfile"]["profiles"][245] = json!("x".repeat(33));
    assert!(!apply(&view, 1, &menu));
    menu["websiteProfile"]["profiles"][245] = json!("x".repeat(32));
    assert!(apply(&view, 1, &menu));
}

#[test]
fn pin_follows_host_placement_and_consumes_the_whole_opening() {
    for style in ["mac", "windows"] {
        let (pin, first) = (9, 6);
        let (mut ui, view, events) = mount();
        let mut menu = with_profiles(1);
        menu["pin"] = json!(style);
        assert!(apply(&view, 1, &menu));
        let mut rows = vec![
            (0, 1, 0, 1, "Duplicate"),
            (0, 2, 0, 1, "Show in New Window"),
            (2, 0, 0, 1, "Website Profile"),
            (0, 3, 1, 3, "No Website Rule"),
            (0, 4, 1, 7, "Personal"),
            (0, 5, 1, 3, "Personal"),
            (2, 0, 0, 1, "Move to"),
            (0, first, 1, 6, "Work"),
            (0, first + 1, 1, 1, "Work"),
            (1, 0, 1, 0, ""),
            (0, first + 2, 1, 1, "New Space…"),
        ];
        if style == "mac" {
            rows.push((1, 0, 0, 0, ""));
        }
        rows.push((0, pin, 0, 1, "Pin"));
        menu_model::assert_tree(&mut ui, &rows);
        let target = node(&ui, "Regular");
        let current = open(&mut ui, target);
        batch(|| {
            invoke(&mut ui, &current, pin);
            invoke(&mut ui, &current, pin);
            invoke(&mut ui, &current, first + 1);
            click(&mut ui, target);
        });
        assert_eq!(events.take(), [format!("1|{}|1|pin", id(101)).into_bytes()]);
    }
}

#[test]
fn withdrawn_pin_cannot_invoke_the_replacement_at_the_same_index() {
    for style in ["mac", "windows"] {
        let (mut ui, view, events) = mount();
        let mut menu = frame(1);
        menu["newWindow"] = json!("hidden");
        menu["pin"] = json!(style);
        assert!(apply(&view, 1, &menu));
        let target = node(&ui, "Regular");
        let stale = open(&mut ui, target);
        batch(|| {
            assert!(apply(&view, 2, &frame(2)));
            invoke(&mut ui, &stale, 2);
        });
        assert_eq!(target, node(&ui, "Regular"));
        let current = open(&mut ui, target);
        invoke(&mut ui, &stale, 2);
        invoke(&mut ui, &current, 2);
        assert_eq!(
            events.take(),
            [format!("1|{}|1|window", id(102)).into_bytes()]
        );
    }
}

#[test]
fn pin_requires_one_host_and_room_for_the_action_and_any_divider() {
    for (style, other, count, width, last) in [
        ("mac", "windows", 245, 247, 49),
        ("windows", "mac", 246, 246, 47),
    ] {
        let (_ui, view, _events) = mount();
        let mut menu = frame(1);
        for bad in [
            Value::Null,
            json!(true),
            json!("Mac"),
            json!("windows "),
            json!({"mac":null}),
        ] {
            menu["pin"] = bad;
            assert!(!apply(&view, 1, &menu));
        }
        menu["pin"] = json!(style);
        menu["splitView"] = json!(other);
        assert!(!apply(&view, 1, &menu));
        menu["splitView"] = json!(style);
        assert!(apply(&view, 1, &menu));

        // 256 records with 87 fixed label bytes leave 60,317 bytes for profile labels.
        let mut menu = with_profiles(2);
        menu["pin"] = json!(style);
        menu["websiteProfile"]["profiles"] = json!(vec!["Work"; count + 1]);
        assert!(!apply(&view, 2, &menu));
        menu["websiteProfile"]["profiles"] = json!(vec!["x".repeat(width); count]);
        menu["websiteProfile"]["profiles"][count - 1] = json!("x".repeat(last + 1));
        assert!(!apply(&view, 2, &menu));
        menu["websiteProfile"]["profiles"][count - 1] = json!("x".repeat(last));
        assert!(apply(&view, 2, &menu));
    }
}

fn placement(n: usize, style: &str) -> Value {
    let mut menu = with_profiles(n);
    menu["pin"] = json!(style);
    if style == "windows" {
        menu["essentials"] = json!(true);
    }
    menu["folders"] = json!({"style":style, "labels":["Work / Today", "Work / Today"]});
    menu
}

#[test]
fn placement_preserves_host_order_and_indexes_equal_folder_paths() {
    for (style, choice, suffix) in [
        ("mac", 7, "folder|1"),
        ("windows", 10, "essential"),
        ("windows", 11, "folder|0"),
        ("windows", 9, "pin"),
    ] {
        let (mut ui, view, events) = mount();
        assert!(apply(&view, 1, &placement(1, style)));
        let mut rows = vec![
            (0, 1, 0, 1, "Duplicate"),
            (0, 2, 0, 1, "Show in New Window"),
            (2, 0, 0, 1, "Website Profile"),
            (0, 3, 1, 3, "No Website Rule"),
            (0, 4, 1, 7, "Personal"),
            (0, 5, 1, 3, "Personal"),
        ];
        let folders = |first| {
            [
                (2, 0, 0, 1, "Move to Folder"),
                (0, first, 1, 1, "Work / Today"),
                (0, first + 1, 1, 1, "Work / Today"),
            ]
        };
        let first_move = if style == "mac" {
            rows.extend(folders(6));
            8
        } else {
            6
        };
        rows.extend([
            (2, 0, 0, 1, "Move to"),
            (0, first_move, 1, 6, "Work"),
            (0, first_move + 1, 1, 1, "Work"),
            (1, 0, 1, 0, ""),
            (0, first_move + 2, 1, 1, "New Space…"),
        ]);
        if style == "mac" {
            rows.extend([(1, 0, 0, 0, ""), (0, 11, 0, 1, "Pin")]);
        } else {
            rows.extend([(0, 9, 0, 1, "Pin"), (0, 10, 0, 1, "Add to Essentials")]);
            rows.extend(folders(11));
        }
        menu_model::assert_tree(&mut ui, &rows);
        let target = node(&ui, "Regular");
        let current = open(&mut ui, target);
        batch(|| {
            invoke(&mut ui, &current, choice);
            invoke(&mut ui, &current, first_move + 1);
            click(&mut ui, target);
        });
        assert_eq!(
            events.take(),
            [format!("1|{}|1|{suffix}", id(101)).into_bytes()]
        );
    }
}

#[test]
fn withdrawn_folder_cannot_invoke_another_placement_at_the_same_index() {
    let (mut ui, view, events) = mount();
    let mut menu = frame(1);
    menu["folders"] = json!({"style":"windows","labels":["Docs"]});
    assert!(apply(&view, 1, &menu));
    let target = node(&ui, "Regular");
    let stale = open(&mut ui, target);
    let mut next = frame(2);
    next["essentials"] = json!(true);
    batch(|| {
        assert!(apply(&view, 2, &next));
        invoke(&mut ui, &stale, 3);
    });
    assert_eq!(target, node(&ui, "Regular"));
    let current = open(&mut ui, target);
    invoke(&mut ui, &stale, 3);
    invoke(&mut ui, &current, 3);
    assert_eq!(
        events.take(),
        [format!("1|{}|1|essential", id(102)).into_bytes()]
    );
}

#[test]
fn placement_requires_nonempty_authorized_offers_from_one_host() {
    let (_ui, view, _events) = mount();
    for invalid in [
        Value::Null,
        json!(["mac", ["Docs"]]),
        json!({"style":"Mac","labels":["Docs"]}),
        json!({"style":"mac","labels":[]}),
        json!({"style":"mac","labels":["Docs"],"extra":true}),
        json!({"style":"mac","labels":["Docs"," "]}),
        json!({"style":"mac","labels":["x".repeat(257)]}),
        json!({"style":"windows","labels":["A\u{2028}B"]}),
    ] {
        let mut menu = frame(1);
        menu["folders"] = invalid;
        assert!(!apply(&view, 1, &menu));
    }
    for bad in [Value::Null, json!(false), json!("windows")] {
        let mut menu = frame(1);
        menu["essentials"] = bad;
        assert!(!apply(&view, 1, &menu));
    }
    for field in ["pin", "splitView"] {
        let mut menu = frame(1);
        menu[field] = json!("windows");
        menu["folders"] = json!({"style":"mac","labels":["Docs"]});
        assert!(!apply(&view, 1, &menu));
    }
    let mut menu = placement(1, "mac");
    menu["essentials"] = json!(true);
    assert!(!apply(&view, 1, &menu));
}

#[test]
fn folders_share_native_menu_limits_with_every_parent_and_sibling() {
    let (_ui, view, _events) = mount();
    let mut menu = frame(1);
    menu["folders"] = json!({"style":"mac","labels":vec!["Docs";254]});
    assert!(!apply(&view, 1, &menu));
    // 256 records, 41 fixed label bytes and 60,363 folder label bytes.
    menu["folders"]["labels"] = json!(vec!["x".repeat(239); 253]);
    menu["folders"]["labels"][252] = json!("x".repeat(136));
    assert!(!apply(&view, 1, &menu));
    menu["folders"]["labels"][252] = json!("x".repeat(135));
    assert!(apply(&view, 1, &menu));
}

#[test]
fn copy_uses_the_parent_session_and_native_formats_before_submenus() {
    for (style, choice, suffix) in [
        ("mac", 1, "copy"),
        ("mac", 2, "exact"),
        ("windows", 4, "copy"),
    ] {
        let (mut ui, view, events) = mount();
        let mut menu = with_profiles(1);
        menu.as_object_mut().unwrap().remove("moveTo");
        menu["splitView"] = json!(style);
        menu["copyLink"] = json!({"style":style,"enabled":true});
        assert!(apply(&view, 1, &menu));
        let mut rows = if style == "mac" {
            vec![
                (0, 1, 0, 1, "Copy Clean Link"),
                (0, 2, 0, 1, "Copy Exact URL"),
                (1, 0, 0, 0, ""),
                (0, 3, 0, 1, "Open in Split View"),
                (0, 4, 0, 1, "Duplicate"),
                (0, 5, 0, 1, "Show in New Window"),
            ]
        } else {
            vec![
                (0, 1, 0, 1, "Duplicate"),
                (0, 2, 0, 1, "Show in New Window"),
                (0, 3, 0, 1, "Open in Split View"),
                (0, 4, 0, 1, "Copy Link"),
            ]
        };
        let first = if style == "mac" { 6 } else { 5 };
        rows.extend([
            (2, 0, 0, 1, "Website Profile"),
            (0, first, 1, 3, "No Website Rule"),
            (0, first + 1, 1, 7, "Personal"),
            (0, first + 2, 1, 3, "Personal"),
        ]);
        menu_model::assert_tree(&mut ui, &rows);
        let target = node(&ui, "Regular");
        let opening = open(&mut ui, target);
        batch(|| {
            invoke(&mut ui, &opening, choice);
            invoke(&mut ui, &opening, first);
            click(&mut ui, target);
        });
        assert_eq!(
            events.take(),
            [format!("1|{}|1|{suffix}", id(101)).into_bytes()]
        );
    }
}

#[test]
fn disabled_mac_formats_and_stale_copy_actions_are_inert() {
    let (mut ui, view, events) = mount();
    let mut menu = frame(1);
    menu["copyLink"] = json!({"style":"mac","enabled":false});
    assert!(apply(&view, 1, &menu));
    assert_menu(
        &mut ui,
        &[
            (1, 0, "Copy Clean Link"),
            (2, 0, "Copy Exact URL"),
            (0, 0, ""),
            (3, 1, "Duplicate"),
            (4, 1, "Show in New Window"),
        ],
    );
    let target = node(&ui, "Regular");
    for choice in [1, 2] {
        let disabled = open(&mut ui, target);
        invoke(&mut ui, &disabled, choice);
    }
    let mut next = frame(2);
    next["copyLink"] = json!({"style":"mac","enabled":true});
    assert!(apply(&view, 2, &next));
    let old = open(&mut ui, target);
    batch(|| {
        assert!(apply(&view, 3, &frame(3)));
        invoke(&mut ui, &old, 2);
    });
    let fresh = open(&mut ui, target);
    invoke(&mut ui, &old, 1);
    invoke(&mut ui, &fresh, 1);
    assert_eq!(
        events.take(),
        [format!("1|{}|1|duplicate", id(103)).into_bytes()]
    );
}

#[test]
fn copy_accepts_only_the_host_offer_and_fits_the_whole_menu() {
    for (style, other, count, width, last) in [
        ("mac", "windows", 244, 248, 27),
        ("windows", "mac", 246, 246, 41),
    ] {
        let (_ui, view, _events) = mount();
        let mut menu = frame(1);
        for offer in [
            Value::Null,
            json!(["mac", true]),
            json!({"style":"Mac","enabled":true}),
            json!({"style":"windows","enabled":false}),
            json!({"style":style,"enabled":true,"url":"forbidden"}),
        ] {
            menu["copyLink"] = offer;
            assert!(!apply(&view, 1, &menu));
        }
        let mut menu = with_profiles(1);
        menu["copyLink"] = json!({"style":style,"enabled":true});
        menu["pin"] = json!(other);
        assert!(!apply(&view, 1, &menu));
        menu.as_object_mut().unwrap().remove("pin");
        menu["websiteProfile"]["profiles"] = json!(vec!["Work"; count + 1]);
        assert!(!apply(&view, 1, &menu));
        // At 256 records only 60,320 bytes minus the format labels remain.
        menu["websiteProfile"]["profiles"] = json!(vec!["x".repeat(width); count]);
        menu["websiteProfile"]["profiles"][count - 1] = json!("x".repeat(last + 1));
        assert!(!apply(&view, 1, &menu));
        menu["websiteProfile"]["profiles"][count - 1] = json!("x".repeat(last));
        assert!(apply(&view, 1, &menu));
    }
}

fn editing(style: &str, muted: bool) -> Value {
    json!({"style":style,"icon":true,"rename":true,"muted":muted})
}

#[test]
fn mac_editing_between_copy_and_split_consumes_the_opening() {
    for (choice, suffix) in [(3, "icon"), (4, "rename"), (5, "mute")] {
        let (mut ui, view, events) = mount();
        let mut menu = frame(1);
        menu["copyLink"] = json!({"style":"mac","enabled":true});
        menu["editing"] = editing("mac", false);
        menu["splitView"] = json!("mac");
        assert!(apply(&view, 1, &menu));
        assert_menu(
            &mut ui,
            &[
                (1, 1, "Copy Clean Link"),
                (2, 1, "Copy Exact URL"),
                (0, 0, ""),
                (3, 1, "Change Icon…"),
                (4, 1, "Rename…"),
                (5, 1, "Mute"),
                (0, 0, ""),
                (6, 1, "Open in Split View"),
                (7, 1, "Duplicate"),
                (8, 1, "Show in New Window"),
            ],
        );
        let target = node(&ui, "Regular");
        let current = open(&mut ui, target);
        batch(|| {
            invoke(&mut ui, &current, choice);
            invoke(&mut ui, &current, 1);
            click(&mut ui, target);
        });
        assert_eq!(
            events.take(),
            [format!("1|{}|1|{suffix}", id(101)).into_bytes()]
        );
    }
}

#[test]
fn windows_rename_follows_space_choices_and_precedes_placement_pin() {
    let (mut ui, view, events) = mount();
    let mut menu = placement(1, "windows");
    menu["copyLink"] = json!({"style":"windows","enabled":true});
    menu["editing"] = editing("windows", true);
    menu["editing"]["placement"] = json!(true);
    assert!(apply(&view, 1, &menu));
    menu_model::assert_tree(
        &mut ui,
        &[
            (0, 1, 0, 1, "Duplicate"),
            (0, 2, 0, 1, "Show in New Window"),
            (0, 3, 0, 1, "Copy Link"),
            (0, 4, 0, 1, "Change Icon…"),
            (0, 5, 0, 1, "Unmute"),
            (2, 0, 0, 1, "Website Profile"),
            (0, 6, 1, 3, "No Website Rule"),
            (0, 7, 1, 7, "Personal"),
            (0, 8, 1, 3, "Personal"),
            (2, 0, 0, 1, "Move to"),
            (0, 9, 1, 6, "Work"),
            (0, 10, 1, 1, "Work"),
            (1, 0, 1, 0, ""),
            (0, 11, 1, 1, "New Space…"),
            (0, 12, 0, 1, "Rename…"),
            (0, 13, 0, 1, "Pin"),
            (0, 14, 0, 1, "Add to Essentials"),
            (2, 0, 0, 1, "Move to Folder"),
            (0, 15, 1, 1, "Work / Today"),
            (0, 16, 1, 1, "Work / Today"),
        ],
    );
    let target = node(&ui, "Regular");
    let current = open(&mut ui, target);
    invoke(&mut ui, &current, 12);
    assert_eq!(
        events.take(),
        [format!("1|{}|1|rename", id(101)).into_bytes()]
    );
}

#[test]
fn windows_standalone_pin_and_placement_pin_bracket_rename_differently() {
    for rich in [false, true] {
        let (mut ui, view, _) = mount();
        let mut menu = frame(1);
        menu["pin"] = json!("windows");
        menu["editing"] = json!({"style":"windows","icon":false,"rename":true});
        if rich {
            menu["editing"]["placement"] = json!(true);
        }
        assert!(apply(&view, 1, &menu));
        let labels = if rich {
            ["Rename…", "Pin"]
        } else {
            ["Pin", "Rename…"]
        };
        assert_menu(
            &mut ui,
            &[
                (1, 1, "Duplicate"),
                (2, 1, "Show in New Window"),
                (3, 1, labels[0]),
                (4, 1, labels[1]),
            ],
        );
    }
}

#[test]
fn stale_mute_never_becomes_unmute_on_the_same_button() {
    let (mut ui, view, events) = mount();
    let menu = |n, muted| {
        let mut menu = frame(n);
        menu["editing"] = json!({"style":"windows","icon":true,"rename":false,"muted":muted});
        menu
    };
    assert!(apply(&view, 1, &menu(1, false)));
    let target = node(&ui, "Regular");
    let old = open(&mut ui, target);
    batch(|| {
        assert!(apply(&view, 2, &menu(2, true)));
        invoke(&mut ui, &old, 4);
    });
    assert_eq!(target, node(&ui, "Regular"));
    let current = open(&mut ui, target);
    invoke(&mut ui, &old, 4);
    invoke(&mut ui, &current, 4);
    assert_eq!(
        events.take(),
        [format!("1|{}|1|unmute", id(102)).into_bytes()]
    );
}

#[test]
fn malformed_or_mixed_edit_offers_fail_closed() {
    let (_ui, view, _events) = mount();
    let mut menu = frame(1);
    for offer in [
        Value::Null,
        json!(["windows", true, false]),
        json!({"style":"mac","icon":true,"rename":true}),
        json!({"style":"mac","icon":true,"rename":false,"muted":true}),
        json!({"style":"windows","icon":false,"rename":false}),
        json!({"style":"windows","icon":true,"rename":true}),
        json!({"style":"windows","icon":false,"rename":true,"muted":false}),
        json!({"style":"windows","icon":true,"rename":false,"muted":null}),
        json!({"style":"windows","icon":true,"rename":true,"muted":false,"placement":true}),
        json!({"style":"windows","icon":true,"rename":true,"muted":false,"placement":false}),
        json!({"style":"windows","icon":true,"rename":true,"muted":false,"extra":true}),
        editing("Mac", false),
    ] {
        menu["editing"] = offer;
        assert!(!apply(&view, 1, &menu));
    }
    let mut menu = placement(1, "windows");
    for style in ["mac", "windows"] {
        menu["editing"] = editing(style, true);
        assert!(!apply(&view, 1, &menu));
    }
}

#[test]
fn edit_labels_and_divider_count_toward_the_complete_native_budget() {
    // Unmute, Change Icon… and Rename… take 29 UTF-8 bytes together.
    for (style, count, width, last) in [("mac", 243, 249, 33), ("windows", 244, 248, 27)] {
        let (_ui, view, _events) = mount();
        let mut menu = with_profiles(1);
        menu["editing"] = editing(style, true);
        menu["websiteProfile"]["profiles"] = json!(vec!["Work"; count + 1]);
        assert!(!apply(&view, 1, &menu));
        menu["websiteProfile"]["profiles"] = json!(vec!["x".repeat(width); count]);
        menu["websiteProfile"]["profiles"][count - 1] = json!("x".repeat(last + 1));
        assert!(!apply(&view, 1, &menu));
        menu["websiteProfile"]["profiles"][count - 1] = json!("x".repeat(last));
        assert!(apply(&view, 1, &menu));
    }
}

#[path = "support/rename.rs"]
mod rename;

#[test]
fn changing_an_icon_does_not_retire_or_renew_an_open_menu() {
    use aven_sidebar_view::footer::Platform;

    let (mut ui, view, events) = mount();
    assert!(apply(&view, 1, &frame(1)));
    let target = node(&ui, "Regular");
    let current = open(&mut ui, target);
    for (revision, kind) in [(1, "globe"), (2, "folio")] {
        let art = json!({
            "version":1, "window":id(0), "space":id(1), "presentation":id(201),
            "tab":id(7), "style":"mac", "role":"regular", "revision":revision,
            "kind":kind, "icon":""
        });
        assert!(view.apply_row_icon(
            Platform::Mac,
            &id(201),
            &id(7),
            revision,
            Some((art.to_string().as_bytes(), &[]))
        ));
        assert_eq!(target, node(&ui, "Regular"));
    }
    invoke(&mut ui, &current, 2);
    invoke(&mut ui, &current, 1);
    assert_eq!(
        *events.borrow(),
        [format!("1|{}|1|window", id(101)).into_bytes()]
    );
}

#[path = "support/folder_menu.rs"]
mod folder_menu;
