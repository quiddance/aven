//! One inactive, synchronous host boundary per regular window.
use crate::{CommandScope, DesktopView, FindScope, Intent, Snapshot};
use aven_command_ui::CommandRows;
use aven_find_wire::Delivery;
use aven_sidebar_ui::{Id, Sidebar};
use aven_toolbar_view::{Host, ToolbarView};
use eidos::{style, HostIntents, Ui};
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
    #[serde(borrow, default, deserialize_with = "present")]
    toolbar: Option<&'a RawValue>,
    #[serde(borrow, default, deserialize_with = "present")]
    focus_page: Option<&'a RawValue>,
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

// Distinguish an absent toolbar from an unsolicited explicit null.
fn present<'de, D: serde::Deserializer<'de>>(d: D) -> Result<Option<&'de RawValue>, D::Error> {
    <&RawValue>::deserialize(d).map(Some)
}

struct Window {
    toolbar: Option<ToolbarView>,
    view: DesktopView,
    space: Option<String>,
    find: Delivery,
    find_scope: Option<FindScope>,
    command_revision: Option<u64>,
}

/// The window ID must come from the owner, independently of the first frame.
/// Install once on a fresh UI. On rejection, send a newer clear or retire the host.
pub fn mount_window(ui: &mut Ui, window: String) -> Result<(), String> {
    mount(ui, window, None, Body::Controls)
}

/// Mount a regular window requiring a complete toolbar with every non-null frame.
pub fn mount_window_with_toolbar(ui: &mut Ui, window: String, host: Host) -> Result<(), String> {
    mount(ui, window, Some(host), Body::Controls)
}

/// Require the combined toolbar frame and a host registration for space.aven.page v1.
pub fn mount_window_with_page(ui: &mut Ui, window: String, host: Host) -> Result<(), String> {
    mount(ui, window, Some(host), Body::Page)
}

/// Page probe with a pointer shield behind the command results.
pub fn mount_window_with_command_overlay(
    ui: &mut Ui,
    window: String,
    host: Host,
) -> Result<(), String> {
    mount(ui, window, Some(host), Body::CommandOverlay)
}

enum Body {
    Controls,
    Page,
    CommandOverlay,
}

fn mount(ui: &mut Ui, window: String, placement: Option<Host>, body: Body) -> Result<(), String> {
    let id = Id::try_from(window)?;
    let intents = ui.host_intents();
    let host = Rc::new_cyclic(|weak: &Weak<RefCell<Window>>| {
        let toolbar = placement.and_then(|host| {
            let owner = weak.clone();
            let output = ui.host_intents();
            ToolbarView::mount(
                ui,
                host,
                id.as_str(),
                move |bytes| {
                    let Some(root) = owner.upgrade() else { return };
                    if let (Ok(state), Ok(payload)) =
                        (root.try_borrow(), std::str::from_utf8(bytes))
                    {
                        state.send(&output, "toolbar", payload);
                    };
                },
                |ui, slots| {
                    match host {
                        Host::Mac => ui.column(style! {}, |ui| {
                            ui.row(style! {}, |ui| slots.navigation(ui));
                            slots.address(ui);
                        }),
                        Host::Windows => ui.row(style! {}, |ui| {
                            slots.navigation(ui);
                            slots.address(ui);
                        }),
                    };
                },
            )
        });
        let owner = weak.clone();
        let with_page = !matches!(body, Body::Controls);
        let dismiss = matches!(body, Body::CommandOverlay).then(|| -> crate::commands::Dismiss {
            let root = weak.clone();
            let output = ui.host_intents();
            Rc::new(move |route| {
                root.upgrade().is_some_and(|host| {
                    host.try_borrow()
                        .is_ok_and(|state| state.dismiss(&output, route))
                })
            })
        });
        let view =
            DesktopView::mount_body(ui, id.as_str().into(), with_page, dismiss, move |intent| {
                owner.upgrade().is_some_and(|host| {
                    host.try_borrow()
                        .is_ok_and(|state| state.emit(&intents, intent))
                })
            });
        RefCell::new(Window {
            toolbar,
            view,
            space: None,
            find: Delivery::default(),
            find_scope: None,
            command_revision: None,
        })
    });
    if placement.is_some() && host.borrow().toolbar.is_none() {
        return Err("Invalid toolbar mount".into());
    }
    ui.on_snapshot(move |bytes| {
        let mut state = host.borrow_mut();
        let Some(frame) = object::<Frame>(bytes) else {
            if state.toolbar.is_some() {
                state.clear();
            }
            return Err("Invalid desktop frame".into());
        };
        let revision = frame.revision.get();
        if frame.window.as_str() != state.view.window
            || state.view.latest.is_some_and(|r| revision <= r)
        {
            return Err("Rejected desktop frame".into());
        }
        if state.receive(frame).is_some() {
            return Ok(());
        }
        if state.toolbar.is_some() {
            state.view.latest = Some(revision);
            state.clear();
        }
        Err("Rejected desktop frame".into())
    });
    Ok(())
}

