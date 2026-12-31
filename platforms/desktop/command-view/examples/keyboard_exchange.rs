//! Exercise committed editing and keyboard delivery with synthetic Swift rows.
use aven_command_view::{CommandEditor, EditorInput};
use eidos::{eidos_ui_event, Bytes, Ui};
use std::cell::Cell;
use std::io::{self, BufRead, Read, Write};
use std::rc::Rc;

const LABEL: &str = "Search or Enter URL";
const DRAFT: &str = "https://command.invalid/";

fn frame() -> String {
    let mut data = String::new();
    io::stdin().lock().take(65537).read_line(&mut data).unwrap();
    assert_eq!(data.pop(), Some('\n'));
    data
}
fn send(ui: &mut Ui, id: u32, kind: u32, text: &str, flags: u8) {
    let data = Bytes {
        data: text.as_ptr(),
        len: text.len(),
    };
    // SAFETY: the local UI owns the field and the text outlives this synchronous call.
    unsafe {
        eidos_ui_event(ui, id, kind, data, flags);
    }
}
fn main() {
    let initial = frame();
    let frame_data: serde_json::Value = serde_json::from_str(&initial).unwrap();
    let session = frame_data["session"].as_str().unwrap();
    let mut ui = Ui::new("Commands", "space.aven.component", 640., 360.);
    let sent = Rc::new(Cell::new(0));
    let count = sent.clone();
    let mut view = CommandEditor::mount(&mut ui, session, LABEL, String::new(), move |event| {
        let marker = match event.input {
            EditorInput::Edit(text) if text == DRAFT => "edit",
            EditorInput::Submit(keys)
                if keys.shift && !keys.control && !keys.alt && !keys.command =>
            {
                "shift-return"
            }
            _ => panic!("Unexpected synthetic command event"),
        };
        count.set(count.get() + 1);
        let mut output = io::stdout().lock();
        writeln!(
            output,
            "{}|{}|{}|{marker}",
            event.session, event.revision, event.generation
        )
        .unwrap();
        output.flush().unwrap();
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    assert!(view.apply(0, 1, Some(initial.as_bytes())));
    let field = ui
        .inspect()
        .into_iter()
        .find(|n| n.label == LABEL)
        .unwrap()
        .id;
    send(&mut ui, field, 1, DRAFT, 0);
    send(&mut ui, field, 3, "", 1);
    assert_eq!(sent.get(), 1);
    assert!(view.apply(1, 2, Some(frame().as_bytes())));
    assert!(ui
        .inspect()
        .iter()
        .any(|n| n.id == field && n.text == DRAFT));
    send(&mut ui, field, 3, "", 1);
    send(&mut ui, field, 3, "", 1);
    assert_eq!(sent.get(), 2);
    view.retire();
    assert!(!ui.inspect().iter().any(|n| n.id == field));
}
