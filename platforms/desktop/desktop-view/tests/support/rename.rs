use super::*;
use aven_desktop_view::{mount_window_with_rename, RenameHandle};
use aven_sidebar_view::RenameExit;

fn focus(ui: &mut Ui, field: u32) {
    let data = [1u32.to_le_bytes(), field.to_le_bytes(), 0u32.to_le_bytes()].concat();
    let bytes = Bytes {
        data: data.as_ptr(),
        len: data.len(),
    };
    // SAFETY: this owned snapshot remains valid for the synchronous focus dispatch.
    assert_eq!(unsafe { eidos::eidos_ui_focus(ui, bytes) }, 1);
}

fn opening(host: Host, choose: bool) -> (Ui, RenameHandle, Value) {
    opening_with_toolbar(host, choose, false)
}

fn opening_with_toolbar(host: Host, choose: bool, address_only: bool) -> (Ui, RenameHandle, Value) {
    let mac = matches!(host, Host::Mac);
    let style = if mac { "mac" } else { "windows" };
    let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
    let handle = mount_window_with_rename(
        &mut ui,
        WINDOW.into(),
        host,
        |root, session, revision, draft| {
            assert_eq!((root, session, revision), (2, OPEN, 1));
            draft == "Draft"
        },
    )
    .unwrap();
    let mut menu = menu_frame(1);
    if address_only {
        menu["content"]["toolbar"]["navigation"] = Value::Null;
    } else {
        menu["content"]["find"] = combined(1)["content"]["find"].take();
    }
    menu["content"]["tab_menu"]["editing"] =
        json!({"style":style,"icon":true,"rename":true,"muted":false});
    decorations::decorate(&mut menu, host);
    menu["content"]["artwork_style"] = json!(style);
    assert!(send(&mut ui, &menu));
    artwork::check_menu(&handle.artwork(), host, &menu, true);
    assert!(ui.inspect().iter().any(|n| n.kind == 2 && n.text == "2"));
    if choose {
        let row = node(&ui, "Regular").id;
        let pending = tab_menu::open(&mut ui, row);
        tab_menu::invoke(&mut ui, &pending, if mac { 2 } else { 5 });
        artwork::check_menu(&handle.artwork(), host, &menu, false);
        let session = menu["content"]["tab_menu"]["session"].as_str().unwrap();
        assert_eq!(
            drain(&mut ui)[0]["payload"],
            format!("1|{session}|1|rename")
        );
    }
    let mut next = combined(2);
    let content = &mut next["content"];
    let token = &menu["content"]["sidebar_token"];
    if address_only {
        content["find"] = Value::Null;
        content["toolbar"]["navigation"] = Value::Null;
    }
    content["commands"] = Value::Null;
    content["heading"] = heading();
    content["sidebar_token"] = token.clone();
    content["rename"] = json!({"version":1,"window":WINDOW,"space":SPACE,"presentation":token,
        "tab":"AAAAAAAA-BBBB-CCCC-DDDD-000000000007","style":style,"session":OPEN,
        "revision":1,"title":"Regular","draft":"Regular","failed":false});
    (ui, handle, next)
}

