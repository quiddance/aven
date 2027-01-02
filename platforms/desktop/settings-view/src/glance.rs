//! Inactive standalone Glance header actions. The owner retains the destination IDs.
use crate::{
    preferences::Object,
    session_menu::{destinations, MenuFrame, Primary, SessionMenu, Space},
};
use aven_desktop_identity::Id;
use eidos::Ui;
use serde::Deserialize;

#[derive(Deserialize, PartialEq)]
#[serde(rename_all = "lowercase")]
enum Style {
    Mac,
    Windows,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    session: Id,
    revision: u64,
    style: Style,
    enabled: bool,
    spaces: Vec<Object<Space>>,
    current: usize,
}

impl Frame {
    fn project(self) -> Option<MenuFrame> {
        let Object(current) = self.spaces.get(self.current)?;
        let primary = Primary {
            title: format!("Open in {}", current.name),
            enabled: self.enabled && current.enabled,
            mac: self.style == Style::Mac,
            shortcut: (self.style == Style::Mac).then_some("⌘O"),
        };
        let mut items = destinations(self.spaces, "open", None, None)?;
        if !self.enabled {
            items.clear();
        }
        Some(MenuFrame {
            version: self.version,
            session: self.session,
            revision: self.revision,
            primary: Some(primary),
            items,
        })
    }
}

pub struct Glance(SessionMenu);

impl Glance {
    pub fn mount(ui: &mut Ui, session: &str, emit: impl Fn(&[u8]) + 'static) -> Option<Self> {
        SessionMenu::mount(ui, "Choose Space", session, emit).map(Self)
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.0.apply(revision, bytes, 128 * 1024, Frame::project)
    }
}
