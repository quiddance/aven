//! Synthetic, non-shipping Find surface. Browser decisions belong to its host.
use eidos::{signal, style, Ui};
use serde::Deserialize;
use serde_json::json;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Snapshot {
    #[serde(default = "default_shown")]
    shown: bool,
    #[serde(default)]
    select_all: bool,
    count: String,
    previous: bool,
    next: bool,
    close: bool,
    // Only explicit replacements write to the editor, never a count refresh.
    replace_query: Option<String>,
}

fn default_shown() -> bool {
    true
}

pub fn find_view(ui: &mut Ui) {
    let draft = signal(String::new());
    let count = signal(String::new());
    let previous = signal(false);
    let next = signal(false);
    let close = signal(false);

    let shown = signal(true);
    let visibility = shown.clone();
    let row = ui.row(style! {gap: 9, padding: 12}, |ui| {
        let field = ui.input("Find in page", draft.clone());
        field.automation_id("find.query");
        field.style(|| style! {grow: 1, shrink: 1, min_width: 0});
        let edits = ui.host_intents();
        field.on_committed_edit(move |query| {
            if !edits.send(json!({"edit": query}).to_string()) {
                edits.send(br#"{"error":"edit-undelivered"}"#);
            }
        });
        let submissions = ui.host_intents();
        field.on_submit_with_modifiers(move |keys| {
            submissions.send(
                json!({"submit": {
                    "shift": keys.shift, "control": keys.control,
                    "alt": keys.alt, "command": keys.command
                }})
                .to_string(),
            );
        });

        let display = count.clone();
        let label = ui.text(move || display.get());
        label.automation_id("find.count");
        let nonempty = count.clone();
        label.visible(move || nonempty.with(|text| !text.is_empty()));
        for (name, id, enabled) in [
            ("Find Previous", "find.previous", previous.clone()),
            ("Find Next", "find.next", next.clone()),
            ("Close Find", "find.close", close.clone()),
        ] {
            let clicks = ui.host_intents();
            let button = ui.button(name, move || {
                clicks.send(json!({"action": id}).to_string());
            });
            button.automation_id(id);
            button.style(move || style! {enabled: enabled.get()});
        }

        ui.on_snapshot(move |bytes| {
            let state: Snapshot =
                serde_json::from_slice(bytes).map_err(|_| "Invalid Find snapshot")?;
            if state.count.contains('\0')
                || state
                    .replace_query
                    .as_ref()
                    .is_some_and(|q| q.contains('\0'))
            {
                return Err("Invalid Find text".into());
            }
            if let Some(query) = state.replace_query {
                draft.set(query);
            }
            count.set(state.count);
            previous.set(state.previous);
            next.set(state.next);
            close.set(state.close);
            shown.set(state.shown);
            if state.select_all {
                field.focus_and_select_all();
            }
            Ok(())
        });
    });
    row.visible(move || visibility.get());
}

pub fn surface() -> Ui {
    let mut ui = Ui::new("Find", "space.aven.findprobe", 600., 64.);
    find_view(&mut ui);
    ui
}

#[cfg(feature = "default-factory")]
eidos::app!(surface);
