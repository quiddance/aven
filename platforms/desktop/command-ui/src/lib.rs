//! Passive command presentation. Only the owning Swift session knows the targets.
use aven_desktop_identity::Id;
use serde::{Deserialize, Deserializer};
use std::collections::HashSet;
use std::num::NonZeroU64;

#[derive(Deserialize, serde::Serialize, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
#[serde(transparent)]
pub struct Handle(NonZeroU64);

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Row {
    pub handle: Handle,
    pub title: String,
    pub detail: String,
    pub hint: String,
    pub enabled: bool,
    pub selected: bool,
}

/// The owner classifies the current query without sending its text or mode.
pub enum Empty {
    Start,
    Query,
    Commands,
    Provider(String),
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Split {
    Ready,
    NoPage,
    Full,
}

pub struct Status {
    pub split: Option<Split>,
    pub history_unavailable: bool,
    pub empty: Option<Empty>,
}

fn present<'de, D: Deserializer<'de>>(data: D) -> Result<Option<String>, D::Error> {
    String::deserialize(data).map(Some)
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct StatusFields {
    history_unavailable: bool,
    #[serde(default, deserialize_with = "present")]
    empty: Option<String>,
    #[serde(default, deserialize_with = "present")]
    provider: Option<String>,
    #[serde(default, deserialize_with = "present")]
    split: Option<String>,
}

// Require an object, not null or the positional form accepted by derived structs.
fn status<'de, D: Deserializer<'de>>(data: D) -> Result<Option<Status>, D::Error> {
    struct Named;
    impl<'de> serde::de::Visitor<'de> for Named {
        type Value = Status;
        fn expecting(&self, out: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
            out.write_str("a command status object")
        }
        fn visit_map<M: serde::de::MapAccess<'de>>(self, map: M) -> Result<Status, M::Error> {
            let fields =
                StatusFields::deserialize(serde::de::value::MapAccessDeserializer::new(map))?;
            let history_unavailable = fields.history_unavailable;
            let split = match fields.split.as_deref() {
                None => None,
                Some("ready") => Some(Split::Ready),
                Some("noPage") => Some(Split::NoPage),
                Some("full") => Some(Split::Full),
                _ => return Err(serde::de::Error::custom("invalid split guidance")),
            };
            let empty = match (fields.empty.as_deref(), fields.provider) {
                (None, None) if history_unavailable || split.is_some() => None,
                (Some("start"), None) => Some(Empty::Start),
                (Some("query"), None) if !history_unavailable => Some(Empty::Query),
                (Some("commands"), None) if !history_unavailable => Some(Empty::Commands),
                (Some("provider"), Some(name))
                    if !history_unavailable
                        && !name.trim().is_empty()
                        && !name
                            .chars()
                            .any(|c| c.is_control() || matches!(c, '\u{2028}' | '\u{2029}')) =>
                {
                    Some(Empty::Provider(name))
                }
                _ => return Err(serde::de::Error::custom("invalid command status")),
            };
            Ok(Status {
                split,
                history_unavailable,
                empty,
            })
        }
    }
    data.deserialize_map(Named).map(Some)
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    session: Id,
    revision: u64,
    list: Vec<Row>,
    frequent: Vec<Row>,
    #[serde(default, deserialize_with = "status")]
    status: Option<Status>,
}

impl Frame {
    fn valid(&self, session: &Id, revision: u64) -> bool {
        let mut seen = HashSet::new();
        self.version == 1
            && &self.session == session
            && self.revision == revision
            && self.status.as_ref().is_none_or(|s| {
                s.empty.is_some() == self.list.is_empty()
                    && (s.split.is_none()
                        || self.list.iter().any(|row| row.enabled && row.selected))
            })
            && self.list.iter().filter(|row| row.selected).count()
                == usize::from(!self.list.is_empty())
            && self.frequent.iter().all(|row| !row.selected)
            && self.list.iter().chain(&self.frequent).all(|row| {
                seen.insert(row.handle)
                    && [&row.title, &row.detail, &row.hint]
                        .iter()
                        .all(|text| !text.contains('\0'))
            })
    }
}

/// Bind one receiver to the independently supplied opening ID. Drop it on close.
pub struct CommandRows {
    session: Id,
    revision: u64,
    frame: Option<Frame>,
}

impl CommandRows {
    pub fn new(session: &str) -> Option<Self> {
        Some(Self {
            session: Id::try_from(session.to_owned()).ok()?,
            revision: 0,
            frame: None,
        })
    }

    /// Pass the current owner revision separately, including on denial. Never queue frames.
    pub fn replace(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.frame = None;
        if revision <= self.revision {
            return false;
        }
        self.revision = revision;
        self.frame = bytes
            .filter(|data| data.trim_ascii_start().starts_with(b"{"))
            .and_then(|data| serde_json::from_slice::<Frame>(data).ok())
            .filter(|frame| frame.valid(&self.session, revision));
        self.frame.is_some()
    }

    pub fn rows(&self) -> Option<Rows<'_>> {
        self.frame.as_ref().map(|frame| Rows {
            list: &frame.list,
            frequent: &frame.frequent,
            status: frame.status.as_ref(),
        })
    }
}

pub struct Rows<'a> {
    pub list: &'a [Row],
    pub frequent: &'a [Row],
    pub status: Option<&'a Status>,
}
