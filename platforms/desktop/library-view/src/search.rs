//! Inactive Archive search. The owner supplies scoped results and all matching.
use super::{ArchiveView, RestoreIntent};
use eidos::{batch, signal, style, Signal, Ui};
use std::{
    cell::{Cell, RefCell},
    collections::HashSet,
    rc::Rc,
};

#[derive(Clone)]
struct Results {
    generation: u64,
    view: Rc<RefCell<ArchiveView>>,
}

impl PartialEq for Results {
    fn eq(&self, other: &Self) -> bool {
        Rc::ptr_eq(&self.view, &other.view)
    }
}

struct Search {
    shown: Signal<bool>,
    generation: Cell<Option<u64>>,
    results: Signal<Option<Results>>,
    edit: Box<dyn Fn(u64, String, bool)>,
    restore: Box<dyn Fn(u64, RestoreIntent)>,
}

impl Search {
    fn revoke(&self) {
        if let Some(old) = self.results.get() {
            // Invalidate callbacks immediately, even inside an outer UI batch.
            old.view.borrow().active.set(None);
            self.results.set(None);
        }
    }

    fn retire(&self) {
        self.generation.set(None);
        self.revoke();
        self.shown.set(false);
    }

    fn changed(&self, text: String, clear: bool) {
        let Some(current) = self.generation.get() else {
            return;
        };
        let Some(next) = current.checked_add(1) else {
            return self.retire();
        };
        self.generation.set(Some(next));
        self.revoke();
        (self.edit)(next, text, clear);
    }
}

/// One presentation. Edits and restores are synchronous local callbacks only.
pub struct ArchiveSearch {
    state: Rc<Search>,
    sessions: HashSet<String>,
}

impl ArchiveSearch {
    /// The edit callback receives the new generation, committed text and whether
    /// Clear Search was pressed. Never queue, serialize or log query text.
    pub fn mount(
        ui: &mut Ui,
        label: &str,
        focus: bool,
        edit: impl Fn(u64, String, bool) + 'static,
        restore: impl Fn(u64, RestoreIntent) + 'static,
    ) -> Option<Self> {
        if label.trim().is_empty() || label.contains('\0') {
            return None;
        }
        let state = Rc::new(Search {
            shown: signal(false),
            generation: Cell::new(Some(0)),
            results: signal(None),
            edit: Box::new(edit),
            restore: Box::new(restore),
        });
        let shown = state.shown.clone();
        let weak = Rc::downgrade(&state);
        let label = label.to_owned();
        ui.show_when(
            move || shown.get(),
            move |ui| {
                let Some(search) = weak.upgrade() else {
                    return;
                };
                ui.row(style! {grow:0, shrink:0}, |ui| {
                    let query = signal(String::new());
                    let field = ui.input(label.clone(), query.clone());
                    field.style(|| style! {grow:1, min_width:0, secondary_placeholder:true});
                    let edits = search.clone();
                    field.on_committed_edit(move |text| edits.changed(text, false));
                    if focus {
                        field.request_focus();
                    }
                    let visible = query.clone();
                    let clear = search.clone();
                    ui.show_when(
                        move || visible.with(|text| !text.is_empty()),
                        move |ui| {
                            let field = field.clone();
                            let query = query.clone();
                            let clear = clear.clone();
                            ui.button("Clear Search", move || {
                                if clear.generation.get().is_none() || query.with(String::is_empty)
                                {
                                    return;
                                }
                                batch(|| {
                                    query.set(String::new());
                                    field.request_focus();
                                    clear.changed(String::new(), true);
                                });
                            });
                        },
                    );
                });
            },
        );
        let results = state.results.clone();
        let target = Rc::downgrade(&state);
        ui.for_each_keyed_layout(
            eidos::Layout::Column,
            style! {grow:1, min_height:0},
            move || results.get().into_iter().collect(),
            |row| row.generation,
            move |ui, item| {
                ui.style(|| style! {grow:1, min_height:0});
                let row = item.get();
                let generation = row.generation;
                let target = target.clone();
                row.view.borrow().attach(ui, move |intent| {
                    if let Some(search) = target
                        .upgrade()
                        .filter(|s| s.generation.get() == Some(generation))
                    {
                        (search.restore)(generation, intent);
                    }
                });
            },
        );
        Some(Self {
            state,
            sessions: HashSet::new(),
        })
    }

    /// Absence is unconditional denial. Delay from an older generation or a
    /// previously applied revision cannot evict current results.
    pub fn apply(
        &mut self,
        generation: u64,
        session: &str,
        revision: u64,
        bytes: Option<&[u8]>,
        empty: &str,
        age: impl Fn(f64) -> String,
    ) -> bool {
        let Some(current) = self.state.generation.get() else {
            return false;
        };
        if bytes.is_some() && generation < current {
            return false;
        }
        let row = self.state.results.get();
        if bytes.is_some()
            && current == generation
            && row.as_ref().is_some_and(|r| {
                let view = r.view.borrow();
                session == view.session.as_str() && revision <= view.latest
            })
        {
            return false;
        }
        batch(|| {
            let accepted = bytes.is_some_and(|data| {
                if current != generation || !data.trim_ascii_start().starts_with(b"{") {
                    return false;
                }
                if let Some(row) = row {
                    let mut view = row.view.borrow_mut();
                    return view.session.as_str() == session
                        && view.apply(revision, Some(data), empty, age);
                }
                if revision != 1 || !self.sessions.insert(session.to_owned()) {
                    return false;
                }
                let Some(mut view) = ArchiveView::prepare(session) else {
                    return false;
                };
                if !view.apply(revision, Some(data), empty, age) {
                    return false;
                }
                self.state.results.set(Some(Results {
                    generation,
                    view: Rc::new(RefCell::new(view)),
                }));
                self.state.shown.set(true);
                true
            });
            if !accepted {
                self.state.retire();
            }
            accepted
        })
    }
}

impl Drop for ArchiveSearch {
    fn drop(&mut self) {
        self.state.retire();
    }
}