impl Window {
    fn clear(&mut self) {
        if let Some(page) = &self.view.page {
            page.publish(0, true);
        }
        if let Some(toolbar) = &mut self.toolbar {
            toolbar.apply(None);
        }
        self.view.clear();
        self.space = None;
        self.find_scope = None;
        self.command_revision = None;
    }

    fn dismiss(&self, intents: &HostIntents, route: &crate::CommandRoute) -> bool {
        let Some(revision) = self.command_revision else {
            return false;
        };
        if self.view.command_route().as_ref() != Some(route) {
            return false;
        }
        let payload = format!(
            "1|{}|{}|{revision}",
            route.scope().session,
            route.generation
        );
        self.send(intents, "dismiss", &payload)
    }

    fn send(&self, intents: &HostIntents, kind: &str, payload: &str) -> bool {
        let (Some(space), Some(revision)) = (&self.space, self.view.latest) else {
            return false;
        };

        intents.send(
            json!({
                "version":1, "window": self.view.window, "space":space,
                "revision":revision, "kind":kind, "payload":payload
            })
            .to_string(),
        )
    }

    fn emit(&self, intents: &HostIntents, intent: Intent) -> bool {
        let send = |kind: &str, payload: String| self.send(intents, kind, &payload);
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
        if frame.version != 1 {
            return None;
        }
        if frame.content.get() == "null" {
            self.view.latest = Some(revision);
            self.clear();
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
        match (&mut self.toolbar, content.toolbar) {
            (Some(toolbar), Some(raw)) => {
                let previous = toolbar.last_navigation_page();
                if !toolbar.apply(Some(raw.get().as_bytes())) {
                    return None;
                }
                if let Some((scope, _)) = &find {
                    // A same-URL reload can replace the native document without
                    // changing the visible address. Require a fresh editor then.
                    let page = toolbar.last_navigation_page()?;
                    if self.find_scope.as_ref() == Some(scope) && previous != Some(page) {
                        return None;
                    }
                }
            }
            (None, None) => {}
            _ => return None,
        }
        let page_key = self
            .toolbar
            .as_ref()
            .and_then(ToolbarView::last_navigation_page);
        let focus = if let Some(raw) = content.focus_page {
            let requested = serde_json::from_str::<NonZeroU64>(raw.get()).ok()?.get();
            let slot = self.view.page.as_ref()?;
            if self.space.as_deref() != Some(space)
                || find.is_some()
                || commands.is_some()
                || slot.key.get() != requested
                || page_key != Some(requested)
            {
                return None;
            }
            Some(slot.element.clone())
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
        // Only publish after every component accepted the same window snapshot.
        if let Some(slot) = &self.view.page {
            let interrupt =
                self.space.as_deref() != Some(space) || scope.is_some() || input.is_some();
            slot.publish(page_key.unwrap_or(0), interrupt);
        }
        if let Some(target) = focus {
            target.request_focus();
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
