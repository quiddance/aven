//! Synthetic, non-shipping Find surface. Browser decisions belong to its host.
mod presentation;

// The WinUI builder checks the archive before linking a host that sends the
// second environment format. The shipping app does not link this probe.
#[cfg(all(target_os = "windows", feature = "windows-palette"))]
#[no_mangle]
pub static aven_find_windows_palette_v1: u8 = 1;

use eidos::{signal, style, Ui};
use serde::Deserialize;
use serde_json::{json, Value};
use std::{cell::Cell, num::NonZeroU64, rc::Rc};

// Omission selects the legacy wire format. An explicit null is malformed.
fn positive_id<'de, D: serde::Deserializer<'de>>(input: D) -> Result<Option<NonZeroU64>, D::Error> {
    NonZeroU64::deserialize(input).map(Some)
}

#[derive(Default, Deserialize)]
#[serde(deny_unknown_fields)]
struct Help {
    previous: Option<String>,
    next: Option<String>,
    close: Option<String>,
}

#[derive(Clone, Default, Deserialize, PartialEq)]
#[serde(default, deny_unknown_fields)]
struct Accelerator {
    query: String,
    previous: String,
    next: String,
}

#[derive(Deserialize)]
#[serde(untagged, deny_unknown_fields)]
enum Count {
    Text(String),
    #[cfg(feature = "localized-counts")]
    Matches {
        locale: String,
        current: i64,
        total: i64,
    },
}

// Preserve null as an empty legacy label while distinguishing it from omission.
fn supplied_label<'de, D: serde::Deserializer<'de>>(input: D) -> Result<Option<String>, D::Error> {
    Option::<String>::deserialize(input).map(|text| Some(text.unwrap_or_default()))
}

