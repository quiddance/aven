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
    generation: u64,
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

pub(super) struct CommandSlot {
    route: Signal<Option<CommandRoute>>,
    mounted: Rc<RefCell<Option<CommandView>>>,
}

impl CommandSlot {
    pub fn mount(ui: &mut Ui, emit: impl Fn(CommandEvent) + 'static) -> Self {
        let route = signal(None::<CommandRoute>);
        let rows = route.clone();
        let active = route.clone();
        let mounted = Rc::new(RefCell::new(None));
        let target = mounted.clone();
        let send = Rc::new(emit);
        ui.for_each_keyed(
            move || rows.get().into_iter().collect(),
            |item| item.generation,
            move |ui, item| {
                let binding = item.get();
                let current = active.clone();
                let send = send.clone();
                let session = binding.scope.session.clone();
                let view = CommandView::mount(ui, &session, move |intent| {
                    if current.with(|route| route.as_ref() == Some(&binding)) {
                        send(CommandEvent {
                            route: binding.clone(),
                            intent,
                        });
                    }
                });
                target.replace(view);
            },
        );
        Self { route, mounted }
    }

    pub fn route(&self) -> Option<CommandRoute> {
        self.route.get()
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
            self.mounted.take();
            self.route.set(Some(CommandRoute {
                generation,
                scope: Rc::new(scope),
            }));
        }
        // Like Find, a deferred new mount cannot accept synchronous owner input.
        self.mounted.borrow().is_some()
    }

    pub fn apply(&self, route: &CommandRoute, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.route().as_ref() == Some(route)
            && self
                .mounted
                .borrow_mut()
                .as_mut()
                .is_some_and(|view| view.apply(revision, bytes))
    }

    pub fn is_current(&self, event: &CommandEvent) -> bool {
        self.route().as_ref() == Some(&event.route)
            && self
                .mounted
                .borrow()
                .as_ref()
                .is_some_and(|view| view.is_current(&event.intent))
    }

    pub fn close(&self) {
        self.mounted.take();
        self.route.set(None);
    }
}

impl Drop for CommandSlot {
    fn drop(&mut self) {
        self.close();
    }
}
