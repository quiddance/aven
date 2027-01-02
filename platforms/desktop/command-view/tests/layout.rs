use aven_command_view::{Action, CommandEditor, EditorInput, EditorPlatform};
use eidos::{
    eidos_ui_event, eidos_ui_layout, eidos_ui_updates, Bytes, Commands, Frame, Frames, Ui, UiSize,
};
use serde_json::{json, Value};
use std::{cell::RefCell, collections::HashMap, rc::Rc};

const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const INPUT: &str = "Search or Enter URL";
const HISTORY: &str = "Browsing history is temporarily unavailable.";
const START: &str = "Enter a web address or search.";
const WIDTH: f32 = 640.;
const HEIGHT: f32 = 500.;

fn node(ui: &Ui, label: &str) -> u32 {
    ui.inspect().iter().find(|n| n.label == label).unwrap().id
}

fn parent(ui: &Ui, id: u32) -> u32 {
    ui.inspect()
        .iter()
        .find(|n| n.id == id)
        .unwrap()
        .parent
        .unwrap()
}

fn scroll_ancestor(ui: &Ui, mut id: u32) -> Option<u32> {
    let nodes = ui.inspect();
    loop {
        let node = nodes.iter().find(|n| n.id == id).unwrap();
        if node.kind == 6 {
            return Some(id);
        }
        id = node.parent?;
    }
}

fn notice(ui: &Ui, text: &str) -> u32 {
    ui.inspect()
        .iter()
        .find(|n| n.text == text)
        .unwrap()
        .parent
        .unwrap()
}

fn row(handle: u64, title: &str) -> Value {
    json!({"handle":handle,"title":title,"detail":"","hint":"","enabled":true,"selected":handle == 1})
}

unsafe extern "C" fn measure(_: *mut std::ffi::c_void, id: u32, _: f32, _: f32) -> UiSize {
    UiSize {
        width: 40. + (id % 7) as f32 * 12.,
        height: 16.,
    }
}

// Eidos returns only changed absolute frames. Retain unchanged geometry across revisions.
fn apply(ui: &mut Ui, editor: &mut CommandEditor, data: &Value, layout: &mut HashMap<u32, Frame>) {
    let revision = data["revision"].as_u64().unwrap();
    assert!(editor.apply(0, revision, Some(&serde_json::to_vec(data).unwrap())));
    resize(ui, layout, WIDTH, HEIGHT);
}

fn resize(ui: &mut Ui, layout: &mut HashMap<u32, Frame>, width: f32, height: f32) {
    // A viewport change can require another update before Eidos measures the new layout.
    for _ in 0..2 {
        let mut frames = Frames::default();
        // SAFETY: the synthetic UI is owned here. Copy every frame before mutating it again.
        unsafe {
            assert_eq!(eidos_ui_updates(ui, &mut Commands::default()), 1);
            assert_eq!(
                eidos_ui_layout(
                    ui,
                    width,
                    height,
                    Some(measure),
                    std::ptr::null_mut(),
                    &mut frames
                ),
                1
            );
            for i in 0..frames.len {
                let frame = *frames.data.add(i);
                layout.insert(frame.id, frame);
            }
        }
        if frames.len > 0 {
            break;
        }
    }
}

fn click(ui: &mut Ui, id: u32) -> i32 {
    // SAFETY: the owned UI and empty payload live throughout synchronous delivery.
    unsafe {
        eidos_ui_event(
            ui,
            id,
            0,
            Bytes {
                data: b"".as_ptr(),
                len: 0,
            },
            0,
        )
    }
}

fn ranked(frame: Frame, top: f32) {
    assert_eq!(
        (frame.x, frame.y, frame.width, frame.height),
        (8., top, WIDTH - 16., 43.)
    );
}