impl Count {
    fn labels(&self, spoken: Option<&str>) -> Result<(String, String), String> {
        match self {
            Self::Text(text) => Ok((text.clone(), spoken.unwrap_or_default().into())),
            #[cfg(feature = "localized-counts")]
            Self::Matches {
                locale,
                current,
                total,
            } => {
                // Only this synthetic English phrase pair has reviewed wording.
                if spoken.is_some()
                    || locale != "en-US"
                    || *current < 0
                    || current > total
                    || (*current == 0 && *total != 0)
                {
                    return Err("Invalid Find match count".into());
                }
                let numbers = eidos::IntegerFormatter::new(locale)?;
                let text = format!("{} of {}", numbers.format(*current), numbers.format(*total));
                let name = format!("Match {text}");
                Ok((text, name))
            }
        }
    }
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Snapshot {
    #[serde(default, deserialize_with = "positive_id")]
    generation: Option<NonZeroU64>,
    #[serde(default, deserialize_with = "positive_id")]
    query_revision: Option<NonZeroU64>,
    #[serde(default = "default_shown")]
    shown: bool,
    #[serde(default)]
    select_all: bool,
    count: Count,
    #[serde(default, deserialize_with = "supplied_label")]
    spoken_count: Option<String>,
    #[serde(default)]
    help: Help,
    #[serde(default)]
    accelerator: Accelerator,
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

// The transport can veto navigation, but never grant it beyond host policy.
#[derive(Default)]
struct Delivery {
    generation: Cell<Option<NonZeroU64>>,
    revision: Cell<Option<NonZeroU64>>,
    blocked: Cell<bool>,
    allowed: Cell<(bool, bool)>,
}

impl Delivery {
    fn bind(&self, state: &Snapshot) -> Result<(), String> {
        let changed = state.generation != self.generation.get();
        let replacing = state.replace_query.is_some();
        if state.generation < self.generation.get() || (changed && !replacing) {
            return Err("Invalid Find generation transition".into());
        }
        let revision = state.query_revision;
        let current = self.revision.get();
        if (revision.is_some() && state.generation.is_none())
            || (current.is_some() && revision.is_none())
            || (!changed && !replacing && revision != current)
            || (!changed && replacing && current.is_some() && revision <= current)
        {
            return Err("Invalid Find query revision".into());
        }
        self.generation.set(state.generation);
        self.revision.set(revision);
        self.allowed.set((state.previous, state.next));
        if replacing {
            self.blocked.set(false);
        }
        Ok(())
    }

    fn advance(&self) -> bool {
        if let Some(current) = self.revision.get() {
            let Some(next) = current.checked_add(1) else {
                return false;
            };
            self.revision.set(Some(next));
        }
        true
    }
}

fn mount(ui: &mut Ui, presented: bool) {
    let draft = signal(String::new());
    let count = signal(String::new());
    let spoken = signal(String::new());
    let previous = signal(false);
    let next = signal(false);
    let close = signal(false);
    let previous_help = signal(None::<String>);
    let next_help = signal(None::<String>);
    let close_help = signal(None::<String>);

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
        #[cfg(feature = "windows-accelerator")]
        let accelerator = signal(Accelerator::default());
        #[cfg(feature = "windows-accelerator")]
        if presented {
            let keys = accelerator.clone();
            field.windows_accelerator_key(move || keys.with(|a| a.query.clone()));
        }
        // Copy the binding into the payload before Eidos queues delivery.
        // The host must still discard retired generations when it receives them.
        let active = Rc::new(Delivery::default());
        let gate = active.clone();
        let prev_button = previous.clone();
        let next_button = next.clone();
        let refresh = move || {
            let (back, forward) = gate.allowed.get();
            prev_button.set(back && !gate.blocked.get());
            next_button.set(forward && !gate.blocked.get());
        };
        let binding = active.clone();
        let intents = ui.host_intents();
        let send = move |mut payload: Value| {
            if let Some(id) = binding.generation.get() {
                payload["generation"] = json!(id);
            }
            if let Some(revision) = binding.revision.get() {
                if payload["action"] != "find.close" {
                    payload["query_revision"] = json!(revision);
                }
            }
            intents.send(payload.to_string())
        };
        let edits = send.clone();
        let delivery = active.clone();
        let update_buttons = refresh.clone();
        field.on_committed_edit(move |query| {
            let queued = delivery.advance() && edits(json!({"edit": query}));
            delivery.blocked.set(!queued);
            update_buttons();
            if !queued {
                edits(json!({"error":"edit-undelivered"}));
            }
        });
        let submissions = send.clone();
        let submission = active.clone();
        field.on_submit_with_modifiers(move |keys| {
            if submission.blocked.get() {
                return;
            }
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
        for (name, id, enabled, help) in [
            (
                "Find Previous",
                "find.previous",
                previous.clone(),
                previous_help.clone(),
            ),
            ("Find Next", "find.next", next.clone(), next_help.clone()),
            (
                "Close Find",
                "find.close",
                close.clone(),
                close_help.clone(),
            ),
        ] {
            let clicks = send.clone();
            let delivery = active.clone();
            let clicked = move || {
                if id == "find.close" || !delivery.blocked.get() {
                    clicks(json!({"action": id}));
                }
            };
            let button = if presented {
                presentation::button(ui, name, id, enabled, clicked)
            } else {
                let button = ui.button(name, clicked);
                button.style(move || style! {enabled: enabled.get()});
                button
            };
            let fallback = if presented { name } else { "" };
            button.tooltip(move || help.get().unwrap_or_else(|| fallback.into()));
            button.automation_id(id);
            #[cfg(feature = "windows-accelerator")]
            if presented && id != "find.close" {
                let keys = accelerator.clone();
                button.windows_accelerator_key(move || {
                    keys.with(|a| {
                        if id == "find.previous" {
                            a.previous.clone()
                        } else {
                            a.next.clone()
                        }
                    })
                });
            }
        }

        ui.on_snapshot(move |bytes| {
            let state: Snapshot =
                serde_json::from_slice(bytes).map_err(|_| "Invalid Find snapshot")?;
            let (text, name) = state.count.labels(state.spoken_count.as_deref())?;
            if state.outer_width.is_some_and(|w| !w.is_finite() || w <= 0.) {
                return Err("Invalid Find panel width".into());
            }
            if [&state.help.previous, &state.help.next, &state.help.close]
                .into_iter()
                .flatten()
                .chain([
                    &state.accelerator.query,
                    &state.accelerator.previous,
                    &state.accelerator.next,
                ])
                .any(|s| s.contains('\0'))
                || text.contains('\0')
                || name.contains('\0')
                || state
                    .replace_query
                    .as_ref()
                    .is_some_and(|q| q.contains('\0'))
            {
                return Err("Invalid Find text".into());
            }
            active.bind(&state)?;
            #[cfg(feature = "windows-accelerator")]
            accelerator.set(state.accelerator);
            previous_help.set(state.help.previous);
            next_help.set(state.help.next);
            close_help.set(state.help.close);
            outer_width.set(state.outer_width);
            if let Some(query) = state.replace_query {
                draft.set(query);
            }
            count.set(text);
            spoken.set(name);
            refresh();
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

#[cfg(test)]
mod help_tests;

#[cfg(test)]
mod count_tests {
    use super::*;

    fn labels(fields: &str) -> Result<(String, String), String> {
        let json = format!(r#"{{"previous":false,"next":false,"close":true,"count":{fields}}}"#);
        let state: Snapshot = serde_json::from_str(&json).map_err(|e| e.to_string())?;
        state.count.labels(state.spoken_count.as_deref())
    }

    #[test]
    fn legacy_labels_are_unmodified() {
        for (extra, name) in [
            ("", ""),
            (r#","spoken_count":null"#, ""),
            (r#","spoken_count":"custom""#, "custom"),
        ] {
            assert_eq!(
                labels(&format!(r#""1234 of 5678"{extra}"#)).unwrap(),
                ("1234 of 5678".into(), name.into())
            );
        }
    }

    #[test]
    fn structured_counts_require_an_explicit_feature() {
        let result = labels(r#"{"locale":"en-US","current":123456789,"total":987654321}"#);
        #[cfg(feature = "localized-counts")]
        assert_eq!(
            result.unwrap(),
            (
                "123,456,789 of 987,654,321".into(),
                "Match 123,456,789 of 987,654,321".into()
            )
        );
        #[cfg(not(feature = "localized-counts"))]
        assert!(result.is_err());
    }

    #[cfg(feature = "localized-counts")]
    #[test]
    fn match_counts_require_valid_ordinals_and_one_source_of_speech() {
        assert_eq!(
            labels(r#"{"locale":"en-US","current":0,"total":0}"#).unwrap(),
            ("0 of 0".into(), "Match 0 of 0".into())
        );
        for input in [
            r#"["en-US",1,2]"#,
            r#"{"locale":"de-DE","current":1,"total":2}"#,
            r#"{"locale":"en-US","current":0,"total":2}"#,
            r#"{"locale":"en-US","current":3,"total":2}"#,
            r#"{"locale":"en-US","current":-1,"total":2}"#,
            r#"{"locale":"en-US","current":1.5,"total":2}"#,
            r#"{"locale":"en-US","current":1,"total":9223372036854775808}"#,
            r#"{"locale":"en-US","current":1,"total":2,"total":3}"#,
            r#"{"locale":"en-US","current":1,"total":2,"extra":3}"#,
            r#"{"locale":"en-US","current":1,"total":2},"spoken_count":null"#,
            r#"{"locale":"en-US","current":1,"total":2},"spoken_count":"custom""#,
        ] {
            assert!(labels(input).is_err(), "{input}");
        }
    }
}
