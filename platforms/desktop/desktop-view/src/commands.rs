use aven_command_view::{CommandEditor, CommandView, Intent};
use eidos::{signal, style, Layout, Signal, Ui};
use std::{cell::RefCell, rc::Rc};

#[derive(PartialEq, Eq)]
pub struct CommandScope {
    pub window: String,
    pub space: String,
    pub session: String,
}

/// A fresh route for each mount, even on a same-scope regrant or replacement root.
#[derive(Clone)]
pub struct CommandRoute {
    pub(super) generation: u64,
    scope: Rc<CommandScope>,
}

impl CommandRoute {
    pub fn scope(&self) -> &CommandScope {
        &self.scope
    }
}

impl PartialEq for CommandRoute {
    fn eq(&self, other: &Self) -> bool {
        Rc::ptr_eq(&self.scope, &other.scope)
    }
}

/// Preserve the originating mount with its intent, even if a session UUID is reused.
pub struct CommandEvent {
    route: CommandRoute,
    intent: Intent,
}

impl CommandEvent {
    pub fn scope(&self) -> &CommandScope {
        self.route.scope()
    }

    pub fn intent(&self) -> &Intent {
        &self.intent
    }
}

#[derive(Clone)]
struct Opening {
    route: CommandRoute,
    view: Rc<RefCell<Content>>,
}

enum Content {
    Rows(Box<CommandView>),
    Editor(CommandEditor),
}

impl Opening {
    fn retire(&self) {
        if let Content::Editor(editor) = &mut *self.view.borrow_mut() {
            editor.retire();
        }
    }
}

impl PartialEq for Opening {
    fn eq(&self, other: &Self) -> bool {
        self.route == other.route
    }
}

pub(super) type Dismiss = Rc<dyn Fn(&CommandRoute) -> bool>;

pub(super) type Factory = Rc<dyn Fn(&CommandRoute) -> Option<CommandEditor>>;

pub(super) struct CommandSlot {
    pub factory: Option<Factory>,
    opening: Signal<Option<Opening>>,
}

impl CommandSlot {
    pub fn new() -> Self {
        Self {
            factory: None,
            opening: signal(None),
        }
    }

    pub fn mount_shield(&self, ui: &mut Ui, dismiss: Dismiss) {
        let rows = self.opening.clone();
        let live = self.opening.clone();
        let visible = self.opening.clone();
        // Each opening gets a fresh native target. A result refresh keeps the shield
        // and the one-shot gate, including while the host is processing a dismissal.
        let holder = ui.for_each_keyed_layout(
            Layout::Stack,
            crate::page::page_area(),
            move || rows.get().into_iter().collect(),
            |item| item.route.generation,
            move |ui, item| {
                let route = item.get().route;
                let active = live.clone();
                let send = dismiss.clone();
                let mut sent = false;
                ui.scrim(move || {
                    if !sent && active.with(|o| o.as_ref().is_some_and(|o| o.route == route)) {
                        sent = send(&route);
                        if sent {
                            if let Some(open) = active.get().filter(|o| o.route == route) {
                                open.retire();
                            }
                        }
                    }
                })
                .style(|| style! {grow:1,shrink:1,min_width:0,min_height:0});
            },
        );
        holder.visible(move || visible.with(Option::is_some));
    }

    pub fn mount(&self, ui: &mut Ui, emit: impl Fn(CommandEvent) + 'static) {
        let rows = self.opening.clone();
        let active = self.opening.clone();
        let send = Rc::new(emit);
        ui.for_each_keyed(
            move || rows.get().into_iter().collect(),
            |item| item.route.generation,
            move |ui, item| {
                let Opening { route, view } = item.get();
                let current = active.clone();
                let send = send.clone();
                let content = view.borrow();
                let rows = match &*content {
                    Content::Rows(rows) => rows,
                    Content::Editor(editor) => return editor.attach(ui),
                };
                rows.attach(ui, move |intent| {
                    if current.with(|item| item.as_ref().is_some_and(|o| o.route == route)) {
                        send(CommandEvent {
                            route: route.clone(),
                            intent,
                        });
                    }
                });
            },
        );
    }

    pub fn route(&self) -> Option<CommandRoute> {
        self.opening.get().map(|o| o.route)
    }

    pub fn bind(
        &self,
        window: &str,
        space: &str,
        generation: u64,
        scope: Option<CommandScope>,
    ) -> bool {
        let Some(scope) = scope else {
            self.close();
            return true;
        };
        if scope.window != window || scope.space != space {
            return false;
        }
        if !self.route().is_some_and(|route| *route.scope == scope) {
            let route = CommandRoute {
                generation,
                scope: Rc::new(scope),
            };
            let Some(view) = (match &self.factory {
                Some(factory) => factory(&route).map(Content::Editor),
                None => CommandView::prepare(&route.scope.session)
                    .map(Box::new)
                    .map(Content::Rows),
            }) else {
                return false;
            };
            if let Some(old) = self.opening.get() {
                old.retire();
            }
            self.opening.set(Some(Opening {
                route,
                view: Rc::new(RefCell::new(view)),
            }));
        }
        true
    }

    pub fn apply(&self, route: &CommandRoute, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.apply_frame(route, None, revision, bytes)
    }

    pub fn apply_frame(
        &self,
        route: &CommandRoute,
        generation: Option<u64>,
        revision: u64,
        bytes: Option<&[u8]>,
    ) -> bool {
        self.opening.get().is_some_and(|o| {
            o.route == *route
                && match (&mut *o.view.borrow_mut(), generation) {
                    (Content::Rows(rows), None) => rows.apply(revision, bytes),
                    (Content::Editor(editor), Some(query)) => editor.apply(query, revision, bytes),
                    _ => false,
                }
        })
    }

    pub fn generation(&self) -> Option<u64> {
        let open = self.opening.get()?;
        let view = open.view.borrow();
        match &*view {
            Content::Editor(editor) => editor.generation(),
            Content::Rows(_) => None,
        }
    }

    pub fn is_current(&self, event: &CommandEvent) -> bool {
        self.opening.get().is_some_and(|o| {
            o.route == event.route
                && matches!(&*o.view.borrow(),Content::Rows(rows) if rows.is_current(&event.intent))
        })
    }

    pub fn close(&self) {
        if let Some(old) = self.opening.get() {
            old.retire();
        }
        self.opening.set(None);
    }
}

impl Drop for CommandSlot {
    fn drop(&mut self) {
        self.close();
    }
}
