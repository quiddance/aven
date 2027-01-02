//! Ordered profile choices. A checked row closes tracking without an owner request.
use super::{append_new, valid_choices, Id, MenuItem};
use serde::Deserialize;

const NEW: &str = "New Profile…";
const NONE: &str = "No Website Rule";

#[derive(Clone, Copy, PartialEq)]
pub enum ProfileTarget {
    Space,
    Website,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ProfileFrame {
    pub version: u8,
    pub session: Id,
    pub revision: u64,
    enabled: bool,
    profiles: Vec<String>,
    selected: usize,
}

impl ProfileFrame {
    fn valid_menu(&self, target: ProfileTarget) -> bool {
        if !self.enabled {
            return self.profiles.is_empty() && self.selected == 0;
        }
        let count = self.profiles.len();
        let labels = self.profiles.iter().map(String::as_str);
        match target {
            ProfileTarget::Space => self.selected < count && valid_choices(labels, Some(NEW), true),
            ProfileTarget::Website => {
                count > 0 && self.selected <= count && valid_choices(labels, Some(NONE), false)
            }
        }
    }

    pub fn project<K>(
        &self,
        target: ProfileTarget,
        key: impl Fn(Option<String>) -> K,
    ) -> Option<Vec<MenuItem<K>>> {
        if !self.valid_menu(target) {
            return None;
        }
        if !self.enabled {
            return Some(Vec::new());
        }
        let action = match target {
            ProfileTarget::Space => "assign",
            ProfileTarget::Website => "choose",
        };
        let first = (target == ProfileTarget::Website).then_some(NONE);
        let mut items: Vec<_> = first
            .into_iter()
            .chain(self.profiles.iter().map(String::as_str))
            .enumerate()
            .map(|(index, label)| MenuItem::Action {
                key: key((index != self.selected).then(|| format!("{action}|{index}"))),
                label: label.into(),
                enabled: true,
                checked: Some(index == self.selected),
            })
            .collect();
        if target == ProfileTarget::Space {
            append_new(&mut items, NEW, |suffix| key(Some(suffix)));
        }
        Some(items)
    }
}

impl ProfileTarget {
    pub fn title(self) -> &'static str {
        match self {
            Self::Space => "Set Profile",
            Self::Website => "Website Profile",
        }
    }
}
