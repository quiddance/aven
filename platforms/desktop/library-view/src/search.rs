//! Inactive Archive search. The owner supplies scoped results and all matching.
use super::{ArchiveView, Id, RestoreIntent};
use eidos::{batch, signal, style, Signal, Ui};
use std::{
    cell::{Cell, RefCell},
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

/// A recoverable status selected by the owner, independent of the v1 results body.
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum SearchIssue {
    QueryTooLong,
}

struct Search {
    issue: Signal<Option<SearchIssue>>,
    shown: Signal<bool>,
    generation: Cell<Option<u64>>,
    results: Signal<Option<Results>>,
    admitting: Cell<bool>,
    edit: Box<dyn Fn(u64, String, bool) -> bool>,
    restore: Box<dyn Fn(u64, RestoreIntent)>,
}

impl Search {
    fn revoke(&self) {
        self.issue.set(None);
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

    fn admit(&self, text: String, clear: bool) -> bool {
        let Some(current) = self.generation.get() else {
            return false;
        };
        if self.admitting.replace(true) || current == u64::MAX {
            self.retire();
            return false;
        }
        let next = current + 1;
        self.revoke();
        let accepted = (self.edit)(next, text, clear);
        self.admitting.set(false);
        // A synchronous refusal, nested edit or owner dismissal wins over acceptance.
        if !accepted || self.generation.get() != Some(current) {
            self.retire();
            return false;
        }
        self.generation.set(Some(next));
        true
    }
}

/// One presentation. Edits and restores are synchronous local callbacks only.
pub struct ArchiveSearch {
    state: Rc<Search>,
    opening: Id,
    last_session: Option<String>,
}

/// Owner-issued context for a v1 result body. Bind the opening independently at mount.
pub struct SearchFrame<'a> {
    pub opening: &'a str,
    pub generation: u64,
    pub session: &'a str,
    pub revision: u64,
    pub body: Option<&'a [u8]>,
}

impl ArchiveSearch {
    /// Admit committed edits after native input, but explicit Clear Search before
    /// mutating the field. Return false to retire. Refresh after native flush.
    /// Never queue, serialize or log query text.
    pub fn mount(
        ui: &mut Ui,
        opening: &str,
        label: &str,
        focus: bool,
        edit: impl Fn(u64, String, bool) -> bool + 'static,
        restore: impl Fn(u64, RestoreIntent) + 'static,
    ) -> Option<Self> {
        let opening = Id::try_from(opening.to_owned()).ok()?;
        if label.trim().is_empty() || label.contains('\0') {
            return None;
        }
        let state = Rc::new(Search {
            shown: signal(false),
            issue: signal(None),
            generation: Cell::new(Some(0)),
            results: signal(None),
            admitting: Cell::new(false),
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
                    field.on_committed_edit(move |text| {
                        edits.admit(text, false);
                    });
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
                                if clear.admit(String::new(), true) {
                                    batch(|| {
                                        query.set(String::new());
                                        field.request_focus();
                                    });
                                }
                            });
                        },
                    );
                });
            },
        );
        let issue = state.issue.clone();
        ui.show_when(
            move || issue.get() == Some(SearchIssue::QueryTooLong),
            |ui| {
                ui.text(|| "Search Archived Tabs is too long.".into())
                    .windows_live_polite();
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
            opening,
            last_session: None,
        })
    }

    /// Absence denies the matching opening. Delay from an older generation or a
    /// previously applied revision cannot evict current results.
    pub fn apply(
        &mut self,
        frame: SearchFrame<'_>,
        empty: &str,
        age: impl Fn(f64) -> String,
    ) -> bool {
        self.apply_with_issue(frame, empty, age, None)
    }

    /// An issue requires a validated empty, non-restoring frame. Keep the field
    /// mounted and present the status separately from the empty-results copy.
    pub fn apply_with_issue(
        &mut self,
        SearchFrame {
            opening,
            generation,
            session,
            revision,
            body: bytes,
        }: SearchFrame<'_>,
        empty: &str,
        age: impl Fn(f64) -> String,
        issue: Option<SearchIssue>,
    ) -> bool {
        if opening != self.opening.as_str() {
            return false;
        }
        let Some(current) = self.state.generation.get() else {
            return false;
        };
        if self.state.admitting.get() {
            if bytes.is_none() {
                self.state.retire();
            }
            return false;
        }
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
                        && view.apply_results(revision, Some(data), empty, age, issue);
                }
                if revision != 1 || self.last_session.as_deref() == Some(session) {
                    return false;
                }
                let Some(mut view) = ArchiveView::prepare(session) else {
                    return false;
                };
                if !view.apply_results(revision, Some(data), empty, age, issue) {
                    return false;
                }
                self.last_session = Some(session.to_owned());
                self.state.results.set(Some(Results {
                    generation,
                    view: Rc::new(RefCell::new(view)),
                }));
                self.state.shown.set(true);
                true
            });
            if accepted {
                self.state.issue.set(issue);
            } else {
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
