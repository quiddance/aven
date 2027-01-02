//! One inactive, synchronous host boundary per regular window.
pub(super) mod library;
pub use library::{mount_window_with_archive, mount_window_with_downloads};
mod artwork;
pub(super) mod footer;
use crate::{CommandScope, DesktopView, FindScope, Intent, Snapshot};
pub use artwork::{mount_window_with_artwork, ArtworkHandle, ArtworkTarget};
use aven_command_ui::CommandRows;
use aven_command_view::{CommandEditor, EditorEvent, EditorPlatform, TabRequest};
use aven_find_wire::Delivery;
use aven_sidebar_ui::{Id, Sidebar};
use aven_sidebar_view::{
    footer::{Platform, Space},
    heading::Heading,
    Attachment, RenameExit,
};
use aven_toolbar_view::{Host, ToolbarView};
use eidos::{style, HostIntents, Ui};
use serde::Deserialize;
use serde_json::{json, value::RawValue};
use std::{
    cell::{Cell, RefCell},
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
    #[serde(borrow, default, deserialize_with = "present")]
    heading: Option<&'a RawValue>,
    #[serde(borrow, default, deserialize_with = "present")]
    footer: Option<&'a RawValue>,
    #[serde(borrow, default, deserialize_with = "present")]
    archive: Option<&'a RawValue>,
    #[serde(borrow, default, deserialize_with = "present")]
    downloads: Option<&'a RawValue>,
    #[serde(borrow, default, deserialize_with = "present")]
    artwork_style: Option<&'a RawValue>,
    #[serde(borrow, default, deserialize_with = "present")]
    counts: Option<&'a RawValue>,
    #[serde(borrow, default, deserialize_with = "present")]
    new_tab_help: Option<&'a RawValue>,
    #[serde(borrow, default, deserialize_with = "present")]
    tab_menu: Option<&'a RawValue>,
    #[serde(borrow, default, deserialize_with = "present")]
    folder_menu: Option<&'a RawValue>,
    #[serde(borrow, default, deserialize_with = "present")]
    rename: Option<&'a RawValue>,
    #[serde(borrow, default, deserialize_with = "present")]
    tab_icon: Option<&'a RawValue>,
    #[serde(borrow, default, deserialize_with = "present")]
    empty: Option<&'a RawValue>,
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
struct EmptyData {
    title: String,
    width: u16,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct HeadingData {
    name: String,
    icon: String,
    collapsed: bool,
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
    #[serde(borrow, default, deserialize_with = "present")]
    generation: Option<&'a RawValue>,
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

fn glyph(icon: &str) -> bool {
    let mut chars = icon.chars();
    matches!(chars.next(), Some('\u{E000}'..='\u{F8FF}')) && chars.next().is_none()
}

// Distinguish an absent field from an unsolicited explicit null.
fn present<'de, D: serde::Deserializer<'de>>(d: D) -> Result<Option<&'de RawValue>, D::Error> {
    <&RawValue>::deserialize(d).map(Some)
}

#[derive(Clone, Copy)]
enum Secondary {
    Tab,
    Folder,
    Rename,
}

struct Window {
    toolbar: Option<ToolbarView>,
    view: DesktopView,
    secondary: Cell<Option<Secondary>>,
    artwork: RefCell<Option<Id>>,
    icon: Option<crate::tab_icon::Slot>,
    rename_pending: Cell<bool>,
    space: Option<String>,
    find: Delivery,
    find_scope: Option<FindScope>,
    command_revision: Option<u64>,
}

/// The window ID must come from the owner, independently of the first frame.
/// Install once on a fresh UI. On rejection, send a newer clear or retire the host.
pub fn mount_window(ui: &mut Ui, window: String) -> Result<(), String> {
    mount(ui, window, None, Body::Controls).map(drop)
}

/// Mount a regular window requiring a complete toolbar with every non-null frame.
pub fn mount_window_with_toolbar(ui: &mut Ui, window: String, host: Host) -> Result<(), String> {
    mount(ui, window, Some(host), Body::Controls).map(drop)
}

/// Require the combined toolbar frame and a host registration for space.aven.page v1.
pub fn mount_window_with_page(ui: &mut Ui, window: String, host: Host) -> Result<(), String> {
    mount(ui, window, Some(host), Body::Page).map(drop)
}

/// Page probe with a pointer shield behind the command results.
pub fn mount_window_with_command_overlay(
    ui: &mut Ui,
    window: String,
    host: Host,
) -> Result<(), String> {
    mount(ui, window, Some(host), Body::CommandOverlay).map(drop)
}

/// Outer context for a synchronous event. Never queue draft text.
pub struct CommandSource<'a> {
    pub scope: &'a CommandScope,
    pub opening: u64,
    pub root_revision: u64,
}

pub trait CommandOwner {
    /// Accessible label and initial local draft. None denies the opening.
    fn seed(&self, scope: &CommandScope, opening: u64) -> Option<(String, String)>;
    fn event(&self, source: CommandSource<'_>, event: EditorEvent);
    fn tab(&self, source: CommandSource<'_>, request: TabRequest) -> bool;
}

pub fn mount_window_with_command_editor(
    ui: &mut Ui,
    window: String,
    host: Host,
    owner: impl CommandOwner + 'static,
) -> Result<(), String> {
    let platform = match host {
        Host::Mac => EditorPlatform::Mac,
        Host::Windows => EditorPlatform::Windows,
    };
    mount(
        ui,
        window,
        Some(host),
        Body::Editor(platform, Rc::new(owner)),
    )
    .map(drop)
}

fn source<'a>(
    root: &Weak<RefCell<Window>>,
    route: &'a crate::CommandRoute,
    revision: u64,
) -> Option<CommandSource<'a>> {
    let root = root.upgrade()?;
    let state = root.try_borrow().ok()?;
    if state.view.command_route().as_ref() != Some(route)
        || state.command_revision != Some(revision)
    {
        return None;
    }
    Some(CommandSource {
        scope: route.scope(),
        opening: route.generation,
        root_revision: state.view.latest?,
    })
}

fn factory(
    root: Weak<RefCell<Window>>,
    platform: EditorPlatform,
    owner: Rc<dyn CommandOwner>,
) -> crate::commands::Factory {
    Rc::new(move |route| {
        let (label, draft) = owner.seed(route.scope(), route.generation)?;
        let events = owner.clone();
        let keys = owner.clone();
        let origin = route.clone();
        let tab_route = route.clone();
        let host = root.clone();
        let tabs = root.clone();
        CommandEditor::prepare_with_keys(
            &route.scope().session,
            &label,
            draft,
            platform,
            move |event| {
                if let Some(source) = source(&host, &origin, event.revision) {
                    events.event(source, event);
                }
            },
            move |request| {
                source(&tabs, &tab_route, request.revision).is_some_and(|s| keys.tab(s, request))
            },
        )
    })
}

/// Forward only a settled exit observed for this exact owner delivery.
pub struct RenameHandle(Weak<RefCell<Window>>);

impl RenameHandle {
    pub fn finish(
        &self,
        root_revision: u64,
        session: &str,
        revision: u64,
        reason: RenameExit,
    ) -> bool {
        self.0.upgrade().is_some_and(|host| {
            host.try_borrow().is_ok_and(|state| {
                state.view.latest == Some(root_revision)
                    && state.view.sidebar.finish_rename(session, revision, reason)
            })
        })
    }
}

/// Page host with synchronous committed edits. Drafts never enter host intents.
pub fn mount_window_with_rename(
    ui: &mut Ui,
    window: String,
    host: Host,
    edit: impl Fn(u64, &str, u64, &str) -> bool + 'static,
) -> Result<RenameHandle, String> {
    mount(ui, window, Some(host), Body::Rename(Rc::new(edit), None))
}

/// Regular page with both ordinary row editors. Only the ticket is sent on Save.
pub fn mount_window_with_tab_icon(
    ui: &mut Ui,
    window: String,
    host: Host,
    edit: impl Fn(u64, &str, u64, &str) -> bool + 'static,
    normalize: impl Fn(&str) -> String + 'static,
    validate: impl Fn(u64, &str, u64, i32, &str) -> Option<u64> + 'static,
) -> Result<RenameHandle, String> {
    let callbacks = crate::tab_icon::Callbacks {
        normalize: Rc::new(normalize),
        validate: Rc::new(validate),
    };
    mount(
        ui,
        window,
        Some(host),
        Body::Rename(Rc::new(edit), Some(callbacks)),
    )
}

type Edit = Rc<dyn Fn(u64, &str, u64, &str) -> bool>;

enum Body {
    Library(library::Callbacks),
    Rename(Edit, Option<crate::tab_icon::Callbacks>),
    Controls,
    Page,
    CommandOverlay,
    Editor(EditorPlatform, Rc<dyn CommandOwner>),
}

fn mount(
    ui: &mut Ui,
    window: String,
    placement: Option<Host>,
    body: Body,
) -> Result<RenameHandle, String> {
    let id = Id::try_from(window)?;
    let intents = ui.host_intents();
    let host = Rc::new_cyclic(|weak: &Weak<RefCell<Window>>| {
        let forward = |output: HostIntents, kind: &'static str| -> crate::HostOutput {
            let owner = weak.clone();
            Box::new(move |bytes| {
                let Some(root) = owner.upgrade() else { return };
                if let (Ok(state), Ok(payload)) = (root.try_borrow(), std::str::from_utf8(bytes)) {
                    state.send(&output, kind, payload);
                };
            })
        };
        let toolbar = placement.and_then(|host| {
            let send = forward(ui.host_intents(), "toolbar");
            ToolbarView::mount(ui, host, id.as_str(), send, |ui, slots| {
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
            })
        });
        let owner = weak.clone();
        let with_page = !matches!(body, Body::Controls);
        let dismiss = matches!(body, Body::CommandOverlay | Body::Editor(..)).then(
            || -> crate::commands::Dismiss {
                let root = weak.clone();
                let output = ui.host_intents();
                Rc::new(move |route| {
                    root.upgrade().is_some_and(|host| {
                        host.try_borrow()
                            .is_ok_and(|state| state.dismiss(&output, route))
                    })
                })
            },
        );
        let platform = placement.map(|host| match host {
            Host::Mac => Platform::Mac,
            Host::Windows => Platform::Windows,
        });
        let rename = if let Body::Rename(edit, _) = &body {
            let root = weak.clone();
            let edit = edit.clone();
            let callback: crate::RenameEdit = Box::new(move |session, revision, text| {
                let Some(host) = root.upgrade() else {
                    return false;
                };
                let Ok(state) = host.try_borrow() else {
                    return false;
                };
                state
                    .view
                    .latest
                    .is_some_and(|current| edit(current, session, revision, text))
            });
            Some((callback, forward(ui.host_intents(), "rename")))
        } else {
            None
        };
        let sidebar_host = platform.map(|platform| crate::SidebarHost {
            platform,
            menu: forward(ui.host_intents(), "menu"),
            footer: forward(ui.host_intents(), "footer"),
            library: match &body {
                Body::Library(callbacks) => Some(library::Slot::new(
                    ui,
                    platform,
                    callbacks.clone(),
                    forward(ui.host_intents(), callbacks.kind()),
                )),
                _ => None,
            },
            rename,
        });
        let icon = match &body {
            Body::Rename(_, Some(callbacks)) => Some(crate::tab_icon::Slot::new(
                callbacks.clone(),
                forward(ui.host_intents(), "tabIcon"),
            )),
            _ => None,
        };
        let mut view = DesktopView::mount_body(
            ui,
            id.as_str().into(),
            with_page,
            dismiss,
            sidebar_host,
            icon.as_ref(),
            move |intent| {
                owner.upgrade().is_some_and(|host| {
                    host.try_borrow()
                        .is_ok_and(|state| state.emit(&intents, intent))
                })
            },
        );
        if let Body::Editor(platform, owner) = body {
            view.commands.factory = Some(factory(weak.clone(), platform, owner));
        }
        RefCell::new(Window {
            toolbar,
            icon,
            view,
            secondary: Cell::new(None),
            artwork: RefCell::default(),
            rename_pending: Cell::new(false),
            space: None,
            find: Delivery::default(),
            find_scope: None,
            command_revision: None,
        })
    });
    if placement.is_some() && host.borrow().toolbar.is_none() {
        return Err("Invalid toolbar mount".into());
    }
    let handle = RenameHandle(Rc::downgrade(&host));
    ui.on_snapshot(move |bytes| {
        let mut state = host
            .try_borrow_mut()
            .map_err(|_| "Busy desktop host".to_owned())?;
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
        if let Some(accepted) = state.receive(frame, bytes.len()) {
            return if accepted {
                Ok(())
            } else {
                Err("Stale command results".into())
            };
        }
        if state.toolbar.is_some() {
            state.view.latest = Some(revision);
            state.clear();
        }
        Err("Rejected desktop frame".into())
    });
    Ok(handle)
}

