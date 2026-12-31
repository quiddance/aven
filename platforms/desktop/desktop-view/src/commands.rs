use aven_command_view::{CommandView, Intent};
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
    view: Rc<RefCell<CommandView>>,
}

impl PartialEq for Opening {
    fn eq(&self, other: &Self) -> bool {
        self.route == other.route
    }
}

pub(super) type Dismiss = Rc<dyn Fn(&CommandRoute) -> bool>;

pub(super) struct CommandSlot {
    opening: Signal<Option<Opening>>,
}

impl CommandSlot {
    pub fn new() -> Self {
        Self {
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
            style! {min_width:0,min_height:0},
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
                view.borrow().attach(ui, move |intent| {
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
            let Some(view) = CommandView::prepare(&scope.session) else {
                return false;
            };
            self.opening.set(Some(Opening {
                route: CommandRoute {
                    generation,
                    scope: Rc::new(scope),
                },
                view: Rc::new(RefCell::new(view)),
            }));
        }
        true
    }

    pub fn apply(&self, route: &CommandRoute, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.opening
            .get()
            .is_some_and(|o| o.route == *route && o.view.borrow_mut().apply(revision, bytes))
    }

    pub fn is_current(&self, event: &CommandEvent) -> bool {
        self.opening
            .get()
            .is_some_and(|o| o.route == event.route && o.view.borrow().is_current(&event.intent))
    }

    pub fn close(&self) {
        self.opening.set(None);
    }
}

impl Drop for CommandSlot {
    fn drop(&mut self) {
        self.close();
    }
}
