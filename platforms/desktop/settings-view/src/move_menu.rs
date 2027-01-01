//! Inactive Move to submenu. The owner admits the tab and each destination.
use crate::{
    preferences::Object,
    session_menu::{append_new, valid_choices, MenuFrame, SessionMenu},
};
use aven_desktop_identity::Id;
use eidos::{MenuItem, Ui};
use serde::Deserialize;

const NEW: &str = "New Space…";

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Space {
    name: String,
    enabled: bool,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    session: Id,
    revision: u64,
    spaces: Vec<Object<Space>>,
    current: usize,
}

impl Frame {
    fn project(self) -> Option<MenuFrame> {
        let names = self.spaces.iter().map(|Object(space)| space.name.as_str());
        if self.current >= self.spaces.len() || !valid_choices(names, NEW, true) {
            return None;
        }
        let mut items = self
            .spaces
            .into_iter()
            .enumerate()
            .map(|(index, Object(space))| MenuItem::Action {
                // Eidos identifies every item by key, including disabled destinations.
                key: Some(format!("move|{index}")),
                label: space.name,
                enabled: space.enabled,
                // Mac permits choosing the current Space. Windows disables it.
                checked: (index == self.current).then_some(true),
            })
            .collect();
        append_new(&mut items, NEW);
        Some(MenuFrame {
            version: self.version,
            session: self.session,
            revision: self.revision,
            items,
        })
    }
}

pub struct MoveMenu(SessionMenu);

impl MoveMenu {
    pub fn mount(ui: &mut Ui, session: &str, emit: impl Fn(&[u8]) + 'static) -> Option<Self> {
        SessionMenu::mount(ui, "Move to", session, emit).map(Self)
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.0.apply(revision, bytes, 128 * 1024, Frame::project)
    }
}
