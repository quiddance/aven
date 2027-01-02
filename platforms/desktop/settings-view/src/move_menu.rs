//! Inactive Move to submenu. The owner admits the tab and each destination.
use crate::session_menu::{MenuFrame, SessionMenu};
use aven_menu_view::{MoveFrame, MOVE_TITLE};
use eidos::Ui;

pub struct MoveMenu(SessionMenu);

impl MoveMenu {
    pub fn mount(ui: &mut Ui, session: &str, emit: impl Fn(&[u8]) + 'static) -> Option<Self> {
        SessionMenu::mount(ui, MOVE_TITLE, session, emit).map(Self)
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.0
            .apply(revision, bytes, 128 * 1024, |frame: MoveFrame| {
                let items = frame.project(&[], Some)?;
                Some(MenuFrame {
                    primary: None,
                    version: frame.version,
                    session: frame.session,
                    revision: frame.revision,
                    items,
                })
            })
    }
}
