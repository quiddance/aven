use super::*;
use eidos::{Frame, Frames, UiSize};
use std::collections::HashMap;

pub(super) type Geometry = HashMap<u32, Frame>;

unsafe extern "C" fn measure(_: *mut std::ffi::c_void, _: u32, _: f32, _: f32) -> UiSize {
    UiSize {
        width: 76.,
        height: 24.,
    }
}

pub(super) fn layout(ui: &mut Ui, size: (f32, f32), geometry: &mut Geometry) {
    layout_with(ui, size, geometry, measure);
}

fn layout_with(ui: &mut Ui, size: (f32, f32), geometry: &mut Geometry, measure: eidos::Measure) {
    assert!(drain(ui).is_empty());
    let mut frames = Frames::default();
    // SAFETY: copy changed frames before another call on the owned synthetic UI.
    unsafe {
        assert_eq!(
            eidos::eidos_ui_layout(
                ui,
                size.0,
                size.1,
                Some(measure),
                std::ptr::null_mut(),
                &mut frames
            ),
            1
        );
        for index in 0..frames.len {
            let f = *frames.data.add(index);
            geometry.insert(f.id, f);
        }
    }
}

fn layer(ui: &Ui, slot: u32, control: u32) -> u32 {
    let nodes = ui.inspect();
    let parent = |id| nodes.iter().find(|n| n.id == id).unwrap().parent.unwrap();
    let mut child = control;
    while parent(child) != parent(slot) {
        child = parent(child);
    }
    child
}

#[test]
fn page_geometry_is_independent_of_both_transient_controls() {
    for host in [Host::Mac, Host::Windows] {
        let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
        aven_desktop_view::mount_window_with_page(&mut ui, WINDOW.into(), host).unwrap();
        let slot = ui.inspect().into_iter().find(|n| n.kind == 9).unwrap().id;
        let sizes = [(1200., 800.), (720., 500.)];
        let mut geometry = Geometry::new();
        assert!(send(&mut ui, &page_frame(1, 7)));
        let back = back_button(&ui);
        let baseline = sizes.map(|size| {
            layout(&mut ui, size, &mut geometry);
            (geometry[&slot], geometry[&back])
        });
        let mut open = combined(2);
        open["content"]["commands"]["opening"] = json!(2);
        open["content"]["find"]["state"]["replace_query"] = json!("seed");
        assert!(send(&mut ui, &open));
        assert!(shield(&ui).is_none());
        let find = node(&ui, "Find in page").id;
        let command = node(&ui, "New Document").id;
        let a = layer(&ui, slot, find);
        let b = layer(&ui, slot, command);
        for (size, (page, toolbar)) in sizes.into_iter().zip(baseline) {
            layout(&mut ui, size, &mut geometry);
            assert_eq!(geometry[&slot], page);
            assert_eq!(geometry[&back], toolbar);
            let search = geometry[&a];
            let results = geometry[&b];
            assert_eq!(results.x * 2. + results.width, page.x * 2. + page.width);
            assert_eq!(results.y * 2. + results.height, page.y * 2. + page.height);
            assert!(search.width < page.width && results.width < page.width);
            assert_eq!(search.width, page.width.min(360.));

            assert_eq!(search.y, page.y);
            assert_eq!(search.x + search.width, page.x + page.width);
            assert!(results.y >= search.y + search.height);
            for item in [search, results, geometry[&find], geometry[&command]] {
                assert!(item.width > 0. && item.height > 0.);
                assert!(item.x >= page.x && item.y >= page.y);
                assert!(
                    item.x + item.width <= page.x + page.width
                        && item.y + item.height <= page.y + page.height
                );
            }
        }
        assert_eq!(event(&mut ui, find, 1, "edit"), 1);
        assert_eq!(event(&mut ui, command, 0, ""), 1);
        let events = drain(&mut ui);
        assert_eq!(events[0]["kind"], "find");
        assert_eq!(events[1]["kind"], "commands");
        assert!(send(&mut ui, &page_frame(3, 7)));
        for (size, (page, toolbar)) in sizes.into_iter().zip(baseline) {
            layout(&mut ui, size, &mut geometry);
            assert_eq!(geometry[&slot], page);
            assert_eq!(geometry[&back], toolbar);
        }
        for id in [a, b] {
            assert_eq!(geometry[&id].height, 0.);
        }
        assert_eq!(event(&mut ui, find, 1, "late"), 0);
        assert_eq!(event(&mut ui, command, 0, ""), 0);
    }
}

