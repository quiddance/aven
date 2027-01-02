use super::*;
use eidos::{eidos_ui_updates, Commands};
use std::collections::HashMap;

fn canvas(ui: &Ui, button: u32) -> Option<u32> {
    let nodes = ui.inspect();
    nodes
        .iter()
        .find(|n| {
            if n.kind != 8 {
                return false;
            }
            let mut parent = n.parent;
            while let Some(id) = parent {
                if id == button {
                    return true;
                }
                parent = nodes
                    .iter()
                    .find(|node| node.id == id)
                    .and_then(|node| node.parent);
            }
            false
        })
        .map(|n| n.id)
}

fn near(a: f32, b: f32) {
    assert!((a - b).abs() < 0.001, "{a} != {b}");
}

fn check_pose(ui: &mut Ui, canvas: u32, expanded: bool) {
    let mut batch = Commands::default();
    // SAFETY: the root and all drawing commands remain live during these reads.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut batch), 1);
        let drawing = (0..batch.len)
            .rev()
            .map(|i| &*batch.data.add(i))
            .find(|c| c.op == 7 && c.id == canvas)
            .unwrap()
            .drawing;
        assert_eq!((drawing.width, drawing.height), (30., 24.));
        let list = std::slice::from_raw_parts(drawing.commands, drawing.len);
        let transform = list.iter().find(|c| c.op == 2).unwrap().args;
        let paths: Vec<_> = list.iter().filter(|c| c.op == 11).map(|c| c.args).collect();
        assert_eq!(paths.len(), 4);
        assert_eq!(paths[0], paths[1]);
        assert_eq!(paths[2], paths[3]);
        let strokes: Vec<_> = list.iter().filter(|c| c.op == 17).collect();
        assert_eq!(strokes.len(), 2);
        assert!(strokes.iter().all(|s| s.args[0] == 1.5));
        assert_eq!(strokes[0].color & 255, if expanded { 191 } else { 255 });
        near(transform[0], if expanded { 0.94 } else { 1. });
        near(transform[3], transform[0]);
        near(transform[4] + 1.32 * transform[0], 5.32);
        near(
            transform[5] + 22.08 * transform[3],
            if expanded { 20.58 } else { 21.08 },
        );
        near(paths[0][0], if expanded { -1.98 } else { 1.32 });
        near(paths[2][0], if expanded { 7. } else { 3.82 });
        near(paths[2][1], if expanded { 10.32 } else { 7.2 });
    }
}

#[test]
fn unmarked_folder_redraws_inside_the_same_nested_button() {
    let (mut ui, view, events) = mount();
    let parent = node(&ui, "Folder Работа, Collapsed");
    let button = node(&ui, "Folder Работа › 東京, Collapsed");
    let icon = canvas(&ui, button).unwrap();
    check_pose(&mut ui, icon, false);
    let title = ui
        .inspect()
        .into_iter()
        .find(|n| n.text == "東京")
        .unwrap()
        .id;
    let mut frames = HashMap::new();
    super::essentials::layout(&mut ui, 300., &mut frames);
    assert_eq!(frames[&button].x - frames[&parent].x, 16.);
    assert_eq!(frames[&button].height, 37.);
    assert_eq!(frames[&icon].x + 4. - frames[&button].x, 10.);
    assert_eq!(frames[&title].x - frames[&button].x, 41.);
    assert_eq!(click(&mut ui, icon), 0);
    assert_eq!(click(&mut ui, button), 1);
    assert_eq!(events.borrow().len(), 1);
    assert!(events.borrow()[0].action == Action::ToggleFolder(id(5)));
    let mut data: Value = serde_json::from_slice(DATA).unwrap();
    data["rows"][3]["folder"]["collapsed"] = json!(false);
    assert!(view.apply(W, S, Some((&id(45), data.to_string().as_bytes()))));
    assert_eq!(node(&ui, "Folder Работа › 東京, Expanded"), button);
    assert_eq!(canvas(&ui, button), Some(icon));
    check_pose(&mut ui, icon, true);
}

#[test]
fn marks_and_live_folders_withdraw_plain_art_without_losing_the_row() {
    let (mut ui, view, events) = mount();
    let button = node(&ui, "Folder Работа, Collapsed");
    let old = canvas(&ui, button).unwrap();
    let mut data: Value = serde_json::from_slice(DATA).unwrap();
    data["rows"][2]["folder"]
        .as_object_mut()
        .unwrap()
        .remove("plain");
    for live in [false, true] {
        data["rows"][2]["folder"]["live"] = json!(live);
        assert!(view.apply(W, S, Some((TOKEN, data.to_string().as_bytes()))));
        let label = if live {
            "Live Folder Работа, Collapsed"
        } else {
            "Folder Работа, Collapsed"
        };
        assert_eq!(button, node(&ui, label));
        assert_eq!(canvas(&ui, button), None);
        assert_eq!(click(&mut ui, old), 0);
    }
    assert!(view.apply(W, S, Some((TOKEN, DATA))));
    assert_ne!(canvas(&ui, button).unwrap(), old);
    batch(|| {
        assert!(!view.apply(W, S, None));
        click(&mut ui, button);
    });
    assert!(events.borrow().is_empty());
}
