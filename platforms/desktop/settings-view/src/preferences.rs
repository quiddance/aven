//! One independently scoped, single-use presentation of a Settings group.
use aven_desktop_identity::Id;
use eidos::{signal, Signal, Ui};
use std::rc::{Rc, Weak};

type Sink = dyn Fn(&[u8]);

#[derive(Clone)]
pub(super) struct Binding {
    active: Signal<Option<u64>>,
    revision: u64,
    prefix: Rc<str>,
    sink: Weak<Sink>,
}

impl Binding {
    pub fn enabled(&self) -> bool {
        self.active.get() == Some(self.revision)
    }
    pub fn send(&self, field: &str, value: &str) {
        if self.enabled() {
            self.active.set(None);
            if let Some(emit) = self.sink.upgrade() {
                emit(format!("{}|{field}|{value}", self.prefix).as_bytes());
            }
        }
    }
}

pub(super) struct Group<T: Clone + PartialEq + 'static> {
    window: Id,
    session: Id,
    latest: u64,
    active: Signal<Option<u64>>,
    items: Signal<Vec<(u64, T)>>,
    emit: Rc<Sink>,
}

impl<T: Clone + PartialEq + 'static> Group<T> {
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        emit: impl Fn(&[u8]) + 'static,
        render: impl Fn(&mut Ui, T, Binding) + 'static,
    ) -> Option<Self> {
        let view = Self {
            window: Id::try_from(window.to_owned()).ok()?,
            session: Id::try_from(session.to_owned()).ok()?,
            latest: 0,
            active: signal(None),
            items: signal(Vec::new()),
            emit: Rc::new(emit),
        };
        let items = view.items.clone();
        let active = view.active.clone();
        let sink = Rc::downgrade(&view.emit);
        let prefix = format!("1|{window}|{session}");
        // Value-only edits preserve queued native events. Retire the controls
        // and their observers when the owner replaces the revision.
        ui.for_each_keyed(
            move || items.get(),
            |(revision, _)| *revision,
            move |ui, item| {
                let (revision, values) = item.get();
                render(
                    ui,
                    values,
                    Binding {
                        active: active.clone(),
                        revision,
                        prefix: format!("{prefix}|{revision}").into(),
                        sink: sink.clone(),
                    },
                );
            },
        );
        Some(view)
    }
    pub fn matches(&self, version: u8, window: Id, session: Id, revision: u64) -> bool {
        version == 1 && window == self.window && session == self.session && revision == self.latest
    }
    pub fn apply(
        &mut self,
        revision: u64,
        bytes: Option<&[u8]>,
        decode: impl FnOnce(&Self, &[u8]) -> Option<T>,
    ) -> bool {
        let next = if revision > self.latest {
            self.latest = revision;
            bytes
                .filter(|b| b.len() <= 4096 && b.trim_ascii_start().starts_with(b"{"))
                .and_then(|b| decode(self, b))
        } else {
            None
        };
        let accepted = next.is_some();
        eidos::batch(|| {
            self.active.set(accepted.then_some(revision));
            self.items
                .set(next.into_iter().map(|values| (revision, values)).collect());
        });
        accepted
    }
}

impl<T: Clone + PartialEq + 'static> Drop for Group<T> {
    fn drop(&mut self) {
        self.active.set(None);
        self.items.set(Vec::new());
    }
}