#[test]
fn small_intrinsic_editor_grows_and_shrinks_with_the_page() {
    unsafe extern "C" fn small(_: *mut std::ffi::c_void, _: u32, _: f32, _: f32) -> UiSize {
        UiSize {
            width: 8.,
            height: 16.,
        }
    }
    for host in [Host::Mac, Host::Windows] {
        let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
        aven_desktop_view::mount_window_with_page(&mut ui, WINDOW.into(), host).unwrap();
        let slot = ui.inspect().into_iter().find(|n| n.kind == 9).unwrap().id;
        let mut open = combined(1);
        open["content"]["commands"] = Value::Null;
        assert!(send(&mut ui, &open));
        let find = node(&ui, "Find in page").id;
        let panel = layer(&ui, slot, find);
        let mut geometry = Geometry::new();
        for width in [1200., 400., 1300.] {
            layout_with(&mut ui, (width, 700.), &mut geometry, small);
            let page = geometry[&slot];
            let field = geometry[&find];
            let bounds = geometry[&panel];
            assert_eq!(page.width < 360., width == 400.);
            assert_eq!(bounds.width, page.width.min(360.));
            assert_eq!(bounds.x + bounds.width, page.x + page.width);
            assert!(field.x >= bounds.x && field.x + field.width <= bounds.x + bounds.width);
            assert!(field.width >= 100.);
        }
    }
}

fn shield(ui: &Ui) -> Option<u32> {
    let mut ids = ui
        .inspect()
        .into_iter()
        .filter(|n| n.kind == 22)
        .map(|n| n.id);
    let first = ids.next();
    assert!(ids.next().is_none());
    first
}

#[test]
fn command_shield_tracks_only_its_opening_and_keeps_find_mounted() {
    for host in [Host::Mac, Host::Windows] {
        let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
        aven_desktop_view::mount_window_with_command_overlay(&mut ui, WINDOW.into(), host).unwrap();
        let page = ui.inspect().into_iter().find(|n| n.kind == 9).unwrap().id;
        assert!(send(&mut ui, &combined(1)));
        let first = shield(&ui).unwrap();
        let find = node(&ui, "Find in page").id;
        let command = node(&ui, "New Document").id;
        assert!(layer(&ui, page, find) < layer(&ui, page, first));
        assert!(layer(&ui, page, first) < layer(&ui, page, command));
        let mut geometry = Geometry::new();
        for size in [(1200., 800.), (720., 500.)] {
            layout(&mut ui, size, &mut geometry);
            assert_eq!(
                geometry[&first],
                Frame {
                    id: first,
                    ..geometry[&page]
                }
            );
        }
        assert_eq!(event(&mut ui, command, 0, ""), 1);
        assert_eq!(drain(&mut ui)[0]["kind"], "commands");
        assert!(send(&mut ui, &combined(2)));
        assert_eq!(shield(&ui), Some(first));
        for _ in 0..2 {
            assert_eq!(event(&mut ui, first, 0, ""), 1);
        }
        let expected = |revision, opening, rows| {
            json!({
                "kind":"dismiss","payload":format!("1|{OPEN}|{opening}|{rows}"),
                "revision":revision,"space":SPACE,"version":1,"window":WINDOW
            })
        };
        assert_eq!(drain(&mut ui), [expected(2, 1, 2)]);
        assert!(send(&mut ui, &combined(3)));
        layout(&mut ui, (1200., 800.), &mut geometry);
        assert_eq!(
            geometry[&first],
            Frame {
                id: first,
                ..geometry[&page]
            }
        );
        assert_eq!(event(&mut ui, first, 0, ""), 1);
        assert!(drain(&mut ui).is_empty());
        let mut closed = combined(4);
        closed["content"]["commands"] = Value::Null;
        assert!(send(&mut ui, &closed));
        assert_eq!(shield(&ui), None);
        let mut next = combined(5);
        next["content"]["commands"]["opening"] = json!(5);
        next["content"]["commands"]["revision"] = json!(1);
        next["content"]["commands"]["state"]["revision"] = json!(1);
        assert!(send(&mut ui, &next));
        let second = shield(&ui).unwrap();
        assert_ne!(second, first);
        assert_eq!(event(&mut ui, first, 0, ""), 0);
        assert_eq!(event(&mut ui, second, 0, ""), 1);
        assert_eq!(drain(&mut ui), [expected(5, 5, 1)]);
        assert_eq!(node(&ui, "Find in page").id, find);
        assert_eq!(node(&ui, "Find in page").text, "seed");
        assert!(send(&mut ui, &clear(6)));
        assert_eq!(shield(&ui), None);
        assert_eq!(event(&mut ui, second, 0, ""), 0);
    }
}

