use super::*;
use eidos::{Frame, Frames, UiSize};
use std::collections::HashMap;

type Geometry = HashMap<u32, Frame>;

unsafe extern "C" fn measure(_: *mut std::ffi::c_void, _: u32, _: f32, _: f32) -> UiSize {
    UiSize {
        width: 76.,
        height: 24.,
    }
}

fn layout(ui: &mut Ui, size: (f32, f32), geometry: &mut Geometry) {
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

fn find_panel(ui: &Ui, row: u32) -> u32 {
    ui.inspect()
        .into_iter()
        .find(|n| n.parent == Some(row))
        .unwrap()
        .id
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
        let row = layer(&ui, slot, find);
        let a = find_panel(&ui, row);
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
        for id in [row, a, b] {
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
        let row = layer(&ui, slot, find);
        let panel = find_panel(&ui, row);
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
