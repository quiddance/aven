use aven_find_ui::{Appearance, FindIntent, FindSnapshot, FindView, HEIGHT};
use eidos::{eidos_ui_event, Bytes, SubmitModifiers, Ui};
use std::{cell::RefCell, rc::Rc};

fn snapshot(query: Option<&str>) -> FindSnapshot {
    FindSnapshot {
        replace_query: query.map(String::from),
        shown: true,
        select_all: false,
        count: "1 of 2".into(),
        spoken_count: "Match 1 of 2".into(),
        previous: true,
        next: true,
        close: true,
        help: Default::default(),
        accelerator: Default::default(),
        outer_width: Some(360.),
    }
}

fn node(ui: &Ui, label: &str) -> eidos::NodeSnapshot {
    ui.inspect().into_iter().find(|n| n.label == label).unwrap()
}

#[test]
fn parent_owns_transport_and_receives_typed_intents_from_retained_controls() {
    let mut ui = Ui::new("Find", "space.aven.component", 360., HEIGHT.into());
    let events = Rc::new(RefCell::new(Vec::new()));
    let output = events.clone();
    let view = FindView::mount(&mut ui, Appearance::Desktop, move |intent| {
        output.borrow_mut().push(intent);
        true
    });
    // A component must leave the single root snapshot receiver available to its parent.
    ui.on_snapshot(|_| Ok(()));
    view.apply(snapshot(Some("first"))).unwrap();
    let editor = node(&ui, "Find in page").id;
    let event = |ui: &mut Ui, id, kind, text: &str, flags| {
        let bytes = Bytes {
            data: text.as_ptr(),
            len: text.len(),
        };
        // SAFETY: the local UI and event payload are live throughout this synchronous call.
        assert_eq!(unsafe { eidos_ui_event(ui, id, kind, bytes, flags) }, 1);
    };
    event(&mut ui, editor, 1, "日本語", 0);
    let mut refresh = snapshot(None);
    refresh.count = "2 of 2".into();
    refresh.spoken_count = "Match 2 of 2".into();
    view.apply(refresh).unwrap();
    assert_eq!(node(&ui, "Find in page").id, editor);
    assert_eq!(node(&ui, "Find in page").text, "日本語");
    assert!(ui.inspect().iter().any(|n| n.text == "2 of 2"));
    event(&mut ui, editor, 3, "", 1);
    for label in ["Find Previous", "Find Next", "Close Find"] {
        let id = node(&ui, label).id;
        event(&mut ui, id, 0, "", 0);
    }
    assert_eq!(
        *events.borrow(),
        [
            FindIntent::Edit("日本語".into()),
            FindIntent::Submit(SubmitModifiers {
                shift: true,
                ..Default::default()
            }),
            FindIntent::Previous,
            FindIntent::Next,
            FindIntent::Close,
        ]
    );
}

#[test]
fn invalid_snapshot_does_not_partially_mutate_a_mount() {
    let mut ui = Ui::new("Find", "space.aven.component", 360., HEIGHT.into());
    let view = FindView::mount(&mut ui, Appearance::Desktop, |_| {
        panic!("unexpected intent")
    });
    view.apply(snapshot(Some("kept"))).unwrap();
    let mut invalid = snapshot(Some("discard"));
    invalid.help.close = Some("invalid\0label".into());
    assert!(view.apply(invalid).is_err());
    let mut invalid = snapshot(Some("discard"));
    invalid.outer_width = Some(f32::NAN);
    assert!(view.apply(invalid).is_err());
    assert_eq!(node(&ui, "Find in page").text, "kept");
}