#[test]
fn editor_reflows_keyed_tiles_results_and_notices_on_both_platforms() {
    for (platform, inset, gap, above, below) in [
        (EditorPlatform::Mac, 12., 8., 0., 12.),
        (EditorPlatform::Windows, 8., 6., 8., 0.),
    ] {
        let mut ui = Ui::new("Commands", "space.aven.component", WIDTH, HEIGHT);
        let events = Rc::new(RefCell::new(Vec::new()));
        let sink = events.clone();
        let mut editor = CommandEditor::mount_with_keys(
            &mut ui,
            SESSION,
            INPUT,
            String::new(),
            platform,
            move |event| sink.borrow_mut().push(event),
            |_| false,
        )
        .unwrap();
        ui.on_snapshot(|_| Ok(()));
        let mut data = json!({
            "version":1, "session":SESSION, "revision":1,
            "frequent":[row(3,"A"),row(4,"Longer destination")],
            "list":[row(1,"First"),row(2,"Second")],
            "status":{"historyUnavailable":true}
        });
        let mut layout = HashMap::new();
        apply(&mut ui, &mut editor, &data, &mut layout);
        let input = node(&ui, INPUT);
        let start = layout[&input].y + layout[&input].height;
        let separator = 1.;
        let tile_y = start
            + above
            + if platform == EditorPlatform::Windows {
                separator
            } else {
                0.
            };
        let [a, b, first, second] =
            ["A", "Longer destination", "First", "Second"].map(|label| node(&ui, label));
        let width = (WIDTH - 2. * inset - gap) / 2.;
        let tile = |f: Frame, left: f32| {
            assert_eq!((f.x, f.y, f.width, f.height), (left, tile_y, width, 52.));
        };
        let top = start + above + 52. + below + separator + 8.;
        tile(layout[&a], inset);
        tile(layout[&b], inset + width + gap);
        ranked(layout[&first], top);
        ranked(layout[&second], top + 46.);
        let warning = notice(&ui, HISTORY);
        ranked(layout[&warning], top + 92.);
        // Each keyed item owns a wrapper inside its group. Both results and
        // notices share a padded column, separate from the tile grid.
        let group = |id| parent(&ui, parent(&ui, id));
        let column = parent(&ui, group(first));
        assert_eq!(group(a), group(b));
        assert_eq!(group(first), group(second));
        assert_ne!(group(a), group(first));
        assert_eq!(column, parent(&ui, group(warning)));
        let viewport = scroll_ancestor(&ui, first).unwrap();
        assert_eq!(scroll_ancestor(&ui, warning), Some(viewport));
        assert_eq!(scroll_ancestor(&ui, a), None);
        let padding = if platform == EditorPlatform::Mac {
            8.
        } else {
            0.
        };
        let results = layout[&viewport];
        assert_eq!(results.y, top - padding);
        assert_eq!(results.y + results.height, top + 92. + 43. + padding);

        data["revision"] = json!(2);
        data["frequent"].as_array_mut().unwrap().reverse();
        data["frequent"][0]["title"] = json!("Revised");
        data["list"].as_array_mut().unwrap().reverse();
        apply(&mut ui, &mut editor, &data, &mut layout);
        assert_eq!(node(&ui, "Revised"), b);
        assert_eq!(node(&ui, "Second"), second);
        tile(layout[&b], inset);
        tile(layout[&a], inset + width + gap);
        ranked(layout[&second], top);
        ranked(layout[&first], top + 46.);

        data["revision"] = json!(3);
        data["frequent"] = json!([]);
        apply(&mut ui, &mut editor, &data, &mut layout);
        assert_eq!(node(&ui, INPUT), input);
        assert!(!ui.inspect().iter().any(|n| n.id == a || n.id == b));
        assert_eq!(click(&mut ui, b), 0);
        ranked(layout[&second], start + separator + 8.);
        ranked(layout[&first], start + separator + 54.);
        ranked(layout[&notice(&ui, HISTORY)], start + separator + 100.);

        data["revision"] = json!(4);
        data["list"] = json!([]);
        data["status"]["empty"] = json!("start");
        apply(&mut ui, &mut editor, &data, &mut layout);
        ranked(layout[&notice(&ui, START)], start + separator + 8.);
        ranked(layout[&notice(&ui, HISTORY)], start + separator + 54.);
        assert_eq!(click(&mut ui, first), 0);
        assert!(events.borrow().is_empty());

        data["revision"] = json!(5);
        data["frequent"] = json!([row(5, "Restored")]);
        apply(&mut ui, &mut editor, &data, &mut layout);
        let restored = node(&ui, "Restored");
        let f = layout[&restored];
        assert_eq!(
            (f.x, f.y, f.width, f.height),
            (inset, tile_y, WIDTH - 2. * inset, 52.)
        );
        ranked(layout[&notice(&ui, START)], top);
        ranked(layout[&notice(&ui, HISTORY)], top + 46.);
        assert_eq!(click(&mut ui, restored), 1);
        let emitted = events.borrow();
        assert_eq!(emitted.len(), 1);
        assert_eq!(
            (
                &*emitted[0].session,
                emitted[0].revision,
                emitted[0].generation
            ),
            (SESSION, 5, 0)
        );
        let EditorInput::Select(Action::Frequent(handle)) = &emitted[0].input else {
            panic!("Expected the restored frequent site");
        };
        assert_eq!(serde_json::to_value(handle).unwrap(), json!(5));
    }
}