const MAC_SEARCH: &str = "Search or enter a URL (⌘T)";
const SEARCH: &str = "Search or enter a URL";

fn empty_frame(n: u64, width: u16) -> Value {
    let mut f = page_frame(n, 7);
    f["content"]["toolbar"]["navigation"] = Value::Null;
    f["content"]["toolbar"]["address"]["label"] = json!("Search or Enter URL…");
    f["content"]["sidebar"]["rows"] = json!([{"divider":{}},{"newTab":{}}]);
    f["content"]["empty"] = json!({"title":MAC_SEARCH,"width":width});
    f
}

fn empty_ui(host: Host) -> Ui {
    let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
    aven_desktop_view::mount_window_with_command_overlay(&mut ui, WINDOW.into(), host).unwrap();
    ui
}

#[test]
fn empty_search_uses_one_scoped_action_per_accepted_frame() {
    for (host, name) in [(Host::Mac, MAC_SEARCH), (Host::Windows, SEARCH)] {
        let mut ui = empty_ui(host);
        let first = empty_frame(1, 720);
        assert!(send(&mut ui, &first));
        let id = node(&ui, name).id;
        assert_eq!(
            ui.inspect()
                .iter()
                .any(|n| n.text == "A little room to explore."),
            matches!(host, Host::Mac)
        );
        assert_eq!(event(&mut ui, id, 0, ""), 1);
        event(&mut ui, id, 0, "");
        assert_eq!(
            drain(&mut ui),
            [json!({"version":1,"window":WINDOW,"space":SPACE,
            "revision":1,"kind":"empty","payload":TOKEN})]
        );
        let mut next = empty_frame(2, 200);
        next["content"]["sidebar_token"] = json!(OTHER);
        assert!(send(&mut ui, &next));
        let fresh = node(&ui, name).id;
        assert_ne!(fresh, id);
        assert!(!send(&mut ui, &first));
        assert_eq!(event(&mut ui, id, 0, ""), 0);
        assert_eq!(event(&mut ui, fresh, 0, ""), 1);
        assert_eq!(
            drain(&mut ui),
            [json!({"version":1,"window":WINDOW,"space":SPACE,
            "revision":2,"kind":"empty","payload":OTHER})]
        );
        assert!(send(&mut ui, &page_frame(3, 8)));
        assert!(!ui.inspect().iter().any(|n| n.label == name));
        assert_eq!(event(&mut ui, fresh, 0, ""), 0);
        assert!(drain(&mut ui).is_empty());
    }
}

