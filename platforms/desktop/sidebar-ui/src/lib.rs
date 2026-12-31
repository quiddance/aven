//! Passive presentation data for one regular window. AvenCore owns order and visibility.
use serde::Deserialize;
use std::collections::HashSet;

#[derive(Deserialize, PartialEq, Eq, Hash)]
#[serde(try_from = "String")]
pub struct Id(String);

impl TryFrom<String> for Id {
    type Error = &'static str;

    fn try_from(value: String) -> Result<Self, Self::Error> {
        if value.len() != 36
            || !value.bytes().enumerate().all(|(i, b)| match i {
                8 | 13 | 18 | 23 => b == b'-',
                _ => b.is_ascii_digit() || (b'A'..=b'F').contains(&b),
            })
        {
            return Err("invalid sidebar identity");
        }
        Ok(Self(value))
    }
}

impl Id {
    pub fn as_str(&self) -> &str {
        &self.0
    }
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Tab {
    pub id: Id,
    pub title: String,
    pub active: bool,
    pub selected: bool,
}

#[derive(Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub enum Layout {
    SideBySide,
    Stacked,
    Columns,
    LeadingColumn,
    TrailingColumn,
    TopRow,
    BottomRow,
    Grid,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
pub enum Row {
    Essential {
        tab: Tab,
    },
    Pin {
        tab: Tab,
    },
    FolderPin {
        tab: Tab,
        folder: Id,
        depth: u8,
    },
    Regular {
        tab: Tab,
    },
    Folder {
        id: Id,
        parent: Option<Id>,
        name: String,
        path: String,
        depth: u8,
        collapsed: bool,
        live: bool,
    },
    Split {
        id: Id,
        layout: Layout,
        panes: Vec<Tab>,
    },
    Divider {},
    NewTab {},
}

/// Keys are local to one window and Space. A tab keeps its key when placement changes.
#[derive(Hash, PartialEq, Eq)]
pub enum Key<'a> {
    Tab(&'a Id),
    Folder(&'a Id),
    Split(&'a Id),
    Divider,
    NewTab,
}

impl Row {
    pub fn key(&self) -> Key<'_> {
        match self {
            Self::Essential { tab }
            | Self::Pin { tab }
            | Self::FolderPin { tab, .. }
            | Self::Regular { tab } => Key::Tab(&tab.id),
            Self::Folder { id, .. } => Key::Folder(id),
            Self::Split { id, .. } => Key::Split(id),
            Self::Divider {} => Key::Divider,
            Self::NewTab {} => Key::NewTab,
        }
    }

    pub fn tabs(&self) -> &[Tab] {
        match self {
            Self::Essential { tab }
            | Self::Pin { tab }
            | Self::FolderPin { tab, .. }
            | Self::Regular { tab } => std::slice::from_ref(tab),
            Self::Split { panes, .. } => panes,
            _ => &[],
        }
    }
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
pub struct Snapshot {
    version: u32,
    pub window: Id,
    pub space: Id,
    pub pins_collapsed: bool,
    pub rows: Vec<Row>,
}

impl Snapshot {
    fn valid(&self, window: &str, space: &str) -> bool {
        if self.version != 1 || self.window.as_str() != window || self.space.as_str() != space {
            return false;
        }
        let mut keys = HashSet::new();
        let mut tabs = HashSet::new();
        let mut active = false;
        for row in &self.rows {
            if !keys.insert(row.key()) {
                return false;
            }
            if let Row::Folder { name, path, .. } = row {
                if name.contains('\0') || path.contains('\0') {
                    return false;
                }
            }
            if let Row::Split { layout, panes, .. } = row {
                let count = match layout {
                    Layout::Stacked | Layout::SideBySide => 2,
                    Layout::Grid => 4,
                    _ => 3,
                };
                if panes.len() != count {
                    return false;
                }
            }
            for tab in row.tabs() {
                if tab.title.contains('\0') || !tabs.insert(&tab.id) || (active && tab.active) {
                    return false;
                }
                active |= tab.active;
            }
        }
        keys.contains(&Key::Divider) && keys.contains(&Key::NewTab)
    }
}

#[derive(Default)]
pub struct Sidebar(Option<Snapshot>);

impl Sidebar {
    pub fn snapshot(&self) -> Option<&Snapshot> {
        self.0.as_ref()
    }

    /// Apply synchronously to the current scope. Missing or rejected input clears previous private data.
    pub fn replace(&mut self, window: &str, space: &str, bytes: Option<&[u8]>) -> bool {
        self.0 = bytes
            .and_then(|data| serde_json::from_slice::<Snapshot>(data).ok())
            .filter(|snapshot| snapshot.valid(window, space));
        self.0.is_some()
    }
}
