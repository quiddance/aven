//! Provisional composition for one regular window. The caller owns the Eidos root and page.
mod commands;
mod host;
mod page;
pub mod page_loading;
pub mod switcher;
mod tab_icon;
pub mod toast;
pub use host::{
    mount_window, mount_window_with_archive, mount_window_with_artwork,
    mount_window_with_command_editor, mount_window_with_command_overlay,
    mount_window_with_downloads, mount_window_with_page, mount_window_with_rename,
    mount_window_with_tab_icon, mount_window_with_toolbar, ArtworkHandle, ArtworkTarget,
    CommandOwner, CommandSource, RenameHandle,
};
pub use toast::ToastView;

use aven_find_ui::{Appearance, FindIntent, FindSnapshot, FindView};
use aven_sidebar_view::{
    footer::Platform,
    heading::{Heading, HeadingView, Toggle},
    Attachment, Intent as SidebarIntent, SidebarView,
};
use commands::CommandSlot;
pub use commands::{CommandEvent, CommandRoute, CommandScope};
use eidos::{signal, style, Signal, Ui};
use std::{cell::RefCell, rc::Rc};

#[derive(Clone, PartialEq, Eq)]
pub struct FindScope {
    pub window: String,
    pub space: String,
    pub document: u64,
    pub presentation: u64,
}

pub enum Intent {
    Sidebar(SidebarIntent),
    Pins(Toggle),
    Empty(String),
    Find(FindScope, FindIntent),
    Command(CommandEvent),
}

pub struct Snapshot<'a> {
    pub space: &'a str,
    pub sidebar_token: &'a str,
    pub sidebar: &'a [u8],
    /// None retires the editor. A replacement document always gets a fresh identity.
    pub find: Option<(FindScope, FindSnapshot)>,
    /// Declare the open command bar. Its result frames arrive independently.
    pub commands: Option<CommandScope>,
}

#[derive(Clone)]
struct Editor {
    generation: u64,
    scope: FindScope,
    seed: Rc<RefCell<Option<FindSnapshot>>>,
}

impl PartialEq for Editor {
    fn eq(&self, other: &Self) -> bool {
        self.generation == other.generation
    }
}

type HostOutput = Box<dyn Fn(&[u8])>;

type RenameEdit = Box<dyn Fn(&str, u64, &str) -> bool>;
struct SidebarHost {
    platform: Platform,
    menu: HostOutput,
    footer: HostOutput,
    library: Option<host::library::Slot>,
    rename: Option<(RenameEdit, HostOutput)>,
}

pub struct DesktopView {
    window: String,
    latest: Option<u64>,
    _receiver: Rc<dyn Fn(Intent) -> bool>,
    page: Option<page::Slot>,
    sidebar: SidebarView,
    footer: Option<host::footer::Slot>,
    library: Option<host::library::Slot>,
    heading: Option<(Platform, HeadingView)>,
    commands: CommandSlot,
    editor: Signal<Option<Editor>>,
    mounted: Rc<RefCell<Option<FindView>>>,
}

impl DesktopView {
    /// Call once in the host's layout. Return false from emit for an undelivered edit.
    pub fn mount(ui: &mut Ui, window: String, emit: impl Fn(Intent) -> bool + 'static) -> Self {
        Self::mount_body(ui, window, false, None, None, None, emit)
    }