#[test]
fn empty_search_is_centered_in_the_mac_page_and_raised_on_windows() {
    for (host, title, ratio) in [(Host::Mac, MAC_SEARCH, 0.5), (Host::Windows, SEARCH, 0.43)] {
        let mut ui = empty_ui(host);
        assert!(send(&mut ui, &empty_frame(1, 640)));
        let slot = ui.inspect().into_iter().find(|n| n.kind == 9).unwrap().id;
        let button = node(&ui, title).id;
        let holder = layer(&ui, slot, button);
        let mut geometry = Geometry::new();
        for size in [(1000., 730.), (920., 460.)] {
            layout(&mut ui, size, &mut geometry);
            let area = geometry[&holder];
            let control = geometry[&button];
            assert!(area.height > 300.);
            assert!((control.x + control.width / 2. - area.x - area.width / 2.).abs() <= 1.);
            if matches!(host, Host::Windows) {
                assert_eq!((control.width, control.height), (520., 52.));
                assert!((control.y + 26. - area.y - ratio * area.height).abs() <= 1.);
            } else {
                let label = ui
                    .inspect()
                    .into_iter()
                    .find(|n| n.text == "A little room to explore.")
                    .unwrap();
                assert!(
                    ((geometry[&label.id].y + control.y + control.height) / 2.
                        - area.y
                        - ratio * area.height)
                        .abs()
                        <= 1.
                );
            }
        }
    }
}

#[test]
fn windows_empty_search_keeps_its_name_and_compacts_at_the_field_boundaries() {
    for (width, text) in [
        (33, ""),
        (151, ""),
        (152, "Search"),
        (271, "Search"),
        (272, SEARCH),
        (65535, SEARCH),
    ] {
        let mut ui = empty_ui(Host::Windows);
        assert!(send(&mut ui, &empty_frame(1, width)));
        let id = node(&ui, SEARCH).id;
        let children = ui
            .inspect()
            .into_iter()
            .filter(|n| n.parent == Some(id))
            .map(|n| n.text)
            .collect::<Vec<_>>();
        let mut expected = vec!["\u{F132}"];
        if !text.is_empty() {
            expected.push(text);
        }
        assert_eq!(children, expected);
        let mut geometry = Geometry::new();
        layout(&mut ui, (900., 700.), &mut geometry);
        assert_eq!(geometry[&id].width, f32::from((width - 32).min(520)));
        assert_eq!(geometry[&id].height, 52.);
    }
}

#[test]
fn malformed_or_incompatible_empty_frames_retire_the_control() {
    assert!(!send(&mut integrated(Host::Mac), &empty_frame(1, 500)));
    let mut bad = vec![
        Value::Null,
        json!([MAC_SEARCH, 500]),
        json!({}),
        json!({"title":"X","width":90,"other":0}),
        json!({"title":" ","width":500}),
        json!({"title":"X\n","width":500}),
    ];
    for width in [json!(32), json!(65536), json!(150.5), json!("300")] {
        bad.push(json!({"title":"X","width":width}));
    }
    let mut invalid = bad
        .into_iter()
        .map(|data| {
            let mut frame = empty_frame(2, 500);
            frame["content"]["empty"] = data;
            frame
        })
        .collect::<Vec<_>>();
    for key in ["commands", "find", "focus_page", "toolbar", "sidebar"] {
        let mut frame = empty_frame(2, 500);
        frame["content"][key] = if key == "focus_page" {
            json!(7)
        } else {
            combined(2)["content"][key].clone()
        };
        invalid.push(frame);
    }
    for f in invalid {
        let mut ui = empty_ui(Host::Mac);
        assert!(send(&mut ui, &empty_frame(1, 500)));
        let id = node(&ui, MAC_SEARCH).id;
        assert!(!send(&mut ui, &f));
        assert_eq!(event(&mut ui, id, 0, ""), 0);
        assert!(drain(&mut ui).is_empty());
    }
}
