use super::Host;
use aven_desktop_identity::Id;
use serde::{Deserialize, Deserializer};
use serde_json::value::RawValue;
use std::collections::HashSet;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub(super) struct Frame {
    version: u8,
    pub window: Id,
    pub token: Id,
    #[serde(deserialize_with = "objects")]
    pub rows: Vec<Row>,
}

#[derive(Deserialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub(super) struct Row {
    pub id: Id,
    pub title: String,
    pub status: String,
    pub running: bool,
    #[serde(default, deserialize_with = "fraction")]
    pub progress: Option<f64>,
    #[serde(deserialize_with = "objects")]
    pub actions: Vec<Choice>,
    #[serde(default, deserialize_with = "menu")]
    pub menu: Vec<MenuChoice>,
}

#[derive(Deserialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub(super) struct MenuChoice {
    pub action: String,
    pub label: String,
    pub enabled: bool,
}

fn menu<'de, D: Deserializer<'de>>(d: D) -> Result<Vec<MenuChoice>, D::Error> {
    use serde::de::Error;
    let choices: Vec<MenuChoice> = objects(d)?;
    let mut seen = HashSet::new();
    if choices.is_empty()
        || !choices.iter().all(|choice| {
            matches!(
                choice.action.as_str(),
                "open"
                    | "copyFile"
                    | "preview"
                    | "reveal"
                    | "pause"
                    | "resume"
                    | "cancel"
                    | "copyLink"
                    | "remove"
            ) && seen.insert(&choice.action)
                && text(&choice.label)
                && choice.label.len() <= 256
                && !choice.label.contains(['\u{2028}', '\u{2029}'])
        })
    {
        return Err(D::Error::custom("invalid download menu"));
    }
    Ok(choices)
}

#[derive(Deserialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub(super) struct Choice {
    pub action: Action,
    pub label: String,
    pub name: String,
}

#[derive(Deserialize, Clone, Copy, PartialEq)]
#[serde(rename_all = "lowercase")]
pub(super) enum Action {
    Pause,
    Resume,
    Cancel,
}

// Reject positional arrays at every object boundary without losing duplicate keys.
fn objects<'de, D: Deserializer<'de>, T: Deserialize<'de>>(d: D) -> Result<Vec<T>, D::Error> {
    use serde::de::Error;
    Vec::<&'de RawValue>::deserialize(d)?
        .into_iter()
        .map(|raw| {
            if !raw.get().starts_with('{') {
                return Err(D::Error::custom("expected object"));
            }
            serde_json::from_str(raw.get()).map_err(|_| D::Error::custom("invalid object"))
        })
        .collect()
}

fn fraction<'de, D: Deserializer<'de>>(d: D) -> Result<Option<f64>, D::Error> {
    f64::deserialize(d).map(Some)
}

fn text(s: &str) -> bool {
    !s.trim().is_empty() && !s.chars().any(char::is_control)
}

impl Frame {
    pub fn decode(bytes: &[u8], host: &Host) -> Option<Self> {
        if bytes.len() > 1 << 20 || !bytes.trim_ascii_start().starts_with(b"{") {
            return None;
        }
        let frame: Self = serde_json::from_slice(bytes).ok()?;
        let mut ids = HashSet::new();
        let valid = frame.rows.iter().all(|row| {
            use Action::*;
            let actions: Vec<_> = row.actions.iter().map(|a| a.action).collect();
            let order = match host {
                #[cfg(target_vendor = "apple")]
                Host::Mac => matches!(actions.as_slice(), [] | [Pause | Resume]),
                Host::Windows { .. } => matches!(
                    actions.as_slice(),
                    [] | [Pause | Resume | Cancel] | [Pause | Resume, Cancel]
                ),
            };
            ids.insert(&row.id)
                && text(&row.title)
                && text(&row.status)
                && row
                    .progress
                    .is_none_or(|v| row.running && (0.0..=1.0).contains(&v))
                && order
                && row.actions.iter().all(|a| text(&a.name) && text(&a.label))
        });
        (valid && frame.version == 1).then_some(frame)
    }
}
