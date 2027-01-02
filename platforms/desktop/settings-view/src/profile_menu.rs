//! The opening determines the profile positions, fixed rows and owner request.
use crate::session_menu::{MenuFrame, SessionMenu};
use aven_menu_view::ProfileFrame;
pub(super) use aven_menu_view::ProfileTarget as Target;
use eidos::Ui;

pub(super) struct ProfileMenu {
    menu: SessionMenu,
    target: Target,
}

impl ProfileMenu {
    pub fn mount(
        ui: &mut Ui,
        session: &str,
        target: Target,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Some(Self {
            menu: SessionMenu::mount(ui, target.title(), session, emit)?,
            target,
        })
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.menu
            .apply(revision, bytes, 128 * 1024, |frame: ProfileFrame| {
                let items = frame.project(self.target, std::convert::identity)?;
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
