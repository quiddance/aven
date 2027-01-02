use super::*;

pub(super) fn decorate(frame: &mut Value, host: Host) {
    let mac = matches!(host, Host::Mac);
    let content = &frame["content"];
    let scope = json!({"version":1,"window":WINDOW,"space":SPACE,
        "presentation":content["sidebar_token"],"revision":frame["revision"],
        "style":if mac {"mac"} else {"windows"}});
    let mut counts = scope.clone();
    counts["counts"] =
        json!([{"tab":content["sidebar"]["rows"][0]["essential"]["tab"]["id"],"count":2}]);
    let mut help = scope;
    help["help"] = json!(if mac {
        "New Tab (⌘T)"
    } else {
        "New Tab (Ctrl+T)"
    });
    help["accelerator"] = json!(if mac { "" } else { "Ctrl+T" });
    frame["content"]["counts"] = counts;
    frame["content"]["new_tab_help"] = help;
}

pub(super) fn decorated(host: Host, revision: u64) -> Value {
    let mut data = combined(revision);
    data["content"]["commands"] = Value::Null;
    data["content"]["heading"] = heading();
    decorate(&mut data, host);
    data
}

#[test]
fn independent_decorations_withdraw_without_rebinding_rows_page_or_find() {
    for host in [Host::Mac, Host::Windows] {
        let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
        aven_desktop_view::mount_window_with_page(&mut ui, WINDOW.into(), host).unwrap();
        let page = ui.inspect().into_iter().find(|n| n.kind == 9).unwrap().id;
        let mut retained = None;
        for (revision, badge, help) in [
            (1, true, true),
            (2, true, false),
            (3, false, true),
            (4, false, false),
        ] {
            let mut data = decorated(host, revision);
            let fields = data["content"].as_object_mut().unwrap();
            if !badge {
                fields.remove("counts");
            }
            if !help {
                fields.remove("new_tab_help");
            }
            assert!(send(&mut ui, &data));
            let ids = ["New Tab", "Essential Mail", "Find in page"].map(|name| node(&ui, name).id);
            assert_eq!(*retained.get_or_insert(ids), ids);
            assert_eq!(node(&ui, "Find in page").text, "seed");
            assert!(ui.inspect().iter().any(|n| n.id == page && n.kind == 9));
            decoration_updates::check(&mut ui, host, ids[0], badge, help);
            assert!(!send(&mut ui, &decorated(host, 1)));
            assert_eq!(page_updates(&mut ui, page), (vec![], vec![]));
            assert_eq!(node(&ui, "New Tab").id, ids[0]);
        }
        let [button, tile, _] = retained.unwrap();
        assert_eq!(event(&mut ui, button, 0, ""), 1);
        assert_eq!(
            drain(&mut ui),
            [
                json!({"version":1,"window":WINDOW,"space":SPACE,"revision":4,
            "kind":"sidebar","payload":format!("1|{WINDOW}|{SPACE}|{TOKEN}|new")})
            ]
        );
        assert!(send(&mut ui, &decorated(host, 5)));
        assert!(send(&mut ui, &clear(6)));
        assert_eq!(event(&mut ui, button, 0, ""), 0);
        assert_eq!(event(&mut ui, tile, 0, ""), 0);
        assert!(drain(&mut ui).is_empty());
    }
}

#[test]
fn invalid_current_decoration_revokes_the_entire_window() {
    for host in [Host::Mac, Host::Windows] {
        for name in ["counts", "new_tab_help"] {
            for (field, value) in [
                ("revision", json!(1)),
                ("window", json!(OTHER)),
                ("presentation", json!(OTHER)),
                ("space", json!(OTHER)),
                (
                    "style",
                    json!(if matches!(host, Host::Mac) {
                        "windows"
                    } else {
                        "mac"
                    }),
                ),
                ("", Value::Null),
                ("", json!([])),
            ] {
                let mut ui = integrated(host);
                assert!(send(&mut ui, &decorated(host, 1)));
                let mut data = decorated(host, 2);
                let grant = &mut data["content"][name];
                if field.is_empty() {
                    *grant = value;
                } else {
                    grant[field] = value;
                }
                assert!(!send(&mut ui, &data));
                assert!(ui
                    .inspect()
                    .iter()
                    .all(|n| n.label.is_empty() && n.text.is_empty()));
                assert!(!send(&mut ui, &decorated(host, 2)));
            }
        }
    }
}

#[test]
fn only_a_trusted_placement_can_style_a_headerless_sidebar() {
    for host in [Host::Mac, Host::Windows] {
        let mut data = decorated(host, 1);
        let fields = data["content"].as_object_mut().unwrap();
        fields.remove("heading");
        let mut ui = integrated(host);
        assert!(send(&mut ui, &data));
        let button = node(&ui, "New Tab").id;
        decoration_updates::check(&mut ui, host, button, true, true);
        data["content"].as_object_mut().unwrap().remove("toolbar");
        assert!(!send(&mut mount(WINDOW), &data));
    }
}