    fn mount_body(
        ui: &mut Ui,
        window: String,
        with_page: bool,
        dismiss: Option<commands::Dismiss>,
        sidebar_host: Option<SidebarHost>,
        icon: Option<&tab_icon::Slot>,
        emit: impl Fn(Intent) -> bool + 'static,
    ) -> Self {
        let (platform, menu, rename, footer_emit, library) = match sidebar_host {
            Some(host) => (
                Some(host.platform),
                Some(host.menu),
                host.rename,
                Some(host.footer),
                host.library,
            ),
            None => (None, None, None, None, None),
        };
        let receiver = Rc::new(emit);
        let weak = Rc::downgrade(&receiver);
        let emit = Rc::new(move |intent| weak.upgrade().is_some_and(|send| send(intent)));
        let clicks = emit.clone();
        let editor = signal(None::<Editor>);
        let rows = editor.clone();
        let active = editor.clone();
        let mounted = Rc::new(RefCell::new(None));
        let handle = mounted.clone();
        let mut sidebar = None;
        let mut heading = None;
        let mut footer = None;
        let mut viewport = None;
        let pins = emit.clone();
        let empty = emit.clone();
        let commands = CommandSlot::new();
        let results = emit.clone();
        let mut page = None;
        let body = if with_page {
            style! {grow:1, shrink:1, min_width:0, min_height:0, align:eidos::Align::Stretch}
        } else {
            style! {}
        };
        let mount_commands = |ui: &mut Ui| {
            commands.mount(ui, move |event| {
                results(Intent::Command(event));
            });
        };
        let mount_find = |ui: &mut Ui| {
            ui.for_each_keyed(
                move || rows.get().into_iter().collect(),
                |item| item.generation,
                move |ui, item| {
                    let target = item.get();
                    let seed = target
                        .seed
                        .take()
                        .expect("one initial state per editor generation");
                    let current = active.clone();
                    let send = emit.clone();
                    let view = FindView::mount(ui, Appearance::Desktop, move |intent| {
                        current.with(|value| value.as_ref() == Some(&target))
                            && send(Intent::Find(target.scope.clone(), intent))
                    });
                    view.apply(seed).expect("validated Find snapshot");
                    handle.replace(Some(view));
                },
            );
        };
        let body = ui.row(body, |ui| {
            let column = ui.column(style! {}, |ui| {
                let activate = move |intent| {
                    clicks(Intent::Sidebar(intent));
                };
                let (mut view, title) = SidebarView::mount_with_row_layout(
                    ui,
                    activate,
                    menu,
                    |ui| {
                        platform.map(|host| {
                            (
                                host,
                                HeadingView::mount(ui, move |toggle| {
                                    pins(Intent::Pins(toggle));
                                }),
                            )
                        })
                    },
                    |ui, rows| {
                        if platform.is_some() {
                            viewport = Some(ui.scroll(style! {}, rows));
                        } else {
                            rows(ui);
                        }
                    },
                );
                heading = title;
                if let Some((edit, finish)) = rename {
                    view = view.with_rename(edit, finish);
                }
                sidebar = Some(view);
                footer = footer_emit.map(|send| host::footer::Slot::mount(ui, send));
            });
            if let (Some(slot), Some(list)) = (&footer, viewport.as_ref()) {
                slot.constrain(&column, list);
            }
            if let Some(slot) = &library {
                slot.mount(ui, &column);
            }
            if with_page {
                let shield = dismiss.map(|send| |ui: &mut Ui| commands.mount_shield(ui, send));
                page = Some(page::mount(
                    ui,
                    platform.expect("page hosts declare a toolbar placement"),
                    mount_commands,
                    mount_find,
                    shield,
                    icon,
                    move |token| empty(Intent::Empty(token)),
                ));
            } else {
                mount_commands(ui);
                mount_find(ui);
            }
        });
        if !with_page {
            if let Some(slot) = &footer {
                slot.fill_available(&body);
            }
        }
        Self {
            window,
            page,
            latest: None,
            _receiver: receiver,
            commands,
            heading,
            footer,
            library,
            sidebar: sidebar.expect("Eidos builds static containers synchronously"),
            editor,
            mounted,
        }
    }

    /// The owner assigns strictly increasing revisions before delivery, including revocations.
    /// Enter on the UI thread, including inside a snapshot batch. A rejected current frame clears all views.
    pub fn apply(&mut self, window: &str, revision: u64, snapshot: Option<Snapshot<'_>>) -> bool {
        self.apply_frame(window, revision, snapshot, None, None)
    }

