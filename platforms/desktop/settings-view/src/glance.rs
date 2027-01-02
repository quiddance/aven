//! Inactive standalone Glance header actions. The owner retains the destination IDs.
mod header;
pub use aven_address_view::Host;
pub use header::GlanceHeader;

use crate::{
    preferences::Object,
    session_menu::{MenuFrame, Primary, SessionMenu},
};
use aven_desktop_identity::Id;
use aven_menu_view::{destinations, Space};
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
        let mut items = destinations(&self.spaces, "open", None, None, &[], Some)?;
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
        self.apply_for(revision, bytes, None)
    }

    fn apply_for(&mut self, revision: u64, bytes: Option<&[u8]>, mac: Option<bool>) -> bool {
        self.0.apply(revision, bytes, 128 * 1024, |frame: Frame| {
            if mac.is_some_and(|mac| mac != (frame.style == Style::Mac)) {
                return None;
            }
            frame.project()
        })
    }
}
