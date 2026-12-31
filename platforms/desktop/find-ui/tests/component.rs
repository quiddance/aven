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

#[test]
fn swiftui_text_is_opt_in_for_only_the_retained_macos_desktop_count() {
    for appearance in [Appearance::Plain, Appearance::Desktop] {
        let mut ui = Ui::new("Find", "space.aven.component", 360., HEIGHT.into());
        let view = FindView::mount(&mut ui, appearance, |_| panic!("unexpected intent"));
        view.apply(snapshot(Some("alpha"))).unwrap();
        let count = ui
            .inspect()
            .into_iter()
            .find(|n| n.text == "1 of 2")
            .unwrap()
            .id;
        let mut update = snapshot(None);
        update.count = "2 of 2".into();
        update.spoken_count = "Match 2 of 2".into();
        view.apply(update).unwrap();
        assert!(ui
            .inspect()
            .iter()
            .any(|n| n.id == count && n.text == "2 of 2"));

        let mut batch = eidos::Commands::default();
        let mut opted_in = Vec::new();
        let mut names = Vec::new();
        // SAFETY: the owned UI and its borrowed batch stay live until the loop ends.
        unsafe {
            assert_eq!(eidos::eidos_ui_updates(&mut ui, &mut batch), 1);
            for i in 0..batch.len {
                let command = &*batch.data.add(i);
                if command.op == 60 {
                    // EIDOS_MACOS_SWIFTUI_TEXT
                    opted_in.push(command.id);
                }
                if command.id == count && command.op == 47 && command.text.len > 0 {
                    names.push(
                        std::slice::from_raw_parts(command.text.data, command.text.len).to_vec(),
                    );
                }
            }
        }
        if appearance == Appearance::Desktop {
            assert_eq!(names, [b"Match 1 of 2", b"Match 2 of 2"]);
        }
        if appearance == Appearance::Desktop
            && cfg!(all(target_os = "macos", feature = "macos-swiftui-count"))
        {
            assert_eq!(opted_in, [count]);
        } else {
            assert!(opted_in.is_empty());
        }
    }
}
