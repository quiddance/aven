//! Synthetic, non-shipping Find surface. Browser decisions belong to its host.
mod presentation;

use eidos::{signal, style, Ui};
use serde::Deserialize;
use serde_json::{json, Value};
use std::{cell::Cell, num::NonZeroU64, rc::Rc};

// Omission selects the legacy wire format. An explicit null is malformed.
fn generation<'de, D: serde::Deserializer<'de>>(input: D) -> Result<Option<NonZeroU64>, D::Error> {
    NonZeroU64::deserialize(input).map(Some)
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Snapshot {
    #[serde(default, deserialize_with = "generation")]
    generation: Option<NonZeroU64>,
    #[serde(default = "default_shown")]
    shown: bool,
    #[serde(default)]
    select_all: bool,
    count: String,
    spoken_count: Option<String>,
    // Host border is outside the Eidos viewport. WinUI uses the whole panel
    // width for compact spacing and the count cap.
    outer_width: Option<f32>,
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
    mount(ui, false);
}

fn mount(ui: &mut Ui, presented: bool) {
    let draft = signal(String::new());
    let count = signal(String::new());
    let spoken = signal(String::new());
    let previous = signal(false);
    let next = signal(false);
    let close = signal(false);

    let outer_width = signal(None);
    let shown = signal(true);
    let visibility = shown.clone();
    let build = |ui: &mut Ui| {
        let field = if presented {
            presentation::row(ui, outer_width.clone());
            presentation::input(ui, draft.clone())
        } else {
            let field = ui.input("Find in page", draft.clone());
            field.style(|| style! {grow: 1, shrink: 1, min_width: 0});
            field
        };
        field.automation_id("find.query");
        // Copy the binding into the payload before Eidos queues delivery.
        // The host must still discard retired generations when it receives them.
        let active = Rc::new(Cell::new(None::<NonZeroU64>));
        let binding = active.clone();
        let intents = ui.host_intents();
        let send = move |mut payload: Value| {
            if let Some(id) = binding.get() {
                payload["generation"] = json!(id);
            }
            intents.send(payload.to_string())
        };
        let edits = send.clone();
        field.on_committed_edit(move |query| {
            if !edits(json!({"edit": query})) {
                edits(json!({"error":"edit-undelivered"}));
            }
        });
        let submissions = send.clone();
        field.on_submit_with_modifiers(move |keys| {
            submissions(json!({"submit": {
                "shift": keys.shift, "control": keys.control,
                "alt": keys.alt, "command": keys.command
            }}));
        });

        let display = count.clone();
        let label = ui.text(move || display.get());
        label.automation_id("find.count");
        if presented {
            presentation::count(ui, &label, spoken.clone(), outer_width.clone());
        }
        let nonempty = count.clone();
        label.visible(move || nonempty.with(|text| !text.is_empty()));
        for (name, id, enabled) in [
            ("Find Previous", "find.previous", previous.clone()),
            ("Find Next", "find.next", next.clone()),
            ("Close Find", "find.close", close.clone()),
        ] {
            let clicks = send.clone();
            let clicked = move || {
                clicks(json!({"action": id}));
            };
            let button = if presented {
                presentation::button(ui, name, id, enabled, clicked)
            } else {
                let button = ui.button(name, clicked);
                button.style(move || style! {enabled: enabled.get()});
                button
            };
            button.automation_id(id);
        }

        ui.on_snapshot(move |bytes| {
            let state: Snapshot =
                serde_json::from_slice(bytes).map_err(|_| "Invalid Find snapshot")?;
            if state.outer_width.is_some_and(|w| !w.is_finite() || w <= 0.) {
                return Err("Invalid Find panel width".into());
            }
            if state.count.contains('\0')
                || state
                    .spoken_count
                    .as_ref()
                    .is_some_and(|s| s.contains('\0'))
                || state
                    .replace_query
                    .as_ref()
                    .is_some_and(|q| q.contains('\0'))
            {
                return Err("Invalid Find text".into());
            }
            // None sorts before every positive ID. Once bound, never downgrade.
            let current = active.get();
            if state.generation < current
                || (state.generation != current && state.replace_query.is_none())
            {
                return Err("Invalid Find generation transition".into());
            }
            active.set(state.generation);
            outer_width.set(state.outer_width);
            if let Some(query) = state.replace_query {
                draft.set(query);
            }
            count.set(state.count);
            spoken.set(state.spoken_count.unwrap_or_default());
            previous.set(state.previous);
            next.set(state.next);
            close.set(state.close);
            shown.set(state.shown);
            if state.select_all {
                field.focus_and_select_all();
            }
            Ok(())
        });
    };
    let row = if presented && cfg!(target_os = "windows") {
        ui.grid(style! {}, build)
    } else {
        ui.row(style! {gap: 9, padding: 12}, build)
    };
    row.visible(move || visibility.get());
}

pub fn surface() -> Ui {
    let mut ui = Ui::new("Find", "space.aven.findprobe", 600., 64.);
    find_view(&mut ui);
    ui
}

#[cfg(feature = "default-factory")]
eidos::app!(surface);

#[cfg(test)]
mod generation_tests;
