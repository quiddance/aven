//! Inactive Archive search. The owner supplies scoped results and all matching.
use super::{field::Appearance, ArchiveView, EmptyReason, LibraryField, RailLayout, RestoreIntent};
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
    field: LibraryField,
    issue: Signal<Option<SearchIssue>>,
    results: Signal<Option<Results>>,
    restore: Box<dyn Fn(u64, RestoreIntent)>,
}

fn revoke(issue: &Signal<Option<SearchIssue>>, results: &Signal<Option<Results>>) {
    issue.set(None);
    if let Some(old) = results.get() {
        // Invalidate callbacks immediately, even inside an outer UI batch.
        old.view.borrow().active.set(None);
        results.set(None);
    }
}

impl Search {
    fn retire(&self) {
        self.field.retire();
        revoke(&self.issue, &self.results);
    }
}

/// One presentation. Edits and restores are synchronous local callbacks only.
pub struct ArchiveSearch {
    state: Rc<Search>,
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
        Self::build(ui, opening, label, focus, edit, restore, None)
    }

    /// Mount the shared icon header in a composed Library presentation.
    /// Apple hosts must register the bold 48pt archivebox template and the
    /// regular 16pt arrow.uturn.backward template.
    pub fn mount_header(
        ui: &mut Ui,
        opening: &str,
        label: &str,
        layout: RailLayout,
        focus: bool,
        edit: impl Fn(u64, String, bool) -> bool + 'static,
        restore: impl Fn(u64, RestoreIntent) + 'static,
    ) -> Option<Self> {
        Self::build(ui, opening, label, focus, edit, restore, Some(layout))
    }

    fn build(
        ui: &mut Ui,
        opening: &str,
        label: &str,
        focus: bool,
        edit: impl Fn(u64, String, bool) -> bool + 'static,
        restore: impl Fn(u64, RestoreIntent) + 'static,
        layout: Option<RailLayout>,
    ) -> Option<Self> {
        let issue = signal(None);
        let results = signal(None);
        let old_issue = issue.clone();
        let old_results = results.clone();
        // The accepted draft selects the Windows empty copy. Retain no text here.
        let reason = Rc::new(Cell::new(EmptyReason::NoItems));
        let next = reason.clone();
        let field = LibraryField::prepare(
            ui,
            opening,
            label,
            "",
            focus,
            if layout.is_some() {
                Appearance::FramedHeader
            } else {
                Appearance::ArchiveProbe
            },
            move |generation, text, clear| {
                revoke(&old_issue, &old_results);
                let empty = if text.is_empty() {
                    EmptyReason::NoItems
                } else {
                    EmptyReason::NoMatches
                };
                if !edit(generation, text, clear) {
                    return false;
                }
                next.set(empty);
                true
            },
        )?;
        let state = Rc::new(Search {
            field,
            issue,
            results,
            restore: Box::new(restore),
        });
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
                let header = layout.map(|layout| (layout, reason.get()));
                row.view.borrow().attach(ui, header, move |intent| {
                    if let Some(search) = target
                        .upgrade()
                        .filter(|s| s.field.generation() == Some(generation))
                    {
                        (search.restore)(generation, intent);
                    }
                });
            },
        );
        Some(Self {
            state,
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
        if opening != self.state.field.opening() {
            return false;
        }
        let Some(current) = self.state.field.generation() else {
            return false;
        };
        if self.state.field.admitting() {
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
                self.state.field.show();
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
