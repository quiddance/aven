//! Synthetic, non-shipping Find surface. Browser decisions belong to its host.
mod presentation;

// The WinUI builder checks the archive before linking a host that sends the
// second environment format. The shipping app does not link this probe.
#[cfg(all(target_os = "windows", feature = "windows-palette"))]
#[no_mangle]
pub static aven_find_windows_palette_v1: u8 = 1;

use aven_find_ui::{AcceleratorText, Appearance, FindIntent, FindSnapshot, FindView, HelpText};
use eidos::Ui;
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
                if spoken.is_some() {
                    return Err("Invalid Find match count".into());
                }
                aven_find_ui::match_labels(locale, *current, *total)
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
}

impl Delivery {
    fn check(&self, state: &Snapshot) -> Result<(), String> {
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
    let active = Rc::new(Delivery::default());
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
    let edits = active.clone();
    let appearance = if presented {
        Appearance::Desktop
    } else {
        Appearance::Plain
    };
    let view = FindView::mount(ui, appearance, move |intent| match intent {
        FindIntent::Edit(query) => {
            let queued = edits.advance() && send(json!({"edit": query}));
            if !queued {
                send(json!({"error":"edit-undelivered"}));
            }
            queued
        }
        FindIntent::Submit(keys) => send(json!({"submit": {
            "shift": keys.shift, "control": keys.control,
            "alt": keys.alt, "command": keys.command
        }})),
        FindIntent::Previous => send(json!({"action":"find.previous"})),
        FindIntent::Next => send(json!({"action":"find.next"})),
        FindIntent::Close => send(json!({"action":"find.close"})),
    });
    ui.on_snapshot(move |bytes| {
        let state: Snapshot = serde_json::from_slice(bytes).map_err(|_| "Invalid Find snapshot")?;
        let (count, spoken_count) = state.count.labels(state.spoken_count.as_deref())?;
        active.check(&state)?;
        view.apply(FindSnapshot {
            shown: state.shown,
            select_all: state.select_all,
            count,
            spoken_count,
            help: HelpText {
                previous: state.help.previous,
                next: state.help.next,
                close: state.help.close,
            },
            accelerator: AcceleratorText {
                query: state.accelerator.query,
                previous: state.accelerator.previous,
                next: state.accelerator.next,
            },
            outer_width: state.outer_width,
            previous: state.previous,
            next: state.next,
            close: state.close,
            replace_query: state.replace_query,
        })?;
        active.generation.set(state.generation);
        active.revision.set(state.query_revision);
        Ok(())
    });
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
