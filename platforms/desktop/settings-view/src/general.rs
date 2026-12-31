//! Inactive General pane. Each group retains its own scoped, single-use edits.
use crate::{
    default_browser::DefaultBrowser, sidebar::SidebarSettings, startup::Startup, switcher::Switcher,
};
use aven_desktop_identity::Id;
use eidos::{batch, style, Ui};
use std::rc::Rc;

pub enum Heading {
    Startup,
    DefaultBrowser,
    Sidebar,
    Switcher,
}

pub struct Sessions {
    startup: Id,
    default_browser: Option<Id>,
    sidebar: Id,
    switcher: Id,
}

impl Sessions {
    pub fn new(startup: Id, sidebar: Id, switcher: Id) -> Option<Self> {
        (startup != sidebar && startup != switcher && sidebar != switcher).then_some(Self {
            startup,
            default_browser: None,
            sidebar,
            switcher,
        })
    }

    pub fn with_default_browser(mut self, session: Id) -> Option<Self> {
        if self.default_browser.is_some()
            || [&self.startup, &self.sidebar, &self.switcher].contains(&&session)
        {
            return None;
        }
        self.default_browser = Some(session);
        Some(self)
    }
}

pub struct GeneralPane {
    startup: Startup,
    default_browser: Option<DefaultBrowser>,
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
            let default_browser = sessions.default_browser.map(|session| {
                let dispatch = sink.clone();
                DefaultBrowser::mount(ui, window, session.as_str(), move |e| dispatch(e))
                    .expect("validated Default browser scope")
            });
            let sidebar =
                SidebarSettings::mount(ui, window, sessions.sidebar.as_str(), move |e| second(e))
                    .expect("validated sidebar scope");
            before_switcher(ui);
            let switcher =
                Switcher::mount(ui, window, sessions.switcher.as_str(), move |e| sink(e))
                    .expect("validated switcher scope");
            pane = Some(Self {
                startup,
                default_browser,
                sidebar,
                switcher,
            });
        });
        pane.expect("synchronous scroll content")
    }

    /// Revoke all mounted groups when the owner cannot present a complete frame.
    pub fn clear(&mut self, revision: u64) {
        batch(|| {
            self.startup.apply(revision, None);
            if let Some(view) = &mut self.default_browser {
                view.apply(revision, None);
            }
            self.sidebar.apply(revision, None);
            self.switcher.apply(revision, None);
        });
    }

    /// Publish a complete revision atomically. A partial or stale update clears all groups.
    pub fn apply(&mut self, revision: u64, groups: [&[u8]; 3]) -> bool {
        self.publish(revision, groups, None)
    }

    pub fn apply_with_default_browser(
        &mut self,
        revision: u64,
        groups: [&[u8]; 3],
        default_browser: &[u8],
    ) -> bool {
        self.publish(revision, groups, Some(default_browser))
    }

    fn publish(
        &mut self,
        revision: u64,
        [startup, sidebar, switcher]: [&[u8]; 3],
        default_browser: Option<&[u8]>,
    ) -> bool {
        batch(|| {
            let first = self.startup.apply(revision, Some(startup));
            let complete = match (&mut self.default_browser, default_browser) {
                (Some(view), Some(data)) => view.apply(revision, Some(data)),
                (None, None) => true,
                _ => false,
            };
            if first
                && complete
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
            Heading::DefaultBrowser => self
                .default_browser
                .as_ref()
                .is_some_and(|view| view.reveal(revision)),
            Heading::Sidebar => self.sidebar.reveal(revision),
            Heading::Switcher => self.switcher.reveal(revision),
        }
    }
}
