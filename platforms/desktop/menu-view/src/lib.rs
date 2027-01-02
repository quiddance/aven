//! Shared native menu projections. Owners authorize and resolve all actions.
use aven_desktop_identity::Id;
use eidos::MenuItem;
use serde::{Deserialize, Deserializer};

// Missing fields omit controls or content. Reject explicit null.
pub fn present<'de, D: Deserializer<'de>, T: Deserialize<'de>>(
    data: D,
) -> Result<Option<T>, D::Error> {
    T::deserialize(data).map(Some)
}

/// A derived struct accepts positional arrays too. Require named
/// fields even in nested records such as rule rows and permissions.
pub struct Object<T>(pub T);

impl<'de, T: Deserialize<'de>> Deserialize<'de> for Object<T> {
    fn deserialize<D: Deserializer<'de>>(data: D) -> Result<Self, D::Error> {
        struct Named<T>(std::marker::PhantomData<T>);
        impl<'de, T: Deserialize<'de>> serde::de::Visitor<'de> for Named<T> {
            type Value = Object<T>;
            fn expecting(&self, out: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
                out.write_str("an object with named fields")
            }
            fn visit_map<M: serde::de::MapAccess<'de>>(
                self,
                map: M,
            ) -> Result<Self::Value, M::Error> {
                T::deserialize(serde::de::value::MapAccessDeserializer::new(map)).map(Object)
            }
        }
        data.deserialize_map(Named(std::marker::PhantomData))
    }
}

pub fn valid_text(value: &str, limit: usize) -> bool {
    value.len() <= limit && !value.trim().is_empty() && !value.contains(char::is_control)
}

mod profiles;
pub use profiles::{ProfileFrame, ProfileTarget};

// Eidos menus.rs encodes a revision, record count and five u32s per record.
fn fits(records: usize, label_bytes: usize) -> bool {
    records <= 256 && 8 + 4 + 20 * records + label_bytes <= 64 * 1024
}

/// Account for the entire native tree, not just each independently valid child.
pub fn fits_menu<K>(items: &[MenuItem<K>]) -> bool {
    fn count<K>(items: &[MenuItem<K>], records: &mut usize, bytes: &mut usize) {
        *records += items.len();
        for item in items {
            match item {
                MenuItem::Action { label, .. } => *bytes += label.len(),
                MenuItem::Submenu { label, items } => {
                    *bytes += label.len();
                    count(items, records, bytes);
                }
                MenuItem::Separator => {}
            }
        }
    }
    let (mut records, mut bytes) = (0, 0);
    count(items, &mut records, &mut bytes);
    fits(records, bytes)
}

pub fn valid_choices<'a>(
    labels: impl ExactSizeIterator<Item = &'a str>,
    fixed: Option<&str>,
    separator: bool,
) -> bool {
    valid_with_parent(labels, fixed, separator, &[])
}

fn valid_with_parent<'a>(
    labels: impl ExactSizeIterator<Item = &'a str>,
    fixed: Option<&str>,
    separator: bool,
    parent: &[&str],
) -> bool {
    let records =
        parent.len() + labels.len() + usize::from(fixed.is_some()) + usize::from(separator);
    if !fits(records, 0) {
        return false;
    }
    let mut bytes = fixed.map_or(0, str::len);
    bytes += parent.iter().map(|label| label.len()).sum::<usize>();
    for label in labels {
        if !valid_text(label, 256) || label.contains(['\u{2028}', '\u{2029}']) {
            return false;
        }
        bytes += label.len();
    }
    fits(records, bytes)
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Space {
    pub name: String,
    pub enabled: bool,
}

pub fn destinations<K>(
    spaces: &[Object<Space>],
    action: &str,
    checked: Option<usize>,
    new: Option<&str>,
    parent: &[&str],
    key: impl Fn(String) -> K,
) -> Option<Vec<MenuItem<K>>> {
    let names = spaces.iter().map(|Object(space)| space.name.as_str());
    if !valid_with_parent(names, new, new.is_some(), parent) {
        return None;
    }
    let mut items = spaces
        .iter()
        .enumerate()
        .map(|(index, Object(space))| MenuItem::Action {
            key: key(format!("{action}|{index}")),
            label: space.name.clone(),
            enabled: space.enabled,
            checked: (checked == Some(index)).then_some(true),
        })
        .collect();
    if let Some(label) = new {
        append_new(&mut items, label, key);
    }
    Some(items)
}

pub fn append_new<K>(items: &mut Vec<MenuItem<K>>, label: &str, key: impl Fn(String) -> K) {
    items.push(MenuItem::Separator);
    items.push(MenuItem::Action {
        key: key("new".into()),
        label: label.into(),
        enabled: true,
        checked: None,
    });
}

pub const MOVE_TITLE: &str = "Move to";

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct MoveFrame {
    pub version: u8,
    pub session: Id,
    pub revision: u64,
    spaces: Vec<Object<Space>>,
    current: usize,
}

impl MoveFrame {
    /// Include every enclosing record (including the submenu title) in the budget.
    pub fn project<K>(
        &self,
        parent: &[&str],
        key: impl Fn(String) -> K,
    ) -> Option<Vec<MenuItem<K>>> {
        if self.current >= self.spaces.len() {
            return None;
        }
        destinations(
            &self.spaces,
            "move",
            Some(self.current),
            Some("New Space…"),
            parent,
            key,
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const PARENT: &[&str] = &["Duplicate", "Show in New Window", MOVE_TITLE];

    fn frame(count: usize) -> MoveFrame {
        MoveFrame {
            version: 1,
            revision: 1,
            session: Id::try_from("AAAAAAAA-BBBB-CCCC-DDDD-000000000001".to_owned()).unwrap(),
            current: 0,
            spaces: (0..count)
                .map(|index| {
                    Object(Space {
                        name: "Work".into(),
                        enabled: index != 0,
                    })
                })
                .collect(),
        }
    }

    #[test]
    fn projection_preserves_positions_checkmark_and_owner_permissions() {
        let menu = frame(2);
        let items = menu.project(PARENT, Some).unwrap();
        assert_eq!(items, menu.project(&[], Some).unwrap());
        assert_eq!(
            items,
            vec![
                MenuItem::Action {
                    key: Some("move|0".into()),
                    label: "Work".into(),
                    enabled: false,
                    checked: Some(true)
                },
                MenuItem::Action {
                    key: Some("move|1".into()),
                    label: "Work".into(),
                    enabled: true,
                    checked: None
                },
                MenuItem::Separator,
                MenuItem::Action {
                    key: Some("new".into()),
                    label: "New Space…".into(),
                    enabled: true,
                    checked: None
                }
            ]
        );
        assert!(frame(0).project(PARENT, Some).is_none());
    }

    #[test]
    fn whole_menu_budget_includes_submenu_title_separator_and_parent_actions() {
        assert!(frame(252).project(PARENT, Some).is_none());
        assert!(frame(252)
            .project(&["Duplicate", MOVE_TITLE], Some)
            .is_some());
        let mut menu = frame(251);
        // 256 records, 12 header bytes, 46 fixed label bytes, 60,358 destination bytes.
        for space in &mut menu.spaces[..250] {
            space.0.name = "x".repeat(241);
        }
        menu.spaces[250].0.name = "x".repeat(108);
        assert!(menu.project(PARENT, Some).is_some());
        menu.spaces[250].0.name.push('x');
        assert!(menu.project(PARENT, Some).is_none());
        assert!(menu.project(&[], Some).is_some());
    }
}
