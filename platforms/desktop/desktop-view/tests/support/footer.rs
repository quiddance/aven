use super::*;

pub(super) fn footer(host: Host, revision: u64) -> Value {
    let mut frame = decorations::decorated(host, revision);
    frame["content"]["footer"] = json!({
        "style": if matches!(host,Host::Mac) {"mac"} else {"windows"},
        "width":320, "right":false, "downloadsLabel":"Downloads","newTabOnly":false,
        "spaces":[{"id":SPACE,"label":"Space Work","icon":"\u{F042}"},
                  {"id":OTHER,"label":"Space Home","icon":"\u{F04D}"}]
    });
    frame
}

#[test]
fn choices_use_current_presentation_once_and_withdraw_on_other_actions() {
    for host in [Host::Mac, Host::Windows] {
        let mac = matches!(host, Host::Mac);
        let mut ui = integrated(host);
        let labels = ["Downloads", "Space Home", "Create New", "Space Work"];
        let actions = [
            if mac {
                "libraryDownloads".into()
            } else {
                "downloads".into()
            },
            format!("select|{OTHER}"),
            "create".into(),
            format!("select|{SPACE}"),
        ];
        for (index, (label, action)) in labels.into_iter().zip(actions).enumerate() {
            let rev = index as u64 + 1;
            let data = footer(host, rev);
            assert!(send(&mut ui, &data));
            let id = node(&ui, label).id;
            let other = node(&ui, "Create New").id;
            assert!(!send(&mut ui, &data));
            eidos::batch(|| {
                assert_eq!(event(&mut ui, id, 0, ""), 1);
                event(&mut ui, other, 0, "");
            });
            assert_eq!(
                drain(&mut ui),
                [
                    json!({"version":1,"window":WINDOW,"space":SPACE,"revision":rev,
                "kind":"footer","payload":format!("1|{WINDOW}|{SPACE}|{TOKEN}|{action}")})
                ]
            );
            assert!(ui.inspect().iter().all(|n| n.label != "Downloads"));
        }
        assert!(send(&mut ui, &footer(host, 5)));
        let id = node(&ui, "Downloads").id;
        let tab = node(&ui, "Regular").id;
        eidos::batch(|| {
            assert_eq!(event(&mut ui, tab, 0, ""), 1);
            event(&mut ui, id, 0, "");
        });
        let events = drain(&mut ui);
        assert_eq!(events.len(), 1);
        assert_eq!(events[0]["kind"], "sidebar");
    }
}

#[test]
fn footer_fits_beside_native_page_and_retires_while_find_and_sidebar_survive() {
    for host in [Host::Mac, Host::Windows] {
        for right in [false, true] {
            let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
            aven_desktop_view::mount_window_with_page(&mut ui, WINDOW.into(), host).unwrap();
            let mut data = footer(host, 1);
            data["content"]["footer"]["right"] = json!(right);
            data["content"]["footer"]["spaces"][0]["label"] = json!("w".repeat(4096));
            assert!(send(&mut ui, &data));
            assert!(drain(&mut ui).is_empty());
            let page = ui.inspect().into_iter().find(|n| n.kind == 9).unwrap().id;
            let address = node(
                &ui,
                if matches!(host, Host::Mac) {
                    "Address bar"
                } else {
                    "example.test"
                },
            )
            .id;
            let ids = ["New Tab", "Find in page"].map(|l| node(&ui, l).id);
            let first = node(&ui, "Downloads").id;
            let other = node(&ui, "Create New").id;
            let frames = layout(&mut ui, 900., 700.);
            let bounds = |id| frames.iter().find(|f| f.id == id).unwrap();
            let (left, right) = if right {
                (other, first)
            } else {
                (first, other)
            };
            assert_eq!((bounds(page).x, bounds(page).width), (320., 580.));
            assert_eq!(bounds(left).x, 12.);
            assert_eq!(bounds(right).x + bounds(right).width, 308.);
            assert!(bounds(left).y >= bounds(ids[0]).y + bounds(ids[0]).height);
            assert!(bounds(left).y + bounds(left).height <= 700.);
            assert!(bounds(address).y + bounds(address).height <= bounds(page).y);
            assert!(bounds(address).x + bounds(address).width <= 900.);
            assert!(send(&mut ui, &footer(host, 2)));
            assert_eq!(event(&mut ui, first, 0, ""), 0);
            let second = node(&ui, "Downloads").id;
            assert!(send(&mut ui, &decorations::decorated(host, 3)));
            assert_eq!(event(&mut ui, second, 0, ""), 0);
            assert_eq!(["New Tab", "Find in page"].map(|l| node(&ui, l).id), ids);
            assert_eq!(node(&ui, "Find in page").text, "seed");
            assert!(ui.inspect().iter().any(|n| n.id == page));
            assert!(send(&mut ui, &footer(host, 4)));
            let last = node(&ui, "Space Home").id;
            assert!(send(&mut ui, &clear(5)));
            assert_eq!(event(&mut ui, last, 0, ""), 0);
            assert!(drain(&mut ui).is_empty());
        }
    }
}