#[test]
fn long_results_scroll_without_moving_the_editor_or_replacing_targets() {
    for platform in [EditorPlatform::Mac, EditorPlatform::Windows] {
        let mut ui = Ui::new("Commands", "space.aven.component", WIDTH, HEIGHT);
        let mut editor = CommandEditor::mount_with_keys(
            &mut ui,
            SESSION,
            INPUT,
            String::new(),
            platform,
            |_| panic!("resize emitted an action"),
            |_| false,
        )
        .unwrap();
        ui.on_snapshot(|_| Ok(()));
        let mut data = json!({
            "version":1,"session":SESSION,"revision":1,
            "list":(1..=20).map(|i| row(i,&format!("Row {i}"))).collect::<Vec<_>>(),
            "frequent":(1..=5).map(|i| row(i+20,&format!("Site {i}"))).collect::<Vec<_>>(),
            "status":{"historyUnavailable":true}
        });
        let mut layout = HashMap::new();
        apply(&mut ui, &mut editor, &data, &mut layout);
        let [input, first, last, tile] =
            [INPUT, "Row 1", "Row 20", "Site 1"].map(|label| node(&ui, label));
        let warning = notice(&ui, HISTORY);
        let viewport = scroll_ancestor(&ui, first).unwrap();
        assert_eq!(scroll_ancestor(&ui, last), Some(viewport));
        assert_eq!(scroll_ancestor(&ui, warning), Some(viewport));
        assert_eq!(scroll_ancestor(&ui, input), None);
        assert_eq!(scroll_ancestor(&ui, tile), None);
        let editor_frame = layout[&input];
        let start = editor_frame.y + editor_frame.height + 1.;
        let mac = platform == EditorPlatform::Mac;
        // AppKit scrolls the padding with the rows. WinUI keeps it outside.
        let inset = if mac { 0. } else { 8. };
        let strip = if mac { 64. } else { 60. };
        for (height, expected) in [
            (500., if mac { 206. } else { 194. }),
            (900., if mac { 384. } else { 368. }),
            (300., if mac { 98. } else { 84. }),
        ] {
            resize(&mut ui, &mut layout, WIDTH, height);
            let scroll = layout[&viewport];
            assert_eq!(scroll.height, expected);
            assert_eq!(scroll.y, start + strip + inset);
            assert_eq!(layout[&input], editor_frame);
            assert_eq!(node(&ui, "Row 20"), last);
            let top = start + strip + 8.;
            ranked(layout[&first], top);
            ranked(layout[&last], top + 19. * 46.);
            ranked(layout[&warning], top + 20. * 46.);
            assert!(layout[&last].y > scroll.y + scroll.height);
        }
        data["revision"] = json!(2);
        data["frequent"] = json!([]);
        apply(&mut ui, &mut editor, &data, &mut layout);
        assert_eq!(scroll_ancestor(&ui, first), Some(viewport));
        assert_eq!(layout[&viewport].height, if mac { 270. } else { 254. });
        ranked(layout[&first], start + 8.);
    }
}

