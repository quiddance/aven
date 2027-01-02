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
fn shift_return() {
    let initial = frame();
    let frame_data: serde_json::Value = serde_json::from_str(&initial).unwrap();
    let session = frame_data["session"].as_str().unwrap();
    let mut ui = Ui::new("Commands", "space.aven.component", 640., 360.);
    let sent = Rc::new(Cell::new(0));
    let count = sent.clone();
    let mut view = CommandEditor::mount(&mut ui, session, LABEL, String::new(), move |event| {
        let kind = match event.input {
            EditorInput::Edit(text) if text == DRAFT => "edit",
            EditorInput::Submit(keys)
                if keys.shift && !keys.control && !keys.alt && !keys.command =>
            {
                "shift-return"
            }
            _ => panic!("Unexpected synthetic command event"),
        };
        count.set(count.get() + 1);
        marker(&event.session, event.revision, event.generation, kind);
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

fn marker(session: &str, revision: u64, generation: u64, kind: &str) {
    let mut out = io::stdout().lock();
    writeln!(out, "{session}|{revision}|{generation}|{kind}").unwrap();
    out.flush().unwrap();
}

#[cfg(any(target_os = "macos", windows))]
mod keys {
    use super::*;
    use aven_command_view::EditorPlatform;
    fn tab(ui: &mut Ui, field: u32) -> bool {
        let mut handled = 0;
        // SAFETY: both the local root and the output byte live through this synchronous call.
        assert_eq!(
            unsafe { eidos::eidos_ui_plain_tab(ui, field, &mut handled) },
            1
        );
        handled == 1
    }

    fn history_status(platform: EditorPlatform) {
        let initial = frame();
        let data: serde_json::Value = serde_json::from_str(&initial).unwrap();
        let mut ui = Ui::new("Commands", "space.aven.component", 640., 360.);
        let mut view = CommandEditor::mount_with_keys(
            &mut ui,
            data["session"].as_str().unwrap(),
            LABEL,
            String::new(),
            platform,
            |_| panic!("Status must be passive"),
            |_| false,
        )
        .unwrap();
        ui.on_snapshot(|_| Ok(()));
        let prompt = "Enter a web address or search.";
        let warning = "Browsing history is temporarily unavailable.";
        let check = |ui: &Ui, failed: bool| {
            let nodes = ui.inspect();
            assert_eq!(nodes.iter().filter(|n| n.text == prompt).count(), 1);
            assert_eq!(
                nodes.iter().filter(|n| n.text == warning).count(),
                usize::from(failed)
            );
            nodes.iter().find(|n| n.label == LABEL).unwrap().id
        };
        assert!(view.apply(0, 1, Some(initial.as_bytes())));
        let field = check(&ui, true);
        assert!(view.apply(0, 2, Some(frame().as_bytes())));
        assert_eq!(check(&ui, false), field);
        view.retire();
        assert!(!ui
            .inspect()
            .iter()
            .any(|n| n.id == field || n.text == warning || n.text == prompt));
        println!("history verified");
        io::stdout().flush().unwrap();
    }

    fn provider(platform: EditorPlatform) {
        history_status(platform);
        let initial = frame();
        let data: serde_json::Value = serde_json::from_str(&initial).unwrap();
        let session = data["session"].as_str().unwrap();
        let mut ui = Ui::new("Commands", "space.aven.component", 640., 360.);
        let requests = Rc::new(Cell::new(0));
        let calls = requests.clone();
        let mut view = CommandEditor::mount_with_keys(
            &mut ui,
            session,
            LABEL,
            String::new(),
            platform,
            move |event| {
                assert!(matches!(event.input,EditorInput::Edit(text) if text=="Docs"));
                marker(&event.session, event.revision, event.generation, "edit");
            },
            move |request| {
                calls.set(calls.get() + 1);
                assert!(calls.get() <= 2);
                marker(
                    &request.session,
                    request.revision,
                    request.generation,
                    "tab",
                );
                match frame().as_str() {
                    "handled" => true,
                    "pass" => false,
                    _ => panic!("Invalid admission reply"),
                }
            },
        )
        .unwrap();
        ui.on_snapshot(|_| Ok(()));
        assert!(view.apply(0, 1, Some(initial.as_bytes())));
        let field = ui.inspect().iter().find(|n| n.label == LABEL).unwrap().id;
        send(&mut ui, field, 1, "Docs", 0);
        assert!(!tab(&mut ui, field));
        assert_eq!(requests.get(), 0);
        assert!(view.apply(1, 2, Some(frame().as_bytes())));
        let rows = |ui: &Ui| {
            ui.inspect()
                .into_iter()
                .filter(|n| n.id != field && !n.label.is_empty())
                .map(|n| n.id)
                .collect::<Vec<_>>()
        };
        let shown = rows(&ui);
        assert!(!shown.is_empty());
        assert!(!tab(&mut ui, field));
        assert_eq!(rows(&ui), shown);
        assert!(tab(&mut ui, field));
        assert!(rows(&ui).is_empty());
        assert!(!tab(&mut ui, field));
        assert_eq!(requests.get(), 2);
        view.retire();
    }

    pub(super) fn run() {
        provider(EditorPlatform::Mac);
        provider(EditorPlatform::Windows);
    }
}
fn main() {
    shift_return();
    #[cfg(any(target_os = "macos", windows))]
    keys::run();
}
