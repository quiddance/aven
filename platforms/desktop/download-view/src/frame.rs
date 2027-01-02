use super::{filter::Filter, Host};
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
    #[serde(default, deserialize_with = "filter")]
    pub filter: Option<Filter>,
    #[serde(default, deserialize_with = "empty")]
    pub empty: Option<Empty>,
}

#[derive(Clone, Copy, PartialEq)]
pub(super) enum Empty {
    Downloads,
    Matches,
}

fn empty<'de, D: Deserializer<'de>>(d: D) -> Result<Option<Empty>, D::Error> {
    match String::deserialize(d)?.as_str() {
        "downloads" => Ok(Some(Empty::Downloads)),
        "matches" => Ok(Some(Empty::Matches)),
        _ => Err(serde::de::Error::custom("invalid empty results")),
    }
}

#[derive(Deserialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub(super) struct Row {
    pub id: Id,
    pub title: String,
    pub status: String,
    #[serde(default, deserialize_with = "string")]
    pub day: Option<String>,
    #[serde(default, deserialize_with = "string")]
    pub age: Option<String>,
    #[serde(default, deserialize_with = "string")]
    pub site: Option<String>,
    pub running: bool,
    #[serde(rename = "openName", default, deserialize_with = "string")]
    pub open_name: Option<String>,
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
                && menu_label(&choice.label)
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
    Reveal,
}

impl Action {
    pub fn verb(self) -> &'static str {
        match self {
            Self::Pause => "pause",
            Self::Resume => "resume",
            Self::Cancel => "cancel",
            Self::Reveal => "reveal",
        }
    }
}

// Reject positional arrays at every object boundary without losing duplicate keys.
fn objects<'de, D: Deserializer<'de>, T: Deserialize<'de>>(d: D) -> Result<Vec<T>, D::Error> {
    Vec::<&'de RawValue>::deserialize(d)?
        .into_iter()
        .map(object)
        .collect()
}

fn object<'de, T: Deserialize<'de>, E: serde::de::Error>(raw: &'de RawValue) -> Result<T, E> {
    if !raw.get().starts_with('{') {
        return Err(E::custom("expected object"));
    }
    serde_json::from_str(raw.get()).map_err(|_| E::custom("invalid object"))
}

fn filter<'de, D: Deserializer<'de>>(d: D) -> Result<Option<Filter>, D::Error> {
    object(<&RawValue>::deserialize(d)?).map(Some)
}

fn string<'de, D: Deserializer<'de>>(d: D) -> Result<Option<String>, D::Error> {
    String::deserialize(d).map(Some)
}

fn fraction<'de, D: Deserializer<'de>>(d: D) -> Result<Option<f64>, D::Error> {
    f64::deserialize(d).map(Some)
}

pub(super) fn menu_label(s: &str) -> bool {
    text(s) && s.len() <= 256 && !s.contains(['\u{2028}', '\u{2029}'])
}

fn text(s: &str) -> bool {
    !s.trim().is_empty() && !s.chars().any(char::is_control)
}

// Only an owner-projected DNS name may accompany the age. Never parse URLs here.
fn site_valid(site: &str) -> bool {
    site.len() <= 253
        && site
            .rsplit_once('.')
            .is_some_and(|(_, last)| last.bytes().any(|b| b.is_ascii_alphabetic()))
        && site.split('.').all(|label| {
            (1..=63).contains(&label.len())
                && !label.starts_with('-')
                && !label.ends_with('-')
                && label
                    .bytes()
                    .all(|b| b.is_ascii_alphanumeric() || b == b'-')
        })
}

impl Frame {
    pub fn decode(bytes: &[u8], host: &Host, reveal_available: bool, recent: bool) -> Option<Self> {
        if bytes.len() > 1 << 20 || !bytes.trim_ascii_start().starts_with(b"{") {
            return None;
        }
        let frame: Self = serde_json::from_slice(bytes).ok()?;
        if frame.filter.as_ref().is_some_and(|f| recent || !f.valid())
            || (frame.empty.is_some() && (frame.filter.is_none() || !frame.rows.is_empty()))
            || (frame.rows.iter().any(|r| r.day.is_some())
                && (frame.filter.is_none() || frame.rows.first()?.day.is_none()))
        {
            return None;
        }
        let mut ids = HashSet::new();
        let valid = frame.rows.iter().all(|row| {
            use Action::*;
            let actions: Vec<_> = row.actions.iter().map(|a| a.action).collect();
            let order = match host {
                #[cfg(target_vendor = "apple")]
                Host::Mac => matches!(actions.as_slice(), [] | [Pause | Resume | Reveal]),
                // The owner chooses the direct control. A Library shortcut cannot
                // grant an operation omitted or disabled in the same row's menu.
                Host::Windows { .. } if !row.menu.is_empty() => match actions.as_slice() {
                    [] => true,
                    [action @ (Pause | Resume | Reveal)] => row
                        .menu
                        .iter()
                        .any(|entry| entry.enabled && entry.action == action.verb()),
                    _ => false,
                },
                Host::Windows { .. } => matches!(
                    actions.as_slice(),
                    [] | [Pause | Resume | Cancel] | [Pause | Resume, Cancel]
                ),
            };
            let compact_completed = recent
                && !row.running
                && row.progress.is_none()
                && row.menu.is_empty()
                && (actions.is_empty() || (host.mac() && actions == [Reveal]));
            let open_valid = row.open_name.as_ref().is_none_or(|name| {
                compact_completed
                    && name.len() <= 4096
                    && !name.contains(['\u{2028}', '\u{2029}'])
                    && if host.mac() {
                        *name == format!("{}, {}", row.title, row.status)
                    } else {
                        *name == format!("Open {}", row.title)
                    }
            });
            let age_valid = match &row.age {
                None => row.site.is_none(),
                Some(age) => {
                    compact_completed
                        && age.len() <= 256
                        && text(age)
                        && !age.contains(['\u{2028}', '\u{2029}'])
                        && row.site.as_deref().is_none_or(site_valid)
                }
            };
            ids.insert(&row.id)
                && row.day.as_deref().is_none_or(menu_label)
                && age_valid
                && open_valid
                && text(&row.title)
                && text(&row.status)
                && row
                    .progress
                    .is_none_or(|v| row.running && (0.0..=1.0).contains(&v))
                && order
                && (reveal_available || !actions.contains(&Reveal))
                && row.actions.iter().all(|a| text(&a.name) && text(&a.label))
        });
        (valid && frame.version == 1).then_some(frame)
    }
}
