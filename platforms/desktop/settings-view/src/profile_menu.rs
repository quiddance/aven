//! The opening determines the profile positions, fixed rows and owner request.
use crate::{
    profiles::valid_text,
    session_menu::{MenuFrame, SessionMenu},
};
use aven_desktop_identity::Id;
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
        // The Space menu also needs a separator. Website index zero is No Website Rule.
        let (records, fixed) = match target {
            Target::Space if self.selected < count => (count + 2, NEW),
            Target::Website if count > 0 && self.selected <= count => (count + 1, NONE),
            _ => return false,
        };
        // Eidos menus.rs encodes a revision, record count and five u32s per record.
        records <= 256
            && self
                .profiles
                .iter()
                .all(|label| valid_text(label, 256) && !label.contains(['\u{2028}', '\u{2029}']))
            && 8 + 4
                + 20 * records
                + fixed.len()
                + self.profiles.iter().map(String::len).sum::<usize>()
                <= 64 * 1024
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
            items.push(MenuItem::Separator);
            items.push(MenuItem::Action {
                key: Some("new".into()),
                label: NEW.into(),
                enabled: true,
                checked: None,
            });
        }
        Some(MenuFrame {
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