impl Window {
    fn clear(&mut self) {
        if let Some(page) = &self.view.page {
            page.empty.set(None);
            page.publish(0, true);
        }
        if let Some(toolbar) = &mut self.toolbar {
            toolbar.apply(None);
        }
        self.view.clear();
        if let Some(icon) = &self.icon {
            icon.retire();
        }
        self.secondary.set(None);
        self.artwork.take();
        self.rename_pending.set(false);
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
        let session = &route.scope().session;
        let opening = route.generation;
        let payload = match self.view.commands.generation() {
            Some(query) => format!("2|{session}|{opening}|{revision}|{query}"),
            None => format!("1|{session}|{opening}|{revision}"),
        };
        self.send(intents, "dismiss", &payload)
    }

    fn send(&self, intents: &HostIntents, kind: &str, payload: &str) -> bool {
        let (Some(space), Some(revision)) = (&self.space, self.view.latest) else {
            return false;
        };

        // The retained opening determines the route. Folder actions can
        // share names with tab actions but must never authorize tab editors.
        let kind = match kind {
            "menu" => match self.secondary.get() {
                Some(Secondary::Folder) => "folderMenu",
                Some(Secondary::Tab) => "tabMenu",
                _ => return false,
            },
            "rename" => kind,
            _ => {
                if self.secondary.take().is_some() {
                    self.view.sidebar.retire_tab_menu();
                }
                kind
            }
        };
        if kind != "find" {
            self.view.clear_footer();
            self.revoke_artwork();
        }
        let sent = intents.send(
            json!({
                "version":1, "window": self.view.window, "space":space,
                "revision":revision, "kind":kind, "payload":payload
            })
            .to_string(),
        );
        if let Some(icon) = &self.icon {
            if sent {
                icon.sent(kind, payload);
            } else {
                icon.retire();
            }
        }
        self.rename_pending.set(
            sent && match kind {
                "tabMenu" => payload.ends_with("|rename"),
                "rename" => payload.ends_with("|submit") || payload.ends_with("|blur"),
                _ => false,
            },
        );
        sent
    }

