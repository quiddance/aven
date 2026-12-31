//! Inactive navigation controls for one independently bound regular window.
use aven_desktop_identity::Id;
use eidos::{signal, style, Layout, Signal, Ui};
use serde::Deserialize;
use std::rc::Rc;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    window: Id,
    token: Id,
    back: bool,
    forward: bool,
    loading: bool,
    enabled: bool,
}

#[derive(Clone, Copy, PartialOrd, Ord, PartialEq, Eq)]
enum Action {
    Back,
    Forward,
    Reload,
    Stop,
}

impl Action {
    fn wire(self) -> &'static str {
        match self {
            Self::Back => "back",
            Self::Forward => "forward",
            Self::Reload => "reload",
            Self::Stop => "stop",
        }
    }

    fn label(self) -> &'static str {
        match self {
            Self::Back => "Back",
            Self::Forward => "Forward",
            Self::Reload => "Reload",
            Self::Stop => "Stop",
        }
    }
}

#[derive(Clone, PartialEq)]
struct Button {
    lifetime: u64,
    revision: u64,
    action: Action,
    enabled: bool,
    event: Rc<str>,
}

impl Button {
    fn available(&self, current: &Signal<Option<u64>>) -> bool {
        self.enabled && current.get() == Some(self.revision)
    }
}

pub struct NavigationView {
    window: Id,
    revision: u64,
    page: u64,
    token: Option<Id>,
    active: Signal<Option<u64>>,
    items: Signal<Vec<Button>>,
}

impl NavigationView {
    pub fn mount(ui: &mut Ui, window: &str, emit: impl Fn(&[u8]) + 'static) -> Option<Self> {
        let window = Id::try_from(window.to_owned()).ok()?;
        let active = signal(None);
        let items = signal(Vec::<Button>::new());
        let rows = items.clone();
        let current = active.clone();
        let emit = Rc::new(emit);
        ui.for_each_keyed_layout(
            Layout::Row,
            style! {},
            move || rows.get(),
            |item| (item.lifetime, item.action),
            move |ui, item| {
                let label = item.with(|b| b.action.label());
                let click = item.clone();
                let send = emit.clone();
                let live = current.clone();
                let enabled = current.clone();
                ui.button(label, move || {
                    let event = click.with(|b| b.available(&live).then(|| b.event.clone()));
                    if let Some(event) = event {
                        live.set(None);
                        send(event.as_bytes());
                    }
                })
                .style(move || style! {enabled: item.with(|b| b.available(&enabled))});
            },
        );
        Some(Self {
            window,
            revision: 0,
            page: 0,
            token: None,
            active,
            items,
        })
    }

    /// The caller assigns revisions at production. Absence or rejection revokes the controls.
    /// Increase page for every target change, including a return to an earlier page.
    pub fn apply(&mut self, revision: u64, page: u64, bytes: Option<&[u8]>) -> bool {
        let newer = revision > self.revision;
        self.revision = self.revision.max(revision);
        let frame = bytes
            .filter(|_| newer && page > 0 && page >= self.page)
            // Serde also accepts positional arrays for named structs.
            .filter(|bytes| bytes.trim_ascii_start().starts_with(b"{"))
            .and_then(|bytes| serde_json::from_slice::<Frame>(bytes).ok())
            .filter(|f| {
                f.version == 1 && f.window == self.window && Some(&f.token) != self.token.as_ref()
            });
        let Some(frame) = frame else {
            if newer {
                self.page = self.page.max(page);
            }
            self.clear();
            return false;
        };
        let button = |action: Action, enabled| Button {
            lifetime: self.items.with(|items| {
                items
                    .iter()
                    .find(|b| self.page == page && b.action == action)
                    .map_or(revision, |b| b.lifetime)
            }),
            revision,
            action,
            enabled,
            event: format!(
                "1|{}|{}|{}",
                self.window.as_str(),
                frame.token.as_str(),
                action.wire()
            )
            .into(),
        };
        let mode = if frame.loading {
            Action::Stop
        } else {
            Action::Reload
        };
        let items = vec![
            button(Action::Back, frame.back),
            button(Action::Forward, frame.forward),
            button(mode, frame.enabled),
        ];
        self.page = page;
        self.token = Some(frame.token);
        eidos::batch(|| {
            self.active.set(Some(revision));
            self.items.set(items);
        });
        true
    }

    fn clear(&mut self) {
        self.active.set(None);
        self.items.set(Vec::new());
    }
}

impl Drop for NavigationView {
    fn drop(&mut self) {
        self.clear();
    }
}
