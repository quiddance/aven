//! Images stay outside the window snapshot and are borrowed only for this call.
use super::{mount, Body, Host, RefCell, RenameHandle, Ui, Weak, Window};

pub enum ArtworkTarget<'a> {
    Essential(&'a str),
    Row(&'a str),
}

pub struct ArtworkHandle(Weak<RefCell<Window>>);

pub fn mount_window_with_artwork(
    ui: &mut Ui,
    window: String,
    host: Host,
) -> Result<ArtworkHandle, String> {
    mount(ui, window, Some(host), Body::Page).map(|handle| handle.artwork())
}

impl RenameHandle {
    /// Use the same weak root when either tab editor is available.
    pub fn artwork(&self) -> ArtworkHandle {
        ArtworkHandle(self.0.clone())
    }
}

impl Window {
    pub(super) fn revoke_artwork(&self) {
        if self.artwork.take().is_some() {
            self.view.sidebar.withdraw_artwork();
        }
    }
}

impl ArtworkHandle {
    fn current(&self, root: u64, presentation: &str, apply: impl FnOnce(&Window) -> bool) -> bool {
        let Some(host) = self.0.upgrade() else {
            return false;
        };
        // Reject reentry while publishing a frame or forwarding a host interaction.
        let Ok(state) = host.try_borrow_mut() else {
            return false;
        };
        let matches = state
            .artwork
            .borrow()
            .as_ref()
            .is_some_and(|token| token.as_str() == presentation);
        state.view.latest == Some(root) && matches && apply(&state)
    }

    /// The origin supplies an independently scoped target and per-tab revision.
    /// A current None clears that face and consumes the revision, returning false.
    pub fn apply(
        &self,
        root: u64,
        presentation: &str,
        target: ArtworkTarget<'_>,
        revision: u64,
        delivery: Option<(&[u8], &[u8])>,
    ) -> bool {
        self.current(root, presentation, |state| {
            let Some((platform, _)) = &state.view.heading else {
                return false;
            };
            let sidebar = &state.view.sidebar;
            match target {
                ArtworkTarget::Essential(tab) => {
                    sidebar.apply_essential_icon(*platform, presentation, tab, revision, delivery)
                }
                ArtworkTarget::Row(tab) => {
                    sidebar.apply_row_icon(*platform, presentation, tab, revision, delivery)
                }
            }
        })
    }

    /// Withdraw presentation-wide authority after an admission change, even
    /// if the host cannot immediately publish a replacement window frame.
    pub fn revoke(&self, root: u64, presentation: &str) -> bool {
        self.current(root, presentation, |state| {
            state.revoke_artwork();
            true
        })
    }
}