#[test]
fn require_fitting_choices_including_gaps_and_preserve_page_at_minimum_window_size() {
    for (host, count, width) in [(Host::Mac, 5, 292), (Host::Windows, 6, 288)] {
        let mut ui = Ui::new("Window", "space.aven.synthetic", 560., 520.);
        aven_desktop_view::mount_window_with_page(&mut ui, WINDOW.into(), host).unwrap();
        let data = |revision, width| {
            let mut frame = footer(host, revision);
            let grant = &mut frame["content"]["footer"];
            grant["width"] = json!(width);
            for index in 2..count {
                grant["spaces"].as_array_mut().unwrap().push(json!({
                    "id":format!("AAAAAAAA-BBBB-CCCC-DDDD-00000000009{index}"),
                    "label":format!("Space {index}"),"icon":"\u{F042}"
                }));
            }
            frame
        };
        assert!(send(&mut ui, &data(1, width)));
        assert!(drain(&mut ui).is_empty());
        let frames = layout(&mut ui, 560., 520.);
        let bounds = |name| {
            let id = node(&ui, name).id;
            frames.iter().find(|f| f.id == id).unwrap()
        };
        let start = bounds("Downloads");
        let end = bounds("Create New");
        let first = bounds("Space Work");
        let last_name = format!("Space {}", count - 1);
        let last = bounds(&last_name);
        let gap = if matches!(host, Host::Mac) { 12. } else { 0. };
        for control in [start, first, last, end] {
            assert_eq!((control.width, control.height), (28., 28.));
        }
        let sidebar = width as f32;
        assert_eq!(first.x - start.x - start.width, gap);
        assert_eq!(end.x - last.x - last.width, gap);
        assert_eq!(end.x + end.width, sidebar - 12.);
        let page = ui.inspect().into_iter().find(|n| n.kind == 9).unwrap().id;
        assert_eq!(
            frames.iter().find(|f| f.id == page).unwrap().width,
            560. - sidebar
        );
        for label in ["Find in page", "Find Previous", "Find Next", "Close Find"] {
            let field = bounds(label);
            assert!(field.width > 0. && field.x >= sidebar && field.x + field.width <= 560.);
        }
        assert!(!send(&mut ui, &data(2, width - 1)));
        assert_eq!(event(&mut ui, last.id, 0, ""), 0);
        assert!(drain(&mut ui).is_empty());
    }
}

#[test]
fn default_sidebar_preserves_find_at_the_minimum_page_width() {
    for host in [Host::Mac, Host::Windows] {
        let mut ui = Ui::new("Window", "space.aven.synthetic", 560., 520.);
        aven_desktop_view::mount_window_with_page(&mut ui, WINDOW.into(), host).unwrap();
        assert!(send(&mut ui, &footer(host, 1)));
        let frames = layout(&mut ui, 560., 520.);
        let page = ui.inspect().into_iter().find(|n| n.kind == 9).unwrap().id;
        let bounds = |id| frames.iter().find(|f| f.id == id).unwrap();
        assert_eq!((bounds(page).x, bounds(page).width), (320., 240.));
        for label in ["Find in page", "Find Previous", "Find Next", "Close Find"] {
            let field = bounds(node(&ui, label).id);
            assert!(field.width > 0. && field.x >= 320. && field.x + field.width <= 560.);
        }
        let mut wider = footer(host, 2);
        wider["content"]["footer"]["width"] = json!(321);
        assert!(!send(&mut ui, &wider));
        assert!(drain(&mut ui).is_empty());
    }
}

