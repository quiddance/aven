//! One inactive, synchronous host boundary per regular window.
use crate::{CommandScope, DesktopView, FindScope, Intent, Snapshot};
use aven_command_ui::CommandRows;
use aven_find_wire::Delivery;
use aven_sidebar_ui::{Id, Sidebar};
use eidos::{HostIntents, Ui};
use serde::Deserialize;
use serde_json::{json, value::RawValue};
use std::{
    cell::RefCell,
    num::NonZeroU64,
    rc::{Rc, Weak},
};

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame<'a> {
    version: u8,
    window: Id,
    revision: NonZeroU64,
    // Require explicit null for revocation. An omitted field is malformed.
    #[serde(borrow)]
    content: &'a RawValue,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Content<'a> {
    space: Id,
    sidebar_token: Id,
    #[serde(borrow)]
    sidebar: &'a RawValue,
    #[serde(borrow)]
    find: Option<&'a RawValue>,
    #[serde(borrow)]
    commands: Option<&'a RawValue>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Find<'a> {
    document: NonZeroU64,
    #[serde(borrow)]
    state: &'a RawValue,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Commands<'a> {
    session: Id,
    opening: NonZeroU64,
    revision: NonZeroU64,
    #[serde(borrow)]
    state: &'a RawValue,
}

// Derived struct deserializers also accept positional arrays. Require named objects here.
pub(super) fn object<'a, T: Deserialize<'a>>(data: &'a [u8]) -> Option<T> {
    if !data.trim_ascii_start().starts_with(b"{") {
        return None;
    }
    serde_json::from_slice(data).ok()
}

struct Window {
    view: DesktopView,
    space: Option<String>,
    find: Delivery,
    find_scope: Option<FindScope>,
    command_revision: Option<u64>,
}

/// The window ID must come from the owner, independently of the first frame.
/// Install once on a fresh UI. On rejection, send a newer clear or retire the host.
pub fn mount_window(ui: &mut Ui, window: String) -> Result<(), String> {
    let id = Id::try_from(window)?;
    let intents = ui.host_intents();
    let host = Rc::new_cyclic(|weak: &Weak<RefCell<Window>>| {
        let owner = weak.clone();
        let view = DesktopView::mount(ui, id.as_str().into(), move |intent| {
            owner.upgrade().is_some_and(|host| {
                host.try_borrow()
                    .is_ok_and(|state| state.emit(&intents, intent))
            })
        });
        RefCell::new(Window {
            view,
            space: None,
            find: Delivery::default(),
            find_scope: None,
            command_revision: None,
        })
    });
    ui.on_snapshot(move |bytes| {
        let frame = object(bytes).ok_or("Invalid desktop frame")?;
        host.borrow_mut()
            .receive(frame)
            .ok_or_else(|| "Rejected desktop frame".into())
    });
    Ok(())
}

impl Window {
    fn emit(&self, intents: &HostIntents, intent: Intent) -> bool {
        let (Some(space), Some(revision)) = (&self.space, self.view.latest) else {
            return false;
        };
        let send = |kind: &str, payload: String| {
            intents.send(
                json!({
                    "version":1, "window": self.view.window, "space":space,
                    "revision":revision, "kind":kind, "payload":payload
                })
                .to_string(),
            )
        };
        match intent {
            Intent::Sidebar(action) => {
                String::from_utf8(action.wire()).is_ok_and(|s| send("sidebar", s))
            }
            Intent::Find(scope, action) if self.find_scope.as_ref() == Some(&scope) => {
                self.find.emit(action, |s| send("find", s))
            }
            Intent::Find(..) => false,
            Intent::Command(event) => self
                .view
                .command_selection(&event)
                .and_then(|b| String::from_utf8(b).ok())
                .is_some_and(|s| send("commands", s)),
        }
    }

    // Preflight the complete transfer before touching any controls. Preserve the raw nested
    // bytes so duplicate keys reach each component's own decoder.
    fn receive(&mut self, frame: Frame<'_>) -> Option<()> {
        let window = frame.window.as_str();
        let revision = frame.revision.get();
        if frame.version != 1
            || window != self.view.window
            || self.view.latest.is_some_and(|r| revision <= r)
        {
            return None;
        }
        if frame.content.get() == "null" {
            self.view.apply(window, revision, None);
            self.space = None;
            self.find_scope = None;
            self.command_revision = None;
            return Some(());
        };
        let content: Content = object(frame.content.get().as_bytes())?;
        let space = content.space.as_str();
        let sidebar = content.sidebar.get().as_bytes();
        if !sidebar.starts_with(b"{") || !Sidebar::default().replace(window, space, Some(sidebar)) {
            return None;
        }
        let mut delivery = None;
        let find = if let Some(find) = content.find {
            let find: Find = object(find.get().as_bytes())?;
            let (next, state) = self
                .find
                .prepare(object(find.state.get().as_bytes())?)
                .ok()?;
            let generation = next.versioned_generation()?;
            let scope = FindScope {
                window: window.into(),
                space: space.into(),
                document: find.document.get(),
                presentation: generation,
            };
            if !state.shown
                || (self.find.versioned_generation() == Some(generation)
                    && self.find_scope.as_ref() != Some(&scope))
            {
                return None;
            }
            delivery = Some(next);
            Some((scope, state))
        } else {
            None
        };
        let input: Option<Commands> = match content.commands {
            Some(raw) => Some(object(raw.get().as_bytes())?),
            None => None,
        };
        let commands = if let Some(input) = &input {
            let session = input.session.as_str();
            let number = input.revision.get();
            match self.view.command_route() {
                Some(route) if route.scope().session == session => {
                    if route.scope().space != space
                        || input.opening.get() != route.generation
                        || self.command_revision.is_some_and(|r| number <= r)
                    {
                        return None;
                    }
                }
                _ if input.opening.get() != revision => return None,
                _ => {}
            }
            if !input.state.get().starts_with('{')
                || !CommandRows::new(session)?.replace(number, Some(input.state.get().as_bytes()))
            {
                return None;
            }
            Some(CommandScope {
                window: window.into(),
                space: space.into(),
                session: session.into(),
            })
        } else {
            None
        };
        let scope = find.as_ref().map(|(scope, _)| scope.clone());
        let snapshot = Snapshot {
            space,
            sidebar_token: content.sidebar_token.as_str(),
            sidebar,
            find,
            commands,
        };
        if !self.view.apply(window, revision, Some(snapshot)) {
            return None;
        }
        if let Some(input) = &input {
            let route = self.view.command_route()?;
            if !self.view.apply_commands(
                &route,
                input.revision.get(),
                Some(input.state.get().as_bytes()),
            ) {
                self.view.clear();
                return None;
            }
        }
        self.space = Some(space.into());
        self.command_revision = input.map(|c| c.revision.get());
        self.find_scope = scope;
        if let Some(next) = delivery {
            self.find = next;
        }
        Some(())
    }
}