#[test]
fn rename_retains_find_and_neighbors_and_only_sends_scoped_exits() {
    for host in [Host::Mac, Host::Windows] {
        let (mut ui, handle, mut frame) = opening(host, true);
        let peers = |ui: &Ui| {
            ["Pinned", "Split View, Right, Active", "Find in page"].map(|s| node(ui, s).id)
        };
        let ids = peers(&ui);
        assert!(send(&mut ui, &frame));
        assert_eq!(peers(&ui), ids);
        assert!(!ui.inspect().iter().any(|n| n.kind == 2 && n.text == "2"));
        assert_eq!(node(&ui, "Find in page").text, "seed");
        let field = node(&ui, "Rename Regular").id;
        focus(&mut ui, field);
        assert!(!handle.finish(1, OPEN, 1, RenameExit::Cancel));
        assert!(!handle.finish(2, OTHER, 1, RenameExit::Cancel));
        event(&mut ui, field, 1, "Draft");
        assert!(drain(&mut ui).is_empty());
        event(&mut ui, field, 3, "");
        event(&mut ui, field, 3, "");
        assert_eq!(
            drain(&mut ui),
            [json!({"version":1,"window":WINDOW,"space":SPACE,
            "revision":2,"kind":"rename","payload":format!("1|{OPEN}|1|submit")})]
        );
        assert!(!send(&mut ui, &frame));
        if matches!(host, Host::Windows) {
            frame["revision"] = json!(3);
            frame["content"]["toolbar"] = combined(3)["content"]["toolbar"].take();
            let rename = &mut frame["content"]["rename"];
            rename["failed"] = json!(true);
            rename["revision"] = json!(2);
            rename["draft"] = json!("Draft");
            assert!(send(&mut ui, &frame));
            assert_eq!(peers(&ui), ids);
            assert_eq!(node(&ui, "Rename Regular").id, field);
            assert_eq!(node(&ui, "Rename Regular").text, "Draft");
            assert!(!handle.finish(2, OPEN, 1, RenameExit::Cancel));
            assert!(handle.finish(3, OPEN, 2, RenameExit::Cancel));
            assert_eq!(drain(&mut ui)[0]["payload"], format!("1|{OPEN}|2|cancel"));
        }
        assert!(send(&mut ui, &clear(4)));
        assert!(!handle.finish(4, OPEN, 2, RenameExit::Blur));
        assert!(!ui.inspect().iter().any(|n| n.id == field));
    }
}

#[test]
fn rename_requires_a_current_menu_selection_and_unchanged_scope() {
    for cause in [
        "unselected",
        "platform",
        "session",
        "selection",
        "heading",
        "query",
        "closed",
        "mixed",
        "decorations",
        "artwork",
        "null",
        "gap",
    ] {
        let (mut ui, _handle, mut frame) = opening(Host::Mac, cause != "unselected");
        let content = &mut frame["content"];
        match cause {
            "unselected" => {}
            "heading" => content["heading"]["name"] = json!("Other"),
            "platform" => content["rename"]["style"] = json!("windows"),
            "session" => {
                content["rename"]["session"] =
                    menu_frame(1)["content"]["tab_menu"]["session"].take()
            }
            "selection" => {
                content["sidebar"]["rows"][7]["regular"]["tab"]["selected"] = json!(true)
            }
            "query" => {
                content["find"]["state"]["replace_query"] = json!("wrong");
                content["find"]["state"]["query_revision"] = json!(2);
            }
            "closed" => content["find"] = Value::Null,
            "artwork" => content["artwork_style"] = json!("mac"),
            "decorations" => decorations::decorate(&mut frame, Host::Mac),
            "mixed" => content["tab_menu"] = menu_frame(2)["content"]["tab_menu"].take(),
            "null" => content["rename"] = Value::Null,
            "gap" => frame["revision"] = json!(3),
            _ => unreachable!(),
        }
        assert!(!send(&mut ui, &frame), "{cause}");
        assert!(!ui
            .inspect()
            .iter()
            .any(|n| n.label == "Rename Regular" || n.label == "Find in page"));
        assert!(drain(&mut ui).is_empty());
    }
}

#[test]
fn sibling_interaction_retires_queued_rename_callbacks() {
    let (mut ui, handle, frame) = opening(Host::Windows, true);
    assert!(send(&mut ui, &frame));
    let field = node(&ui, "Rename Regular").id;
    let find = node(&ui, "Find Next").id;
    focus(&mut ui, field);
    eidos::batch(|| {
        event(&mut ui, find, 0, "");
        event(&mut ui, field, 1, "stale");
        event(&mut ui, field, 3, "");
        assert!(!handle.finish(2, OPEN, 1, RenameExit::Cancel));
    });
    let intents = drain(&mut ui);
    assert_eq!(intents.len(), 1);
    assert_eq!(intents[0]["kind"], "find");
    assert!(!ui.inspect().iter().any(|n| n.id == field));
}

#[test]
fn address_only_rename_requires_the_same_selected_page_without_find() {
    for host in [Host::Mac, Host::Windows] {
        for page in [7, 8] {
            let (mut ui, _handle, mut next) = opening_with_toolbar(host, true, true);
            next["content"]["toolbar"]["page"] = json!(page);
            assert_eq!(send(&mut ui, &next), page == 7);
            assert_eq!(
                ui.inspect().iter().any(|n| n.label == "Rename Regular"),
                page == 7
            );
            assert!(drain(&mut ui).is_empty());
        }
    }
}