#[test]
fn malformed_or_unscoped_footer_retires_the_whole_current_frame() {
    for host in [Host::Mac, Host::Windows] {
        let good = footer(host, 1);
        let base = &good["content"]["footer"];
        let choice = &base["spaces"][0];
        let mut cases = vec![Value::Null, json!([])];
        for (key, value) in [
            (
                "style",
                json!(if matches!(host, Host::Mac) {
                    "windows"
                } else {
                    "mac"
                }),
            ),
            ("width", json!(255)),
            ("width", json!(481)),
            ("width", json!(300.5)),
            ("newTabOnly", json!(true)),
            ("downloadsLabel", json!("  ")),
            ("downloadsLabel", json!("a\nb")),
            ("spaces", json!([])),
            ("spaces", json!([base["spaces"][1]])),
            ("spaces", json!([choice, choice])),
            ("spaces", json!([[SPACE, "Space", "\u{F042}"]])),
            ("spaces", json!(vec![choice; 33])),
            ("selected", json!(OTHER)),
        ] {
            let mut grant = base.clone();
            grant[key] = value;
            cases.push(grant);
        }
        for (key, value) in [
            ("icon", json!("x")),
            ("icon", json!("\u{F042}x")),
            ("label", json!("a\u{2028}b")),
            ("label", json!("a".repeat(4097))),
            ("id", json!(OTHER.to_lowercase())),
        ] {
            let mut grant = base.clone();
            grant["spaces"][1][key] = value;
            cases.push(grant);
        }
        let mut mismatch = base.clone();
        mismatch["spaces"][0]["icon"] = json!("\u{F04D}");
        cases.push(mismatch);
        for grant in cases {
            let mut ui = integrated(host);
            assert!(send(&mut ui, &good));
            let old = node(&ui, "Space Home").id;
            let mut bad = footer(host, 2);
            bad["content"]["footer"] = grant;
            assert!(!send(&mut ui, &bad));
            assert_eq!(event(&mut ui, old, 0, ""), 0);
            assert!(ui
                .inspect()
                .iter()
                .all(|n| n.label.is_empty() && n.text.is_empty()));
            assert!(drain(&mut ui).is_empty());
        }
        let mut ui = integrated(host);
        let mut missing = good.clone();
        missing["content"]
            .as_object_mut()
            .unwrap()
            .remove("heading");
        assert!(!send(&mut ui, &missing));
        let mut overlay = good.clone();
        overlay["content"]["commands"] = combined(1)["content"]["commands"].take();
        assert!(!send(&mut integrated(host), &overlay));
        let mut plain = mount(WINDOW);
        let mut missing = good.clone();
        missing["content"]
            .as_object_mut()
            .unwrap()
            .remove("toolbar");
        assert!(!send(&mut plain, &missing));
    }
}

#[test]
fn narrow_window_declines_or_retires_footer_instead_of_clipping_find() {
    for host in [Host::Mac, Host::Windows] {
        let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
        aven_desktop_view::mount_window_with_page(&mut ui, WINDOW.into(), host).unwrap();
        let wide = |revision| {
            let mut data = footer(host, revision);
            data["content"]["footer"]["width"] = json!(480);
            data
        };
        assert!(send(&mut ui, &wide(1)));
        let old = node(&ui, "Space Home").id;
        let find = node(&ui, "Find in page").id;
        assert!(drain(&mut ui).is_empty());
        layout(&mut ui, 560., 520.);
        assert_eq!(event(&mut ui, old, 0, ""), 0);
        assert!(drain(&mut ui).is_empty());
        assert_eq!(node(&ui, "Find in page").id, find);
        layout(&mut ui, 900., 700.);
        assert!(ui.inspect().iter().all(|n| n.label != "Downloads"));
        layout(&mut ui, 560., 520.);
        assert!(!send(&mut ui, &wide(2)));
    }
}
