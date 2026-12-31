use aven_command_view::{CommandView, Intent};
use eidos::{signal, Signal, Ui};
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

pub(super) struct CommandSlot {
    opening: Signal<Option<Opening>>,
}

impl CommandSlot {
    pub fn mount(ui: &mut Ui, emit: impl Fn(CommandEvent) + 'static) -> Self {
        let opening = signal(None::<Opening>);
        let rows = opening.clone();
        let active = opening.clone();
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
        Self { opening }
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