    fn apply_frame(
        &mut self,
        window: &str,
        revision: u64,
        snapshot: Option<Snapshot<'_>>,
        heading: Option<Heading>,
        attachment: Option<Attachment<'_>>,
    ) -> bool {
        if window != self.window || self.latest.is_some_and(|last| revision <= last) {
            return false;
        }
        self.latest = Some(revision);
        let Some(snapshot) = snapshot else {
            self.clear();
            return true;
        };
        let accepted = match (&self.heading, heading) {
            (Some((_, view)), Some(header)) => self.sidebar.apply_with_heading_and_attachment(
                view,
                window,
                snapshot.space,
                Some((header, snapshot.sidebar)),
                attachment,
            ),
            (None, Some(_)) => false,
            (_, None) => {
                self.clear_heading();
                self.sidebar.apply(
                    window,
                    snapshot.space,
                    Some((snapshot.sidebar_token, snapshot.sidebar)),
                )
            }
        };
        if accepted
            && self.update_editor(revision, snapshot.space, snapshot.find)
            && self
                .commands
                .bind(window, snapshot.space, revision, snapshot.commands)
        {
            return true;
        }
        self.clear();
        false
    }

    /// Capture once at opening. Never retag an earlier delivery with a later route.
    pub fn command_route(&self) -> Option<CommandRoute> {
        self.commands.route()
    }

    pub fn apply_commands(
        &mut self,
        route: &CommandRoute,
        revision: u64,
        bytes: Option<&[u8]>,
    ) -> bool {
        self.commands.apply(route, revision, bytes)
    }

    pub fn is_current_command(&self, event: &CommandEvent) -> bool {
        self.commands.is_current(event)
    }

    /// Serialize only events originating from the current enabled controls.
    pub fn command_selection(&self, event: &CommandEvent) -> Option<Vec<u8>> {
        use aven_command_view::Action;
        if !self.is_current_command(event) {
            return None;
        }
        let intent = event.intent();
        let (kind, handle) = match intent.action {
            Action::Result(handle) => ("result", handle),
            Action::Frequent(handle) => ("frequent", handle),
        };
        serde_json::to_vec(&serde_json::json!({
            "handle": handle,
            "kind": kind,
            "revision": intent.revision,
            "session": intent.session.as_ref(),
            "version": 1,
        }))
        .ok()
    }

    fn update_editor(
        &self,
        generation: u64,
        space: &str,
        find: Option<(FindScope, FindSnapshot)>,
    ) -> bool {
        let Some((scope, state)) = find else {
            self.retire_editor();
            return true;
        };
        if scope.window != self.window || scope.space != space || !state.shown {
            return false;
        }
        if let Some(editor) = self.editor.get().filter(|editor| editor.scope == scope) {
            if let Some(view) = self.mounted.borrow().as_ref() {
                return view.apply(state).is_ok();
            }
            if state.validate().is_err() {
                return false;
            }
            // Multiple deliveries can precede construction. Preserve an explicit initial draft.
            let mut next = state;
            if let Some(initial) = editor.seed.take() {
                if next.replace_query.is_none() {
                    next.replace_query = initial.replace_query;
                    next.select_all |= initial.select_all;
                }
            }
            editor.seed.replace(Some(next));
            return true;
        }
        if state.validate().is_err() {
            return false;
        }
        self.mounted.take();
        self.editor.set(Some(Editor {
            generation,
            scope,
            seed: Rc::new(RefCell::new(Some(state))),
        }));
        true
    }

    fn retire_editor(&self) {
        self.mounted.take();
        self.editor.set(None);
    }

    fn clear_heading(&self) {
        if let Some((_, view)) = &self.heading {
            view.apply(None);
        }
    }

    fn clear_footer(&self) {
        if let Some(slot) = &self.footer {
            slot.retire();
        }
    }

    fn clear(&self) {
        if let Some(slot) = &self.library {
            slot.close();
        }
        self.clear_footer();
        self.clear_heading();
        self.commands.close();
        self.retire_editor();
        self.sidebar.apply(&self.window, "", None);
    }
}

impl Drop for DesktopView {
    fn drop(&mut self) {
        self.retire_editor();
    }
}
