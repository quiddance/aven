//! A single owner-addressed ordinary tab. No display text or tab ID in callbacks.
use super::{Control, Item};
use aven_sidebar_ui::{Id, Row, Snapshot};
use eidos::{Element, MenuItem, Signal, Ui};
use serde::Deserialize;
use std::{cell::RefCell, rc::Rc};

#[derive(Deserialize)]
#[serde(rename_all = "lowercase")]
enum Availability {
    Hidden,
    Disabled,
    Enabled,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct Frame {
    version: u8,
    session: Id,
    revision: u64,
    window: Id,
    space: Id,
    presentation: Id,
    tab: Id,
    duplicate: bool,
    new_window: Availability,
}

#[derive(Clone)]
pub(super) struct Opening(Rc<Frame>);

// A new grant changes the native menu revision even if the labels and flags
// are identical. Pending selections must address this exact opening.
impl PartialEq for Opening {
    fn eq(&self, other: &Self) -> bool {
        Rc::ptr_eq(&self.0, &other.0)
    }
}
impl Eq for Opening {}

impl Opening {
    fn actions(&self) -> Vec<MenuItem<(Self, &'static str)>> {
        let action = |key, label: &str, enabled| MenuItem::Action {
            key: (self.clone(), key),
            label: label.into(),
            enabled,
            checked: None,
        };
        let mut items = vec![action("duplicate", "Duplicate", self.0.duplicate)];
        if !matches!(self.0.new_window, Availability::Hidden) {
            items.push(action(
                "window",
                "Show in New Window",
                matches!(self.0.new_window, Availability::Enabled),
            ));
        }
        items
    }
}

pub(super) type Emit = Box<dyn Fn(&[u8])>;

pub(super) struct Binding {
    last: RefCell<Option<Opening>>,
    emit: Emit,
    rows: Signal<Vec<Item>>,
}

impl Binding {
    pub fn new(rows: Signal<Vec<Item>>, emit: Emit) -> Self {
        Self {
            last: RefCell::new(None),
            emit,
            rows,
        }
    }

    pub fn grant(
        &self,
        snapshot: &Snapshot,
        presentation: &str,
        bytes: &[u8],
    ) -> Option<(usize, Opening)> {
        if bytes.len() > 4096 || !bytes.trim_ascii_start().starts_with(b"{") {
            return None;
        }
        let frame: Frame = serde_json::from_slice(bytes).ok()?;
        if frame.version != 1
            || frame.revision != 1
            || frame.window != snapshot.window
            || frame.space != snapshot.space
            || frame.presentation.as_str() != presentation
            || self.last.borrow().as_ref().is_some_and(|old| {
                old.0.session == frame.session || old.0.presentation == frame.presentation
            })
        {
            return None;
        }
        let index = snapshot
            .rows
            .iter()
            .position(|row| matches!(row, Row::Regular { tab } if tab.id == frame.tab))?;
        let opening = Opening(Rc::new(frame));
        *self.last.borrow_mut() = Some(opening.clone());
        Some((index, opening))
    }

    // Read the published rows, not just the keyed button's signal. The latter
    // can still carry the previous presentation until the outer batch ends.
    pub fn revoke(&self, expected: Option<&Opening>) -> bool {
        let index = self.rows.with(|rows| {
            rows.iter().position(|row| {
                row.controls
                    .first()
                    .and_then(|c| c.menu.as_ref())
                    .is_some_and(|m| expected.is_none_or(|e| e == m))
            })
        });
        let Some(index) = index else { return false };
        self.rows.update(|rows| rows[index].controls[0].menu = None);
        true
    }

    pub fn attach(self: &Rc<Self>, ui: &mut Ui, button: &Element, control: Signal<Control>) {
        let owner = Rc::downgrade(self);
        ui.context_menu(
            button,
            move || control.with(|c| c.menu.as_ref().map(Opening::actions).unwrap_or_default()),
            move |(opening, action)| {
                let Some(owner) = owner.upgrade() else { return };
                if owner.revoke(Some(&opening)) {
                    (owner.emit)(format!("1|{}|1|{action}", opening.0.session.as_str()).as_bytes());
                }
            },
        );
    }
}
