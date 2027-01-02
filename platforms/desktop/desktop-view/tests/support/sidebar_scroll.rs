use super::{
    overlays::{layout, Geometry},
    *,
};

fn snapshot(host: Host, revision: u64, count: usize) -> Value {
    let mut frame = decorations::decorated(host, revision);
    frame["content"]["footer"] = json!({
        "style":if matches!(host,Host::Mac) {"mac"} else {"windows"},
        "width":320,"right":false,"downloadsLabel":"Downloads","newTabOnly":false,
        "spaces":[{"id":SPACE,"icon":"\u{F042}","label":"Space Work"}]
    });
    let rows = frame["content"]["sidebar"]["rows"].as_array_mut().unwrap();
    rows.truncate(1);
    rows.extend([json!({"divider":{}}), json!({"newTab":{}})]);
    for i in 1..=count {
        rows.push(json!({"regular":{"tab":{"id":format!("AAAAAAAA-BBBB-CCCC-DDDD-00000011{i:04}"),"title":format!("Page {i}"),"active":false,"selected":false}}}));
    }
    frame
}

pub(super) fn scroller(ui: &Ui, id: u32) -> Option<u32> {
    let nodes = ui.inspect();
    let mut current = id;
    loop {
        let n = nodes.iter().find(|n| n.id == current)?;
        if n.kind == 6 {
            return Some(current);
        }
        current = n.parent?;
    }
}

#[test]
fn long_sidebar_scrolls_only_rows_and_keeps_footer_in_bounds() {
    for host in [Host::Mac, Host::Windows] {
        for page in [false, true] {
            let mut ui = if page {
                let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
                aven_desktop_view::mount_window_with_page(&mut ui, WINDOW.into(), host).unwrap();
                ui
            } else {
                integrated(host)
            };
            assert!(send(&mut ui, &snapshot(host, 1, 2)));
            let stable = |ui: &Ui| {
                [
                    "Essential Mail",
                    "Research",
                    "New Tab",
                    "Page 1",
                    "Find in page",
                ]
                .map(|l| node(ui, l).id)
            };
            let controls = stable(&ui);
            let [tile, title, new_tab, first, find] = controls;
            let list = scroller(&ui, first).unwrap();
            assert_eq!(scroller(&ui, new_tab), Some(list));
            assert_eq!(scroller(&ui, tile), None);
            assert_eq!(scroller(&ui, title), None);
            let mut bounds = Geometry::new();
            layout(&mut ui, (900., 700.), &mut bounds);
            let short = node(&ui, "Downloads").id;
            let back = back_button(&ui);
            let page = ui.inspect().into_iter().find(|n| n.kind == 9).map(|n| n.id);
            let baseline = |g: &Geometry| (g[&back], g[&find], page.map(|id| g[&id]));
            let original = baseline(&bounds);
            let y = bounds[&short].y;
            assert!(send(&mut ui, &snapshot(host, 2, 64)));
            let footer = node(&ui, "Downloads").id;
            let last = node(&ui, "Page 64").id;
            assert_eq!(scroller(&ui, footer), None);
            assert_eq!(scroller(&ui, last), Some(list));
            let mut heights = vec![];
            for size in [(900., 700.), (760., 520.), (900., 700.)] {
                layout(&mut ui, size, &mut bounds);
                assert_eq!(stable(&ui), controls);
                if size.0 == 900. {
                    assert_eq!(original, baseline(&bounds));
                    assert_eq!(bounds[&footer].y, y);
                }
                let view = bounds[&list];
                let edge = bounds[&footer];
                assert!(view.y >= bounds[&title].y + bounds[&title].height);
                assert!(view.height > 0. && view.y + view.height <= edge.y);
                assert!(edge.y + edge.height <= size.1 && edge.y > size.1 - 60.);
                assert!(bounds[&last].y - bounds[&first].y > view.height);
                heights.push(view.height);
            }
            assert!(heights[0] > heights[1] && heights[0] == heights[2]);
            let mut plain = snapshot(host, 3, 2);
            plain["content"].as_object_mut().unwrap().remove("footer");
            assert!(send(&mut ui, &plain));
            assert_eq!(event(&mut ui, footer, 0, ""), 0);
            assert_eq!(event(&mut ui, last, 0, ""), 0);
            assert_eq!(stable(&ui), controls);
            layout(&mut ui, (900., 700.), &mut bounds);
            assert!(bounds[&list].height > 0. && bounds[&first].width > 0.);
            assert_eq!(event(&mut ui, first, 0, ""), 1);
            let actions = drain(&mut ui);
            assert_eq!(actions.len(), 1);
            assert_eq!(actions[0]["kind"], "sidebar");
            assert_eq!(actions[0]["revision"], 3);
            assert!(send(&mut ui, &clear(4)));
            assert_eq!(event(&mut ui, first, 0, ""), 0);
            assert!(drain(&mut ui).is_empty());
        }
    }
}