#[test]
fn windows_hides_frequent_targets_until_the_panel_has_room_again() {
    let mut ui = Ui::new("Commands", "space.aven.component", WIDTH, HEIGHT);
    let events = Rc::new(RefCell::new(Vec::new()));
    let sink = events.clone();
    let mut editor = CommandEditor::mount_with_keys(
        &mut ui,
        SESSION,
        INPUT,
        String::new(),
        EditorPlatform::Windows,
        move |event| sink.borrow_mut().push(event),
        |_| false,
    )
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    let data = json!({
        "version":1,"session":SESSION,"revision":1,
        "list":[row(1,"Result")],
        "frequent":(1..=5).map(|i| row(i+1,&format!("Site {i}"))).collect::<Vec<_>>()
    });
    let mut layout = HashMap::new();
    apply(&mut ui, &mut editor, &data, &mut layout);
    let [input, result, tile] = [INPUT, "Result", "Site 5"].map(|label| node(&ui, label));
    let viewport = scroll_ancestor(&ui, result).unwrap();
    // At 338 DIP the panel is exactly 16 + 5 × 58 wide. At 250 DIP high
    // the available 122 DIP can accommodate the strip and one padded result.
    for (width, height, shown) in [
        (337., 500., false),
        (338., 500., true),
        (640., 245., false),
        (640., 250., true),
    ] {
        resize(&mut ui, &mut layout, width, height);
        assert_eq!(node(&ui, INPUT), input);
        assert_eq!(node(&ui, "Site 5"), tile);
        let start = layout[&input].y + layout[&input].height + 1.;
        let scroll = layout[&viewport];
        assert_eq!(scroll.height, 43.);
        assert_eq!(scroll.y, start + 8. + if shown { 60. } else { 0. });
        assert_eq!(layout[&result].y, scroll.y);
        if shown {
            assert_eq!(layout[&tile].y, start + 8.);
            assert!((layout[&tile].x + layout[&tile].width - (width - 8.)).abs() < 0.01);
        } else {
            let _ = click(&mut ui, tile);
            assert!(events.borrow().is_empty());
        }
    }
    assert_eq!(click(&mut ui, tile), 1);
    let emitted = events.borrow();
    assert_eq!(emitted.len(), 1);
    let EditorInput::Select(Action::Frequent(handle)) = &emitted[0].input else {
        panic!("Expected the restored fifth tile");
    };
    assert_eq!(serde_json::to_value(handle).unwrap(), json!(6));
}

#[test]
fn collapsed_results_cannot_emit_or_validate_an_earlier_click() {
    let mut ui = Ui::new("Commands", "space.aven.component", WIDTH, HEIGHT);
    let events = Rc::new(RefCell::new(Vec::new()));
    let sink = events.clone();
    let mut view =
        aven_command_view::CommandView::mount(&mut ui, SESSION, move |e| sink.borrow_mut().push(e))
            .unwrap();
    ui.on_snapshot(|_| Ok(()));
    let data = json!({
        "version":1,"session":SESSION,"revision":1,
        "list":[row(1,"Result")],"frequent":[row(2,"Site")]
    });
    assert!(view.apply(1, Some(&serde_json::to_vec(&data).unwrap())));
    let mut layout = HashMap::new();
    resize(&mut ui, &mut layout, WIDTH, HEIGHT);
    let target = node(&ui, "Result");
    let viewport = scroll_ancestor(&ui, target).unwrap();
    assert_eq!(click(&mut ui, target), 1);
    let pending = events.borrow_mut().pop().unwrap();
    assert!(view.is_current(&pending));
    resize(&mut ui, &mut layout, WIDTH, 100.);
    assert_eq!(layout[&viewport].height, 0.);
    assert!(!view.is_current(&pending));
    let _ = click(&mut ui, target);
    assert!(events.borrow().is_empty());
    resize(&mut ui, &mut layout, WIDTH, HEIGHT);
    assert_eq!(node(&ui, "Result"), target);
    assert_eq!(click(&mut ui, target), 1);
    assert!(view.is_current(&events.borrow()[0]));
}

fn horizontal_separator(ui: &mut Ui) -> u32 {
    let input = node(ui, INPUT);
    let nodes = ui.inspect();
    let mut controls = nodes.iter().filter(|n| n.kind == 9);
    let line = controls.next().unwrap();
    assert!(controls.next().is_none());
    assert!(line.text.is_empty() && line.label.is_empty());
    let mut commands = Commands::default();
    // SAFETY: Inspect borrowed commands and extension data before the next UI mutation.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        assert!(commands.len > 0 && !commands.data.is_null());
        let updates = std::slice::from_raw_parts(commands.data, commands.len);
        let focus: Vec<_> = updates
            .iter()
            .filter(|c| c.op == 13)
            .map(|c| c.id)
            .collect();
        assert_eq!(focus, [input]);
        let create = updates
            .iter()
            .find(|c| c.op == 0 && c.id == line.id)
            .unwrap();
        let ext = create.native_extension;
        assert_eq!(ext.version, 1);
        assert!(!ext.name.data.is_null() && !ext.properties.data.is_null());
        assert_eq!(
            std::slice::from_raw_parts(ext.name.data, ext.name.len),
            b"dev.eidos.separator"
        );
        assert_eq!(
            std::slice::from_raw_parts(ext.properties.data, ext.properties.len),
            0u32.to_le_bytes()
        );
    }
    line.id
}

