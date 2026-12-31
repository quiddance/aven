//! Passive command presentation. Only the owning Swift session knows the targets.
use serde::Deserialize;
use std::collections::HashSet;
use std::num::NonZeroU64;

#[derive(Deserialize, Clone, Copy, PartialEq, Eq, Hash)]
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

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    session: String,
    revision: u64,
    list: Vec<Row>,
    frequent: Vec<Row>,
}

impl Frame {
    fn valid(&self, session: &str, revision: u64) -> bool {
        let mut seen = HashSet::new();
        self.version == 1
            && self.session == session
            && self.revision == revision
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
    session: String,
    revision: u64,
    frame: Option<Frame>,
}

impl CommandRows {
    pub fn new(session: &str) -> Option<Self> {
        if session.len() != 36
            || !session.bytes().enumerate().all(|(i, b)| match i {
                8 | 13 | 18 | 23 => b == b'-',
                _ => b.is_ascii_digit() || (b'A'..=b'F').contains(&b),
            })
        {
            return None;
        }
        Some(Self {
            session: session.into(),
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
            .and_then(|data| serde_json::from_slice::<Frame>(data).ok())
            .filter(|frame| frame.valid(&self.session, revision));
        self.frame.is_some()
    }

    pub fn rows(&self) -> Option<Rows<'_>> {
        self.frame.as_ref().map(|frame| Rows {
            list: &frame.list,
            frequent: &frame.frequent,
        })
    }
}

pub struct Rows<'a> {
    pub list: &'a [Row],
    pub frequent: &'a [Row],
}