#[test]
fn ungranted_and_consumed_footers_leave_long_lists_bounded() {
    for host in [Host::Mac, Host::Windows] {
        for page in [false, true] {
            let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
            if page {
                aven_desktop_view::mount_window_with_page(&mut ui, WINDOW.into(), host).unwrap();
            } else {
                mount_window_with_toolbar(&mut ui, WINDOW.into(), host).unwrap();
            }
            let plain = |revision, count| {
                let mut data = snapshot(host, revision, count);
                data["content"].as_object_mut().unwrap().remove("footer");
                data
            };
            assert!(send(&mut ui, &plain(1, 64)));
            let stable = |ui: &Ui| {
                (
                    ["Research", "Find in page", "Page 1", "Page 64"].map(|s| node(ui, s).id),
                    back_button(ui),
                    ui.inspect().iter().find(|n| n.kind == 9).map(|n| n.id),
                )
            };
            let controls = stable(&ui);
            let [title, find, first, last] = controls.0;
            let list = scroller(&ui, first).unwrap();
            let mut bounds = Geometry::new();
            let verify = |ui: &mut Ui, bounds: &mut Geometry| {
                assert_eq!(stable(ui), controls);
                assert!(ui.inspect().iter().all(|n| n.label != "Downloads"));
                assert_eq!(node(ui, "Find in page").text, "seed");
                layout(ui, (900., 700.), bounds);
                let view = bounds[&list];
                assert!(
                    view.height > 0. && view.y + view.height <= 700.,
                    "unbounded list {view:?}"
                );
                assert!(bounds[&last].y - bounds[&first].y > view.height);
                assert!(bounds[&title].y + bounds[&title].height <= view.y);
                (
                    view,
                    bounds[&title],
                    bounds[&find],
                    bounds[&controls.1],
                    controls.2.map(|id| bounds[&id]),
                )
            };
            let initial = verify(&mut ui, &mut bounds);
            assert!(send(&mut ui, &snapshot(host, 2, 64)));
            layout(&mut ui, (900., 700.), &mut bounds);
            assert!(bounds[&list].height < initial.0.height);
            let download = node(&ui, "Downloads").id;
            assert_eq!(event(&mut ui, download, 0, ""), 1);
            let events = drain(&mut ui);
            assert_eq!(events.len(), 1);
            assert_eq!(events[0]["kind"], "footer");
            assert_eq!(initial, verify(&mut ui, &mut bounds));
            assert!(send(&mut ui, &snapshot(host, 3, 64)));
            layout(&mut ui, (900., 700.), &mut bounds);
            assert!(send(&mut ui, &plain(4, 64)));
            assert_eq!(initial, verify(&mut ui, &mut bounds));
            assert!(send(&mut ui, &plain(5, 2)));
            layout(&mut ui, (900., 700.), &mut bounds);
            assert!(bounds[&list].height < initial.0.height);
            assert!(bounds[&list].height >= bounds[&first].height * 2.);
        }
    }
}