#[test]
fn passive_separator_follows_the_visible_strip_and_results() {
    for platform in [EditorPlatform::Mac, EditorPlatform::Windows] {
        let mut ui = Ui::new("Commands", "space.aven.component", WIDTH, HEIGHT);
        let mut editor = CommandEditor::mount_with_keys(
            &mut ui,
            SESSION,
            INPUT,
            String::new(),
            platform,
            |_| panic!("separator emitted an action"),
            |_| false,
        )
        .unwrap();
        ui.on_snapshot(|_| Ok(()));
        let mut data = json!({
            "version":1, "session":SESSION, "revision":1,
            "frequent":[row(2,"Site")], "list":[]
        });
        assert!(editor.apply(0, 1, Some(&serde_json::to_vec(&data).unwrap())));
        let line = horizontal_separator(&mut ui);
        let group = parent(&ui, line);
        let input = node(&ui, INPUT);
        let mut layout = HashMap::new();
        let mac = platform == EditorPlatform::Mac;
        // Hidden nodes retain their previous Eidos frame. Check the containing
        // column's occupied height to detect any reserved space on collapse.
        for height in [HEIGHT, 100., HEIGHT] {
            resize(&mut ui, &mut layout, WIDTH, height);
            if !mac && height == 100. {
                assert_eq!(layout[&group].height, 0.);
                continue;
            }
            let hairline = layout[&line];
            let top = layout[&input].y + layout[&input].height;
            assert_eq!(
                (hairline.x, hairline.y, hairline.width, hairline.height),
                (0., top + if mac { 64. } else { 0. }, WIDTH, 1.)
            );
            assert_eq!(layout[&group].height, if mac { 65. } else { 61. });
        }
        data["revision"] = json!(2);
        data["frequent"] = json!([]);
        apply(&mut ui, &mut editor, &data, &mut layout);
        assert_eq!(layout[&group].height, 0.);

        data["revision"] = json!(3);
        data["list"] = json!([row(1, "Result")]);
        apply(&mut ui, &mut editor, &data, &mut layout);
        let result = node(&ui, "Result");
        assert_eq!(layout[&line].y, layout[&input].y + layout[&input].height);
        ranked(layout[&result], layout[&line].y + 9.);
        if !mac {
            // WinUI ResizeResults clips the viewport independently of the divider.
            resize(&mut ui, &mut layout, WIDTH, 100.);
            assert_eq!(layout[&scroll_ancestor(&ui, result).unwrap()].height, 0.);
            assert_eq!(layout[&group].height, 1. + 2. * 8.);
        }
        assert_eq!(node(&ui, INPUT), input);
    }
}

#[test]
fn split_hint_fits_beside_the_retained_field() {
    for platform in [EditorPlatform::Mac, EditorPlatform::Windows] {
        let mut ui = Ui::new("Commands", "space.aven.component", WIDTH, HEIGHT);
        let mut editor = CommandEditor::mount_with_keys(
            &mut ui,
            SESSION,
            INPUT,
            String::new(),
            platform,
            |_| panic!(),
            |_| false,
        )
        .unwrap();
        ui.on_snapshot(|_| Ok(()));
        let mut data = json!({"version":1,"session":SESSION,"revision":1,"frequent":[],"list":[row(1,"First")]});
        let mut layout = HashMap::new();
        apply(&mut ui, &mut editor, &data, &mut layout);
        let input = node(&ui, INPUT);
        for (revision, split, top) in [
            (1, None, 25.),
            (2, Some("ready"), 25.),
            (3, Some("full"), 71.),
            (4, None, 25.),
        ] {
            if let Some(kind) = split {
                data["status"] = json!({"historyUnavailable":false,"split":kind});
            } else {
                data.as_object_mut().unwrap().remove("status");
            }
            if revision > 1 {
                data["revision"] = json!(revision);
                apply(&mut ui, &mut editor, &data, &mut layout);
            }
            assert_eq!(node(&ui, INPUT), input);
            let field = layout[&input];
            assert_eq!((field.x, field.y, field.height), (0., 0., 16.));
            if split == Some("ready") {
                let hint = ui
                    .inspect()
                    .into_iter()
                    .find(|n| n.text.ends_with("Add to Split"))
                    .unwrap();
                let label = layout[&hint.id];
                assert!(field.width > 0. && field.width <= label.x);
                assert!(label.width > 0. && label.x + label.width <= WIDTH);
                assert_eq!((label.y, label.height), (0., 16.));
            } else {
                assert_eq!(field.width, WIDTH);
            }
            ranked(layout[&node(&ui, "First")], top);
        }
    }
}
