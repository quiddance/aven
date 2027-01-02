//! Inactive Website Profile submenu. The owner resolves positions and checks access.
use crate::profile_menu::{ProfileMenu, Target};
use eidos::Ui;

pub struct WebsiteProfileMenu(ProfileMenu);

impl WebsiteProfileMenu {
    pub fn mount(ui: &mut Ui, session: &str, emit: impl Fn(&[u8]) + 'static) -> Option<Self> {
        ProfileMenu::mount(ui, session, Target::Website, emit).map(Self)
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.0.apply(revision, bytes)
    }
}
