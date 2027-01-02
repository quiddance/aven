//! A single owner-addressed ordinary tab. No display text or tab ID in callbacks.
use super::{Control, Item};
use aven_menu_view::{present, MoveFrame, Object, MOVE_TITLE};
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
    #[serde(default, deserialize_with = "present")]
    move_to: Option<Object<MoveFrame>>,
}

struct Grant {
    session: Id,
    presentation: Id,
    moves: Option<String>,
}

impl Grant {
    fn used(&self, id: &Id) -> bool {
        &self.session == id || self.moves.as_deref() == Some(id.as_str())
    }
}

#[derive(Clone)]
pub(super) struct Token(Rc<Grant>);

// A new grant changes the native menu revision even if the labels and flags
// are identical. Pending selections must address this exact opening.
impl PartialEq for Token {
    fn eq(&self, other: &Self) -> bool {
        Rc::ptr_eq(&self.0, &other.0)
    }
}
impl Eq for Token {}

#[derive(Clone)]
pub(super) struct Opening {
    token: Token,
    items: Rc<Vec<MenuItem<(Token, String)>>>,
}

impl PartialEq for Opening {
    fn eq(&self, other: &Self) -> bool {
        self.token == other.token
    }
}

impl Frame {
    fn project(self) -> Option<Opening> {
        let Self {
            session,
            presentation,
            move_to,
            duplicate,
            new_window,
            ..
        } = self;
        let token = Token(Rc::new(Grant {
            session,
            presentation,
            moves: move_to
                .as_ref()
                .map(|Object(m)| m.session.as_str().to_owned()),
        }));
        let key = |session: &Id, action: &str| {
            (token.clone(), format!("1|{}|1|{action}", session.as_str()))
        };
        let mut items = Vec::new();
        let mut labels = Vec::new();
        let mut add = |action, label: &'static str, enabled| {
            labels.push(label);
            items.push(MenuItem::Action {
                key: key(&token.0.session, action),
                label: label.into(),
                enabled,
                checked: None,
            });
        };
        add("duplicate", "Duplicate", duplicate);
        if !matches!(new_window, Availability::Hidden) {
            add(
                "window",
                "Show in New Window",
                matches!(new_window, Availability::Enabled),
            );
        }
        if let Some(Object(moves)) = move_to {
            labels.push(MOVE_TITLE);
            let children = moves.project(&labels, |suffix| key(&moves.session, &suffix))?;
            items.push(MenuItem::Submenu {
                label: MOVE_TITLE.into(),
                items: children,
            });
        }
        Some(Opening {
            token,
            items: Rc::new(items),
        })
    }
}

pub(super) type Emit = Box<dyn Fn(&[u8])>;

pub(super) struct Binding {
    last: RefCell<Option<Token>>,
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
        if bytes.len() > 128 * 1024 {
            return None;
        }
        let Object(frame): Object<Frame> = serde_json::from_slice(bytes).ok()?;
        let moves = frame.move_to.as_ref().map(|Object(m)| m);
        if frame.version != 1
            || frame.revision != 1
            || frame.window != snapshot.window
            || frame.space != snapshot.space
            || frame.presentation.as_str() != presentation
            || (moves.is_none() && bytes.len() > 4096)
            || moves
                .is_some_and(|m| m.version != 1 || m.revision != 1 || m.session == frame.session)
            || self.last.borrow().as_ref().is_some_and(|old| {
                old.0.used(&frame.session)
                    || moves.is_some_and(|m| old.0.used(&m.session))
                    || old.0.presentation == frame.presentation
            })
        {
            return None;
        }
        let index = snapshot
            .rows
            .iter()
            .position(|row| matches!(row, Row::Regular { tab } if tab.id == frame.tab))?;
        let opening = frame.project()?;
        *self.last.borrow_mut() = Some(opening.token.clone());
        Some((index, opening))
    }

    // Read the published rows, not just the keyed button's signal. The latter
    // can still carry the previous presentation until the outer batch ends.
    pub fn revoke(&self, expected: Option<&Token>) -> bool {
        let index = self.rows.with(|rows| {
            rows.iter().position(|row| {
                row.controls
                    .first()
                    .and_then(|c| c.menu.as_ref())
                    .is_some_and(|m| expected.is_none_or(|e| e == &m.token))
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
            move || {
                control.with(|c| {
                    c.menu
                        .as_ref()
                        .map(|m| m.items.as_ref().clone())
                        .unwrap_or_default()
                })
            },
            move |(opening, action)| {
                let Some(owner) = owner.upgrade() else { return };
                if owner.revoke(Some(&opening)) {
                    (owner.emit)(action.as_bytes());
                }
            },
        );
    }
}
