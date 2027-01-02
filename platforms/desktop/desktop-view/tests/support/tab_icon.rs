use super::*;
use aven_desktop_view::mount_window_with_tab_icon;

fn opening(host: Host, choose: bool) -> (Ui, Value) {
    let mac = matches!(host, Host::Mac);
    let style = if mac { "mac" } else { "windows" };
    let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
    mount_window_with_tab_icon(
        &mut ui,
        WINDOW.into(),
        host,
        |_, _, _, _| false,
        str::to_owned,
        move |root, session, revision, preset, text| {
            assert_eq!(session, OPEN);
            assert_eq!(root, revision + 1);
            if (preset, text) == (-1, "") {
                assert_eq!(revision, 1);
                return None;
            }
            assert_eq!((preset, text), if mac { (-1, "🏠") } else { (1, "") });
            Some(40 + revision)
        },
    )
    .unwrap();
    let mut menu = menu_frame(1);
    menu["content"]["find"] = combined(1)["content"]["find"].take();
    menu["content"]["tab_menu"]["editing"] =
        json!({"style":style,"icon":true,"rename":true,"muted":false});
    assert!(send(&mut ui, &menu));
    if choose {
        let row = node(&ui, "Regular").id;
        let pending = tab_menu::open(&mut ui, row);
        tab_menu::invoke(&mut ui, &pending, if mac { 1 } else { 3 });
        let session = menu["content"]["tab_menu"]["session"].as_str().unwrap();
        assert_eq!(drain(&mut ui)[0]["payload"], format!("1|{session}|1|icon"));
    }
    let mut next = combined(2);
    let content = &mut next["content"];
    content["commands"] = Value::Null;
    content["heading"] = heading();
    content["sidebar_token"] = menu["content"]["sidebar_token"].take();
    content["tab_icon"] = json!({"version":1,"style":style,"session":OPEN,
        "revision":1,"failed":false,"icons":{"selected":-1,"emoji":""}});
    (ui, next)
}

fn button(ui: &Ui, action: &str) -> u32 {
    ui.inspect()
        .into_iter()
        .find(|n| n.kind == 3 && n.text == action)
        .unwrap()
        .id
}

#[test]
fn icon_editor_shares_the_window_and_only_emits_current_tickets() {
    for host in [Host::Mac, Host::Windows] {
        let mac = matches!(host, Host::Mac);
        let (mut ui, mut frame) = opening(host, true);
        let peers = |ui: &Ui| {
            let address = if mac { "Address bar" } else { "example.test" };
            let page = ui.inspect().into_iter().find(|n| n.kind == 9).unwrap().id;
            (
                page,
                ["Pinned", "Find in page", address].map(|s| node(ui, s).id),
            )
        };
        let ids = peers(&ui);
        assert!(send(&mut ui, &frame));
        assert_eq!(peers(&ui), ids);
        assert_eq!(node(&ui, "Find in page").text, "seed");
        let tile = node(&ui, if mac { "🏠" } else { "Home" }).id;
        event(&mut ui, tile, 0, "");
        let save = button(&ui, "Save");
        assert!(!send(&mut ui, &frame));
        eidos::batch(|| {
            event(&mut ui, save, 0, "");
            event(&mut ui, save, 0, "");
        });
        assert_eq!(
            drain(&mut ui),
            [json!({"version":1,"window":WINDOW,"space":SPACE,
            "revision":2,"kind":"tabIcon","payload":format!("1|{OPEN}|1|save|41")})]
        );
        if !mac {
            frame["revision"] = json!(3);
            frame["content"]["toolbar"] = combined(3)["content"]["toolbar"].take();
            let icon = &mut frame["content"]["tab_icon"];
            icon["failed"] = json!(true);
            icon["revision"] = json!(2);
            icon["icons"]["selected"] = json!(1);
            assert!(send(&mut ui, &frame));
            assert_eq!(peers(&ui), ids);
            event(&mut ui, save, 0, "");
            let retry = button(&ui, "Save");
            event(&mut ui, retry, 0, "");
            assert_eq!(
                drain(&mut ui),
                [json!({"version":1,"window":WINDOW,"space":SPACE,
                "revision":3,"kind":"tabIcon","payload":format!("1|{OPEN}|2|save|42")})]
            );
        }
        assert!(send(&mut ui, &clear(4)));
        event(&mut ui, tile, 0, "");
        assert!(drain(&mut ui).is_empty());
    }
}

#[test]
fn change_icon_requires_the_consumed_menu_and_exact_source() {
    for cause in [
        "unselected",
        "style",
        "session",
        "sidebar",
        "heading",
        "find",
        "page",
        "mixed",
        "null",
        "gap",
    ] {
        let (mut ui, mut frame) = opening(Host::Mac, cause != "unselected");
        let content = &mut frame["content"];
        match cause {
            "unselected" => {}
            "style" => content["tab_icon"]["style"] = json!("windows"),
            "session" => {
                content["tab_icon"]["session"] =
                    menu_frame(1)["content"]["tab_menu"]["session"].take()
            }
            "sidebar" => content["sidebar"]["rows"][7]["regular"]["tab"]["title"] = json!("other"),
            "heading" => content["heading"]["name"] = json!("Other"),
            "find" => content["find"] = Value::Null,
            "page" => content["toolbar"]["page"] = json!(8),
            "mixed" => content["rename"] = json!({}),
            "null" => content["tab_icon"] = Value::Null,
            "gap" => frame["revision"] = json!(3),
            _ => unreachable!(),
        }
        assert!(!send(&mut ui, &frame), "{cause}");
        assert!(!ui
            .inspect()
            .iter()
            .any(|n| n.label == "Emoji" || n.label == "Find in page"));
        assert!(drain(&mut ui).is_empty());
    }
}

#[test]
fn sibling_action_retires_pending_icon_edits_in_same_batch() {
    let (mut ui, frame) = opening(Host::Windows, true);
    assert!(send(&mut ui, &frame));
    let tile = node(&ui, "Home").id;
    let find = node(&ui, "Find Next").id;
    let save = button(&ui, "Save");
    eidos::batch(|| {
        event(&mut ui, tile, 0, "");
        event(&mut ui, find, 0, "");
        event(&mut ui, save, 0, "");
    });
    let events = drain(&mut ui);
    assert_eq!(events.len(), 1);
    assert_eq!(events[0]["kind"], "find");
    assert!(!ui.inspect().iter().any(|n| n.label == "Emoji"));
}
