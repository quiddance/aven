//! Inactive Set Profile submenu. The owner resolves positions and checks access.
use crate::{
    profiles::valid_text,
    session_menu::{MenuFrame, SessionMenu},
};
use aven_desktop_identity::Id;
use eidos::{MenuItem, Ui};
use serde::Deserialize;

const NEW: &str = "New Profile…";

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    session: Id,
    revision: u64,
    enabled: bool,
    profiles: Vec<String>,
    selected: usize,
}

impl Frame {
    fn valid_menu(&self) -> bool {
        if !self.enabled {
            return self.profiles.is_empty() && self.selected == 0;
        }
        let count = self.profiles.len();
        // Eidos menus.rs counts the separator and New Profile as records.
        // Include the menu revision, record count and five u32s per record.
        count <= 254
            && self.selected < count
            && self
                .profiles
                .iter()
                .all(|label| valid_text(label, 256) && !label.contains(['\u{2028}', '\u{2029}']))
            && 8 + 4
                + 20 * (count + 2)
                + NEW.len()
                + self.profiles.iter().map(String::len).sum::<usize>()
                <= 64 * 1024
    }

    fn items(&self) -> Vec<MenuItem<Option<String>>> {
        if !self.enabled {
            return Vec::new();
        }
        let mut items: Vec<_> = self
            .profiles
            .iter()
            .enumerate()
            .map(|(index, label)| MenuItem::Action {
                key: (index != self.selected).then(|| format!("assign|{index}")),
                label: label.clone(),
                enabled: true,
                checked: Some(index == self.selected),
            })
            .collect();
        items.push(MenuItem::Separator);
        items.push(MenuItem::Action {
            key: Some("new".into()),
            label: NEW.into(),
            enabled: true,
            checked: None,
        });
        items
    }
}

pub struct SpaceProfile(SessionMenu);

impl SpaceProfile {
    pub fn mount(ui: &mut Ui, session: &str, emit: impl Fn(&[u8]) + 'static) -> Option<Self> {
        SessionMenu::mount(ui, "Set Profile", session, emit).map(Self)
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.0.apply(revision, bytes, 128 * 1024, |frame: Frame| {
            frame.valid_menu().then(|| MenuFrame {
                version: frame.version,
                items: frame.items(),
                session: frame.session,
                revision: frame.revision,
            })
        })
    }
}