    fn emit(&self, intents: &HostIntents, intent: Intent) -> bool {
        let send = |kind: &str, payload: String| self.send(intents, kind, &payload);
        match intent {
            Intent::Empty(token) => send("empty", token),
            Intent::Pins(toggle) => {
                String::from_utf8(toggle.wire()).is_ok_and(|s| send("sidebar", s))
            }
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

    fn stale_results(&self, commands: &Commands<'_>, space: &str, query: u64) -> bool {
        let Some(route) = self.view.command_route() else {
            return false;
        };
        if route.scope().space != space {
            return false;
        }
        // Opening revisions are monotonic across session replacements.
        if commands.opening.get() != route.generation {
            return commands.opening.get() < route.generation;
        }
        if route.scope().session != commands.session.as_str() {
            return false;
        }
        // A dismissed editor has no generation. Keep its shield until removal.
        self.view
            .commands
            .generation()
            .is_none_or(|current| query < current)
            || self
                .command_revision
                .is_some_and(|r| commands.revision.get() <= r)
    }

    // Some(false) rejects stale editor results without mutating the live window.
    // Preflight the complete transfer before touching any controls. Preserve the raw nested
    // bytes so duplicate keys reach each component's own decoder.
    fn receive(&mut self, frame: Frame<'_>, size: usize) -> Option<bool> {
        let window = frame.window.as_str();
        let revision = frame.revision.get();
        if frame.version != 1 {
            return None;
        }
        if frame.content.get() == "null" {
            self.view.latest = Some(revision);
            self.clear();
            return Some(true);
        };
        let content: Content = object(frame.content.get().as_bytes())?;
        let space = content.space.as_str();
        let editing = content.rename.is_some() || content.tab_icon.is_some();
        if let Some(style) = content.artwork_style {
            let (platform, _) = self.view.heading.as_ref()?;
            let expected = match platform {
                Platform::Mac => "mac",
                Platform::Windows => "windows",
            };
            if editing
                || content.heading.is_none()
                || content.commands.is_some()
                || content.empty.is_some()
                || content.focus_page.is_some()
                || serde_json::from_str::<String>(style.get()).ok()? != expected
            {
                return None;
            }
        }
        if (content.counts.is_some() || content.new_tab_help.is_some())
            && (self.toolbar.is_none() || editing)
        {
            return None;
        }
        let actions = [
            content.tab_menu,
            content.folder_menu,
            content.rename,
            content.tab_icon,
        ];
        let mut requested = actions.into_iter().flatten();
        let attachment = if let Some(raw) = requested.next() {
            if requested.next().is_some()
                || self.toolbar.is_none()
                || content.heading.is_none()
                || content.commands.is_some()
                || content.empty.is_some()
                || content.focus_page.is_some()
                || raw.get() == "null"
            {
                return None;
            }
            let bytes = raw.get().as_bytes();
            if editing {
                if self.view.latest?.checked_add(1)? != revision {
                    return None;
                }
                if content.tab_icon.is_some() {
                    None
                } else {
                    if !self.rename_pending.get() {
                        return None;
                    }
                    Some(Attachment::Rename(bytes))
                }
            } else if content.folder_menu.is_some() {
                Some(Attachment::FolderMenu(bytes))
            } else {
                Some(Attachment::Menu(bytes))
            }
        } else {
            None
        };
        let secondary = match &attachment {
            Some(Attachment::FolderMenu(_)) => Some(Secondary::Folder),
            Some(Attachment::Menu(_)) => Some(Secondary::Tab),
            Some(Attachment::Rename(_)) => Some(Secondary::Rename),
            None => None,
        };
        let input: Option<Commands> = match content.commands {
            Some(raw) => Some(object(raw.get().as_bytes())?),
            None => None,
        };
        let generation = match (&input, self.view.commands.factory.is_some()) {
            (Some(commands), true) => {
                let query = serde_json::from_str::<u64>(commands.generation?.get()).ok()?;
                if self.stale_results(commands, space, query) {
                    return Some(false);
                }
                Some(query)
            }
            (Some(commands), false) if commands.generation.is_some() => return None,
            _ => None,
        };
        let sidebar = content.sidebar.get().as_bytes();
        let mut rows = Sidebar::default();
        if !sidebar.starts_with(b"{") || !rows.replace(window, space, Some(sidebar)) {
            return None;
        }
        let heading = if let Some(raw) = content.heading {
            let (platform, _) = self.view.heading.as_ref()?;
            let data: HeadingData = object(raw.get().as_bytes())?;
            if !glyph(&data.icon) {
                return None;
            }
            Some(Heading {
                window: window.into(),
                presentation: content.sidebar_token.as_str().into(),
                platform: *platform,
                space: Space {
                    id: space.into(),
                    label: data.name,
                    icon: data.icon,
                },
                collapsed: data.collapsed,
                enabled: true,
            })
        } else {
            None
        };
        let footer = if let Some(raw) = content.footer {
            if actions.iter().any(Option::is_some)
                || self.toolbar.is_none()
                || content.commands.is_some()
                || content.empty.is_some()
                || content.focus_page.is_some()
            {
                return None;
            }
            Some(footer::decode(raw, heading.as_ref()?)?)
        } else {
            None
        };
        let drawer = if let Some(raw) = content.archive.or(content.downloads) {
            if size > 1024 * 1024
                || heading.is_some()
                || footer.is_some()
                || actions.iter().any(Option::is_some)
                || content.commands.is_some()
                || content.empty.is_some()
                || content.focus_page.is_some()
                || content.counts.is_some()
                || content.new_tab_help.is_some()
                || content.artwork_style.is_some()
            {
                return None;
            }
            let slot = self.view.library.as_ref()?;
            if !slot.accepts(content.archive.is_some(), content.downloads.is_some()) {
                return None;
            }
            let Some(next) = slot.prepare(raw, space, revision)? else {
                return Some(false);
            };
            Some(next)
        } else {
            None
        };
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
                _ if input.opening.get() != revision || generation.is_some_and(|n| n != 0) => {
                    return None
                }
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
                let previous = toolbar.last_selection();
                if !toolbar.apply(Some(raw.get().as_bytes())) {
                    return None;
                }
                if (editing || drawer.as_ref().is_some_and(|a| a.continuation()))
                    && previous != toolbar.last_selection()
                {
                    return None;
                }
                if let Some((scope, _)) = &find {
                    // A same-URL reload can replace the native document without
                    // changing the visible address. Require a fresh editor then.
                    let page = toolbar.last_navigation_page()?;
                    if self.find_scope.as_ref() == Some(scope) && previous != Some((page, true)) {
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
        if drawer.is_some() {
            page_key?;
        }
        let empty = if let Some(raw) = content.empty {
            self.view.page.as_ref()?;
            let data: EmptyData = object(raw.get().as_bytes())?;
            if page_key.is_some()
                || rows
                    .snapshot()?
                    .rows
                    .iter()
                    .flat_map(|row| row.tabs())
                    .any(|tab| tab.active)
                || commands.is_some()
                || find.is_some()
                || content.focus_page.is_some()
                || data.width < 33
                || data.title.trim().is_empty()
                || data.title.chars().any(char::is_control)
            {
                return None;
            }
            Some(crate::page::Empty {
                revision,
                token: content.sidebar_token.as_str().into(),
                title: data.title,
                width: data.width,
            })
        } else {
            None
        };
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
        if editing
            && (scope != self.find_scope
                || find
                    .as_ref()
                    .is_some_and(|(_, state)| state.replace_query.is_some() || state.select_all))
        {
            return None;
        }
        if let Some(raw) = content.tab_icon {
            self.icon
                .as_ref()?
                .apply(revision, heading.as_ref()?, sidebar, raw)?;
        } else if let Some(icon) = &self.icon {
            icon.retire();
            if let Some(menu) = content.tab_menu {
                icon.menu(heading.as_ref()?, sidebar, menu)?;
            }
        }
        let snapshot = Snapshot {
            space,
            sidebar_token: content.sidebar_token.as_str(),
            sidebar,
            find,
            commands,
        };
        if !self
            .view
            .apply_frame(window, revision, Some(snapshot), heading, attachment)
        {
            return None;
        }
        if let Some(slot) = &self.view.footer {
            if !slot.replace(footer) {
                return None;
            }
        }
        // Deliver omissions too. A continuation reuses the presentation
        // token, but never inherits decorations from the menu opening.
        if let Some((platform, _)) = &self.view.heading {
            let sidebar = &self.view.sidebar;
            let token = content.sidebar_token.as_str();
            let counts = content.counts.map(|raw| raw.get().as_bytes());
            let help = content.new_tab_help.map(|raw| raw.get().as_bytes());
            if sidebar.apply_counts(*platform, token, revision, counts) != counts.is_some()
                || sidebar.apply_new_tab_help(*platform, token, revision, help) != help.is_some()
            {
                return None;
            }
        }
        if let Some(input) = &input {
            let route = self.view.command_route()?;
            if !self.view.commands.apply_frame(
                &route,
                generation,
                input.revision.get(),
                Some(input.state.get().as_bytes()),
            ) {
                self.view.clear();
                return None;
            }
        }
        let showing_drawer = drawer.is_some();
        if let Some(slot) = &self.view.library {
            if let Some(next) = drawer {
                self.view.sidebar.apply(window, "", None);
                slot.publish(next);
            } else {
                slot.sidebar();
            }
        }
        // Only publish after every component accepted the same window snapshot.
        if let Some(slot) = &self.view.page {
            let interrupt = showing_drawer
                || self.space.as_deref() != Some(space)
                || scope.is_some()
                || input.is_some()
                || editing;
            slot.empty.set(empty);
            slot.publish(page_key.unwrap_or(0), interrupt);
        }
        if let Some(target) = focus {
            target.request_focus();
        }
        // No inherited side deliveries, including same-token editor handoffs.
        self.revoke_artwork();
        if content.artwork_style.is_some() {
            self.artwork.replace(Some(content.sidebar_token));
        }
        self.secondary.set(secondary);
        self.rename_pending.set(false);
        self.space = Some(space.into());
        self.command_revision = input.map(|c| c.revision.get());
        self.find_scope = scope;
        if let Some(next) = delivery {
            self.find = next;
        }
        Some(true)
    }
}
