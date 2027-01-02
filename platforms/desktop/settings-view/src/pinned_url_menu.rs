//! Inactive Edit Pinned Page submenu for an owner-authorized ordinary pin.
use crate::session_menu::{MenuFrame, SessionMenu};
use aven_desktop_identity::Id;
use eidos::{MenuItem, Ui};
use serde::Deserialize;

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct Frame {
    version: u8,
    session: Id,
    revision: u64,
    can_replace: bool,
}

pub struct PinnedURLMenu(SessionMenu);

impl PinnedURLMenu {
    pub fn mount(ui: &mut Ui, session: &str, emit: impl Fn(&[u8]) + 'static) -> Option<Self> {
        SessionMenu::mount(ui, "Edit Pinned Page", session, emit).map(Self)
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.0.apply(revision, bytes, 4096, |frame: Frame| {
            Some(MenuFrame {
                primary: None,
                version: frame.version,
                session: frame.session,
                revision: frame.revision,
                items: vec![
                    MenuItem::Action {
                        key: frame.can_replace.then(|| "replace".into()),
                        label: "Replace Pinned URL with Current".into(),
                        enabled: frame.can_replace,
                        checked: None,
                    },
                    MenuItem::Action {
                        key: Some("edit".into()),
                        label: "Edit…".into(),
                        enabled: true,
                        checked: None,
                    },
                ],
            })
        })
    }
}
