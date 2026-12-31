//! Inactive General pane. Each group retains its own scoped, single-use edits.
use crate::{sidebar::SidebarSettings, startup::Startup, switcher::Switcher};
use aven_desktop_identity::Id;
use eidos::{batch, style, Ui};
use std::rc::Rc;

pub enum Heading {
    Startup,
    Sidebar,
    Switcher,
}

pub struct Sessions {
    startup: Id,
    sidebar: Id,
    switcher: Id,
}

impl Sessions {
    pub fn new(startup: Id, sidebar: Id, switcher: Id) -> Option<Self> {
        (startup != sidebar && startup != switcher && sidebar != switcher).then_some(Self {
            startup,
            sidebar,
            switcher,
        })
    }
}

pub struct GeneralPane {
    startup: Startup,
    sidebar: SidebarSettings,
    switcher: Switcher,
}

impl GeneralPane {
    /// All groups use the same ordinary scroll. The caller may insert additional
    /// General content before the switcher without changing the group scopes.
    pub fn mount(
        ui: &mut Ui,
        window: &Id,
        sessions: Sessions,
        before_switcher: impl FnOnce(&mut Ui),
        emit: impl Fn(&[u8]) + 'static,
    ) -> Self {
        let mut pane = None;
        let window = window.as_str();
        let sink = Rc::new(emit);
        ui.scroll(style! {grow: 1}, |ui| {
            let first = sink.clone();
            let second = sink.clone();
            let startup = Startup::mount(ui, window, sessions.startup.as_str(), move |e| first(e))
                .expect("validated Startup scope");
            let sidebar =
                SidebarSettings::mount(ui, window, sessions.sidebar.as_str(), move |e| second(e))
                    .expect("validated sidebar scope");
            before_switcher(ui);
            let switcher =
                Switcher::mount(ui, window, sessions.switcher.as_str(), move |e| sink(e))
                    .expect("validated switcher scope");
            pane = Some(Self {
                startup,
                sidebar,
                switcher,
            });
        });
        pane.expect("synchronous scroll content")
    }

    /// Revoke all three groups when the owner cannot present a complete frame.
    pub fn clear(&mut self, revision: u64) {
        batch(|| {
            self.startup.apply(revision, None);
            self.sidebar.apply(revision, None);
            self.switcher.apply(revision, None);
        });
    }

    /// Publish a complete revision atomically. A partial or stale update clears all groups.
    pub fn apply(&mut self, revision: u64, [startup, sidebar, switcher]: [&[u8]; 3]) -> bool {
        batch(|| {
            if self.startup.apply(revision, Some(startup))
                && self.sidebar.apply(revision, Some(sidebar))
                && self.switcher.apply(revision, Some(switcher))
            {
                return true;
            }
            self.clear(revision);
            false
        })
    }

    pub fn reveal(&self, revision: u64, heading: Heading) -> bool {
        match heading {
            Heading::Startup => self.startup.reveal(revision),
            Heading::Sidebar => self.sidebar.reveal(revision),
            Heading::Switcher => self.switcher.reveal(revision),
        }
    }
}
