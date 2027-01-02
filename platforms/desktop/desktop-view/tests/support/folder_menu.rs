use super::*;

const FOLDER: &str = "Folder Работа › 東京, Collapsed";

fn opening(host: Host, revision: u64) -> Value {
    let mut frame = menu_frame(revision);
    let content = &mut frame["content"];
    let tab = content.as_object_mut().unwrap().remove("tab_menu").unwrap();
    content["folder_menu"] = json!({
        "version":1, "revision":1, "session":tab["session"],
        "window":WINDOW, "space":SPACE, "presentation":content["sidebar_token"],
        "folder":"AAAAAAAA-BBBB-CCCC-DDDD-000000000005",
        "style":if matches!(host,Host::Mac) {"mac"} else {"windows"},
        "create":true,"top":true,"destinations":["Same","Same"]
    });
    content["find"] = combined(revision)["content"]["find"].take();
    decorations::decorate(&mut frame, host);
    frame
}

fn open(ui: &mut Ui) -> Vec<u8> {
    let button = node(ui, FOLDER).id;
    tab_menu::open(ui, button)
}

#[test]
fn only_the_current_folder_can_choose_a_destination_and_keep_its_neighbors() {
    for host in [Host::Mac, Host::Windows] {
        let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
        aven_desktop_view::mount_window_with_page(&mut ui, WINDOW.into(), host).unwrap();
        let peers = |ui: &Ui| {
            let page = ui.inspect().into_iter().find(|n| n.kind == 9).unwrap().id;
            let ids = ["Find in page", "Essential Mail", "New Tab", FOLDER].map(|s| node(ui, s).id);
            assert_eq!(node(ui, "Find in page").text, "seed");
            assert!(ui.inspect().iter().any(|n| n.kind == 2 && n.text == "2"));
            (page, ids)
        };
        let first = opening(host, 1);
        assert!(send(&mut ui, &first));
        let ids = peers(&ui);
        let stale = open(&mut ui);
        let next = opening(host, 2);
        assert!(send(&mut ui, &next));
        assert_eq!(peers(&ui), ids);
        assert_eq!(page_updates(&mut ui, ids.0), (vec![], vec![]));
        assert!(!send(&mut ui, &first));
        let current = open(&mut ui);
        tab_menu::invoke(&mut ui, &stale, 1);
        tab_menu::invoke(&mut ui, &current, 6);
        tab_menu::invoke(&mut ui, &current, 7);
        let session = next["content"]["folder_menu"]["session"].as_str().unwrap();
        assert_eq!(
            drain(&mut ui),
            [json!({
                "version":1,"window":WINDOW,"space":SPACE,"revision":2,
                "kind":"folderMenu","payload":format!("1|{session}|1|move|1")
            })]
        );
    }
}

#[test]
fn folder_actions_with_tab_action_names_stay_on_the_folder_route() {
    for (host, first) in [(Host::Mac, 1), (Host::Windows, 2)] {
        for (index, action) in [(first, "rename"), (first + 1, "icon")] {
            let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
            aven_desktop_view::mount_window_with_tab_icon(
                &mut ui,
                WINDOW.into(),
                host,
                |_, _, _, _| unreachable!(),
                str::to_owned,
                |_, _, _, _, _| unreachable!(),
            )
            .unwrap();
            let data = opening(host, 1);
            assert!(send(&mut ui, &data));
            let current = open(&mut ui);
            tab_menu::invoke(&mut ui, &current, index);
            let events = drain(&mut ui);
            assert_eq!(events.len(), 1);
            assert_eq!(events[0]["kind"], "folderMenu");
            let session = data["content"]["folder_menu"]["session"].as_str().unwrap();
            assert_eq!(events[0]["payload"], format!("1|{session}|1|{action}"));
        }
    }
}

#[test]
fn folder_menu_rejects_mixed_placement_and_competing_grants() {
    for name in [
        "style",
        "tab_menu",
        "tab_icon",
        "rename",
        "commands",
        "empty",
        "focus_page",
        "heading",
        "session",
        "folder_menu",
    ] {
        let mut ui = integrated(Host::Mac);
        let first = opening(Host::Mac, 1);
        assert!(send(&mut ui, &first));
        let stale = open(&mut ui);
        let mut next = opening(Host::Mac, 2);
        let content = &mut next["content"];
        match name {
            "style" => content["folder_menu"]["style"] = json!("windows"),
            "session" => {
                content["folder_menu"]["session"] =
                    first["content"]["folder_menu"]["session"].clone()
            }
            "heading" => {
                content.as_object_mut().unwrap().remove(name);
            }
            "folder_menu" => content[name] = Value::Null,
            "tab_menu" => content[name] = menu_frame(2)["content"][name].take(),
            _ => content[name] = json!({}),
        }
        assert!(!send(&mut ui, &next), "{name}");
        tab_menu::invoke(&mut ui, &stale, 1);
        assert!(drain(&mut ui).is_empty());
        assert!(!ui.inspect().iter().any(|n| n.label == FOLDER));
    }
}

#[test]
fn find_action_revoke_and_replacement_with_tab_menu_retire_folder() {
    for cause in ["find", "clear", "tab"] {
        let mut ui = integrated(Host::Windows);
        assert!(send(&mut ui, &opening(Host::Windows, 1)));
        let stale = open(&mut ui);
        match cause {
            "find" => {
                let next = node(&ui, "Find Next").id;
                assert_eq!(event(&mut ui, next, 0, ""), 1);
                assert_eq!(drain(&mut ui)[0]["kind"], "find");
            }
            "clear" => assert!(send(&mut ui, &clear(2))),
            _ => assert!(send(&mut ui, &menu_frame(2))),
        }
        tab_menu::invoke(&mut ui, &stale, 1);
        assert!(drain(&mut ui).is_empty());
        if cause == "tab" {
            let target = node(&ui, "Regular").id;
            let pending = tab_menu::open(&mut ui, target);
            tab_menu::invoke(&mut ui, &pending, 1);
            assert_eq!(drain(&mut ui)[0]["kind"], "tabMenu");
        }
    }
}
