//! One owner-addressed sidebar menu. No display text or row identity in callbacks.
mod folder;
use super::{Control, Item};
use aven_menu_view::{
    fits_menu, present, valid_choices, MoveFrame, Object, ProfileFrame, ProfileTarget, MOVE_TITLE,
};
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
#[serde(deny_unknown_fields)]
struct CopyLink {
    style: String,
    enabled: bool,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Editing {
    style: String,
    icon: bool,
    rename: bool,
    #[serde(default, deserialize_with = "present")]
    muted: Option<bool>,
    #[serde(default, deserialize_with = "present")]
    placement: Option<bool>,
}

impl Editing {
    fn valid(&self, pin: bool, destinations: bool) -> bool {
        if self.style == "mac" {
            return self.icon && self.rename && self.muted.is_some() && self.placement.is_none();
        }
        // One Windows Spaces Manager grant covers both icon and audio.
        if self.icon != self.muted.is_some() || (!self.icon && !self.rename) {
            return false;
        }
        // WinUI's placement binder supplies Pin after Rename. The legacy
        // standalone Pin precedes Rename and cannot offer other destinations.
        match self.placement {
            Some(true) => self.rename && pin,
            Some(false) => false,
            None => !(self.rename && pin && destinations),
        }
    }
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Folders {
    style: String,
    labels: Vec<String>,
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
    copy_link: Option<Object<CopyLink>>,
    #[serde(default, deserialize_with = "present")]
    editing: Option<Object<Editing>>,
    #[serde(default, deserialize_with = "present")]
    split_view: Option<String>,
    #[serde(default, deserialize_with = "present")]
    pin: Option<String>,
    #[serde(default, deserialize_with = "present")]
    folders: Option<Object<Folders>>,
    #[serde(default, deserialize_with = "present")]
    essentials: Option<bool>,
    #[serde(default, deserialize_with = "present")]
    move_to: Option<Object<MoveFrame>>,
    #[serde(default, deserialize_with = "present")]
    website_profile: Option<Object<ProfileFrame>>,
}

struct Grant {
    // Only a tab menu can hand off to the inline tab editor.
    tab: Option<Id>,
    mac: bool,
    session: Id,
    presentation: Id,
    children: Vec<String>,
}

impl Grant {
    fn used(&self, id: &Id) -> bool {
        &self.session == id || self.children.iter().any(|child| child == id.as_str())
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

type Request = Option<(Token, String)>;

#[derive(Clone)]
pub(super) struct Opening {
    token: Token,
    items: Rc<Vec<MenuItem<Request>>>,
}

impl Opening {
    pub fn folder_platform(&self) -> Option<super::footer::Platform> {
        use super::footer::Platform;
        self.token.0.tab.is_none().then_some(if self.token.0.mac {
            Platform::Mac
        } else {
            Platform::Windows
        })
    }
}

impl PartialEq for Opening {
    fn eq(&self, other: &Self) -> bool {
        self.token == other.token
    }
}

impl Token {
    fn key(&self, session: &Id, suffix: &str) -> (Self, String) {
        (self.clone(), format!("1|{}|1|{suffix}", session.as_str()))
    }

    fn action(&self, suffix: &str, label: &str, enabled: bool) -> MenuItem<Request> {
        MenuItem::Action {
            key: Some(self.key(&self.0.session, suffix)),
            label: label.into(),
            enabled,
            checked: None,
        }
    }

    fn opening(self, items: Vec<MenuItem<Request>>) -> Option<Opening> {
        fits_menu(&items).then(|| Opening {
            token: self,
            items: Rc::new(items),
        })
    }
}

impl Frame {
    fn project(self, children: Vec<String>) -> Option<Opening> {
        let Self {
            session,
            presentation,
            move_to,
            website_profile,
            duplicate,
            new_window,
            copy_link,
            editing,
            split_view,
            pin,
            folders,
            essentials,
            ..
        } = self;
        // These offers may be omitted independently, but belong to one host.
        let mut styles = [
            copy_link.as_ref().map(|Object(link)| link.style.as_str()),
            editing.as_ref().map(|Object(edit)| edit.style.as_str()),
            split_view.as_deref(),
            pin.as_deref(),
            folders.as_ref().map(|Object(f)| f.style.as_str()),
            essentials.map(|_| "windows"),
        ]
        .into_iter()
        .flatten();
        let host = styles.next();
        if essentials == Some(false)
            || !matches!(host, None | Some("mac" | "windows"))
            || styles.any(|other| Some(other) != host)
        {
            return None;
        }
        let mac = host == Some("mac");
        let token = Token(Rc::new(Grant {
            tab: Some(self.tab),
            mac,
            session,
            presentation,
            children,
        }));
        let action = |suffix: &str, label: &str, enabled| token.action(suffix, label, enabled);
        let mut items = vec![action("duplicate", "Duplicate", duplicate)];
        if !matches!(new_window, Availability::Hidden) {
            items.push(action(
                "window",
                "Show in New Window",
                matches!(new_window, Availability::Enabled),
            ));
        }
        if split_view.is_some() {
            let index = if mac { 0 } else { items.len() };
            items.insert(index, action("split", "Open in Split View", true));
        }
        let mut commands = Vec::new();
        if let Some(Object(link)) = &copy_link {
            if !mac && !link.enabled {
                return None;
            }
            let title = if mac { "Copy Clean Link" } else { "Copy Link" };
            commands.push(action("copy", title, link.enabled));
            if mac {
                commands.push(action("exact", "Copy Exact URL", link.enabled));
                commands.push(MenuItem::Separator);
            }
        }
        let mut windows_rename = None;
        if let Some(Object(edit)) = &editing {
            if !edit.valid(pin.is_some(), folders.is_some() || essentials.is_some()) {
                return None;
            }
            if edit.icon {
                commands.push(action("icon", "Change Icon…", true));
            }
            if edit.rename {
                let rename = action("rename", "Rename…", true);
                if mac {
                    commands.push(rename);
                } else {
                    windows_rename = Some((rename, edit.placement.is_some()));
                }
            }
            if let Some(muted) = edit.muted {
                let (suffix, title) = if muted {
                    ("unmute", "Unmute")
                } else {
                    ("mute", "Mute")
                };
                commands.push(action(suffix, title, true));
            }
            if mac {
                commands.push(MenuItem::Separator);
            }
        }
        let index = if mac { 0 } else { items.len() };
        items.splice(index..index, commands);
        if let Some(Object(website)) = website_profile {
            let target = ProfileTarget::Website;
            let children = website.project(target, |choice| {
                choice.map(|suffix| token.key(&website.session, &suffix))
            })?;
            // The native submenu has no disabled representation. Omit it upstream.
            if children.is_empty() {
                return None;
            }
            items.push(MenuItem::Submenu {
                label: target.title().into(),
                items: children,
            });
        }
        let before_move = items.len();
        if let Some(Object(moves)) = move_to {
            let children = moves.project(&[], |suffix| Some(token.key(&moves.session, &suffix)))?;
            items.push(MenuItem::Submenu {
                label: MOVE_TITLE.into(),
                items: children,
            });
        }
        let before_pin = items.len();
        if pin.is_some() {
            if mac {
                items.push(MenuItem::Separator);
            }
            items.push(action("pin", "Pin", true));
        }
        if let Some((rename, placement)) = windows_rename {
            let index = if placement { before_pin } else { items.len() };
            items.insert(index, rename);
        }
        if essentials == Some(true) {
            items.push(action("essential", "Add to Essentials", true));
        }
        if let Some(Object(folders)) = folders.as_ref() {
            let labels = &folders.labels;
            if labels.is_empty() || !valid_choices(labels.iter().map(String::as_str), None, false) {
                return None;
            }
            let choices = labels
                .iter()
                .enumerate()
                .map(|(index, label)| action(&format!("folder|{index}"), label, true))
                .collect();
            let index = if mac { before_move } else { items.len() };
            items.insert(
                index,
                MenuItem::Submenu {
                    label: "Move to Folder".into(),
                    items: choices,
                },
            );
        }
        token.opening(items)
    }
}

pub(super) type Emit = Box<dyn Fn(&[u8])>;

pub(super) enum Source<'a> {
    Tab(&'a [u8]),
    Folder(&'a [u8]),
}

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

    pub fn matches_target(&self, presentation: &Id, tab: &Id, mac: bool) -> bool {
        self.last.borrow().as_ref().is_some_and(|last| {
            let grant = &last.0;
            &grant.presentation == presentation
                && grant.tab.as_ref() == Some(tab)
                && grant.mac == mac
        })
    }

    pub fn used(&self, session: &Id) -> bool {
        self.last
            .borrow()
            .as_ref()
            .is_some_and(|last| last.0.used(session))
    }

    fn current(
        &self,
        snapshot: &Snapshot,
        presentation: &str,
        scope: [&Id; 4],
        session: &Id,
    ) -> bool {
        let [window, space, _, token] = scope;
        window == &snapshot.window
            && space == &snapshot.space
            && token.as_str() == presentation
            && !scope.contains(&session)
            && !self
                .last
                .borrow()
                .as_ref()
                .is_some_and(|old| old.0.used(session) || &old.0.presentation == token)
    }

    pub fn grant(
        &self,
        snapshot: &Snapshot,
        presentation: &str,
        source: Source<'_>,
    ) -> Option<(usize, Opening)> {
        let (Source::Tab(bytes) | Source::Folder(bytes)) = source;
        if bytes.len() > 128 * 1024 {
            return None;
        }
        let (index, opening) = match source {
            Source::Tab(bytes) => self.tab(snapshot, presentation, bytes),
            Source::Folder(bytes) => self.folder(snapshot, presentation, bytes),
        }?;
        self.last.replace(Some(opening.token.clone()));
        Some((index, opening))
    }

    fn tab(
        &self,
        snapshot: &Snapshot,
        presentation: &str,
        bytes: &[u8],
    ) -> Option<(usize, Opening)> {
        let Object(frame): Object<Frame> = serde_json::from_slice(bytes).ok()?;
        // Only opaque menu sessions may cross back in an action payload.
        let scope = [&frame.window, &frame.space, &frame.tab, &frame.presentation];
        let aliases_scope = |session: &Id| scope.contains(&session);
        let mut children: Vec<String> = Vec::new();
        for (version, revision, session) in [
            frame
                .website_profile
                .as_ref()
                .map(|Object(f)| (f.version, f.revision, &f.session)),
            frame
                .move_to
                .as_ref()
                .map(|Object(f)| (f.version, f.revision, &f.session)),
        ]
        .into_iter()
        .flatten()
        {
            if version != 1
                || revision != 1
                || session == &frame.session
                || aliases_scope(session)
                || children.iter().any(|s| s == session.as_str())
                || self.used(session)
            {
                return None;
            }
            children.push(session.as_str().to_owned());
        }
        if frame.version != 1
            || frame.revision != 1
            || !self.current(snapshot, presentation, scope, &frame.session)
            || (children.is_empty() && frame.folders.is_none() && bytes.len() > 4096)
        {
            return None;
        }
        let index = snapshot
            .rows
            .iter()
            .position(|row| matches!(row, Row::Regular { tab } if tab.id == frame.tab))?;
        Some((index, frame.project(children)?))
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
            move |request| {
                let Some((opening, action)) = request else {
                    return;
                };
                let Some(owner) = owner.upgrade() else { return };
                if owner.revoke(Some(&opening)) {
                    (owner.emit)(action.as_bytes());
                }
            },
        );
    }
}
