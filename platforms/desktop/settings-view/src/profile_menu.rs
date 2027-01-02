//! The opening determines the profile positions, fixed rows and owner request.
use crate::session_menu::{MenuFrame, SessionMenu};
use aven_desktop_identity::Id;
use aven_menu_view::{append_new, valid_choices};
use eidos::{MenuItem, Ui};
use serde::Deserialize;

const NEW: &str = "New Profile…";
const NONE: &str = "No Website Rule";

#[derive(Clone, Copy, PartialEq)]
pub(super) enum Target {
    Space,
    Website,
}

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
    fn valid_menu(&self, target: Target) -> bool {
        if !self.enabled {
            return self.profiles.is_empty() && self.selected == 0;
        }
        let count = self.profiles.len();
        let labels = self.profiles.iter().map(String::as_str);
        match target {
            Target::Space => self.selected < count && valid_choices(labels, Some(NEW), true),
            Target::Website => {
                count > 0 && self.selected <= count && valid_choices(labels, Some(NONE), false)
            }
        }
    }

    fn project(mut self, target: Target) -> Option<MenuFrame> {
        if !self.valid_menu(target) {
            return None;
        }
        let action = match target {
            Target::Space => "assign",
            Target::Website => {
                if self.enabled {
                    self.profiles.insert(0, NONE.into());
                }
                "choose"
            }
        };
        let mut items: Vec<_> = self
            .profiles
            .into_iter()
            .enumerate()
            .map(|(index, label)| MenuItem::Action {
                key: (index != self.selected).then(|| format!("{action}|{index}")),
                label,
                enabled: true,
                checked: Some(index == self.selected),
            })
            .collect();
        if self.enabled && target == Target::Space {
            append_new(&mut items, NEW, Some);
        }
        Some(MenuFrame {
            primary: None,
            version: self.version,
            session: self.session,
            revision: self.revision,
            items,
        })
    }
}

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
        let title = match target {
            Target::Space => "Set Profile",
            Target::Website => "Website Profile",
        };
        Some(Self {
            menu: SessionMenu::mount(ui, title, session, emit)?,
            target,
        })
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.menu
            .apply(revision, bytes, 128 * 1024, |frame: Frame| {
                frame.project(self.target)
            })
    }
}
