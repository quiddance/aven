//! Inactive Move to submenu. The owner admits the tab and each destination.
use crate::{
    preferences::Object,
    session_menu::{destinations, MenuFrame, SessionMenu, Space},
};
use aven_desktop_identity::Id;
use eidos::Ui;
use serde::Deserialize;

const NEW: &str = "New Space…";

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
        if self.current >= self.spaces.len() {
            return None;
        }
        let items = destinations(self.spaces, "move", Some(self.current), Some(NEW))?;
        Some(MenuFrame {
            primary: None,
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
