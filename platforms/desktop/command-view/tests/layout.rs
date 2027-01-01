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
const HEIGHT: f32 = 360.;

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
    let mut frames = Frames::default();
    // SAFETY: the synthetic UI is owned here. Copy every frame before mutating it again.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut Commands::default()), 1);
        assert_eq!(
            eidos_ui_layout(
                ui,
                WIDTH,
                HEIGHT,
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
        let results = layout[&column];
        assert_eq!(results.y + results.height, top + 92. + 43. + 8.);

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
