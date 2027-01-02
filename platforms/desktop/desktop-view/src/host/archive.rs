//! One Archive-only Library opening beside a retained regular page.
use super::{footer::fits, mount, object, present, Body, Host, Id, Platform, RawValue};
use aven_library_view::{
    ArchiveSearch, ArchiveView, LibraryDrawer, LibraryField, RailAction, RailFrame, RailLayout,
    RailSection::Archived, SearchFrame, SearchIssue,
};
use eidos::{effect, signal, style, untrack, Element, Layout, Signal, Ui};
use serde::Deserialize;
use std::{
    cell::{Cell, RefCell},
    rc::Rc,
};

type Edit = dyn Fn(u64, &str, u64, &str, bool) -> bool;

#[derive(Clone)]
pub(super) struct Callbacks {
    edit: Rc<Edit>,
    age: Rc<dyn Fn(f64) -> String>,
}

/// Deliver committed queries directly to the current owner. The host must
/// allocate fresh opening IDs and deliver results after the input flush.
pub fn mount_window_with_archive(
    ui: &mut Ui,
    window: String,
    host: Host,
    edit: impl Fn(u64, &str, u64, &str, bool) -> bool + 'static,
    age: impl Fn(f64) -> String + 'static,
) -> Result<(), String> {
    mount(
        ui,
        window,
        Some(host),
        Body::Archive(Callbacks {
            edit: Rc::new(edit),
            age: Rc::new(age),
        }),
    )
    .map(drop)
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Data<'a> {
    opening: Id,
    style: String,
    width: u16,
    generation: u64,
    searching: bool,
    #[serde(borrow, default, deserialize_with = "present")]
    issue: Option<&'a RawValue>,
    #[serde(borrow)]
    body: &'a RawValue,
}

#[derive(PartialEq)]
pub(super) struct Grant {
    first: u64,
    root: u64,
    opening: Id,
    space: String,
    width: u16,
    generation: u64,
    session: String,
    revision: u64,
    issue: Option<SearchIssue>,
    body: Vec<u8>,
}

impl Grant {
    pub(super) fn continuation(&self) -> bool {
        self.first != self.root
    }

    fn render(
        &self,
        search: &mut ArchiveSearch,
        callbacks: &Callbacks,
        mac: bool,
        searching: bool,
    ) -> bool {
        search.apply_with_issue(
            SearchFrame {
                opening: self.opening.as_str(),
                generation: self.generation,
                session: &self.session,
                revision: self.revision,
                body: Some(&self.body),
            },
            if !mac && searching {
                "No Matches"
            } else {
                "No Archived Tabs"
            },
            |t| (callbacks.age)(t),
            self.issue,
        )
    }
}

struct State {
    layout: RailLayout,
    callbacks: Callbacks,
    emit: crate::HostOutput,
    viewport: eidos::Memo<eidos::Viewport>,
    current: Signal<Option<Rc<Grant>>>,
    // The keyed section may attach after several deliveries in a batch.
    // ArchiveSearch always needs revision one before a later revision.
    initial: RefCell<Option<Rc<Grant>>>,
    last: RefCell<Option<String>>,
    await_sidebar: Cell<bool>,
    generation: Cell<u64>,
    searching: Cell<bool>,
    consumed: Cell<bool>,
}

pub(crate) struct Slot {
    state: Rc<State>,
    _resize: eidos::Effect,
}

impl Slot {
    pub(super) fn new(
        ui: &Ui,
        platform: Platform,
        callbacks: Callbacks,
        emit: crate::HostOutput,
    ) -> Self {
        let state = Rc::new(State {
            layout: match platform {
                Platform::Mac => RailLayout::Mac,
                Platform::Windows => RailLayout::Windows,
            },
            callbacks,
            emit,
            viewport: ui.viewport(),
            current: signal(None),
            initial: RefCell::default(),
            last: RefCell::default(),
            await_sidebar: Cell::new(false),
            generation: Cell::new(0),
            searching: Cell::new(false),
            consumed: Cell::new(false),
        });
        let watch = state.clone();
        let resize = effect(move || {
            let width = watch.viewport.get().width;
            untrack(|| {
                if watch.current.get().is_some_and(|g| !fits(width, g.width)) {
                    watch.close();
                }
            });
        });
        Self {
            state,
            _resize: resize,
        }
    }

    pub(crate) fn mount(&self, ui: &mut Ui, sidebar: &Element) {
        let current = self.state.current.clone();
        sidebar.visible(move || current.with(Option::is_none));
        let state = self.state.clone();
        let current = state.current.clone();
        let visible = current.clone();
        ui.for_each_keyed_layout(
            Layout::Column,
            style! {min_height:0,align:eidos::Align::Stretch},
            move || current.get().into_iter().collect(),
            |g| g.first,
            move |ui, item| state.attach(ui, item),
        )
        .visible(move || visible.with(Option::is_some));
    }

    /// None is malformed. Some(None) is an old delivery and must not evict the current section.
    pub(super) fn prepare(&self, raw: &RawValue, space: &str, root: u64) -> Option<Option<Grant>> {
        let state = &self.state;
        let data: Data = object(raw.get().as_bytes())?;
        let current = state.current.get();
        let old = current.as_ref().filter(|g| g.opening == data.opening);
        // Switching openings requires an intervening ordinary sidebar frame.
        if old.is_none()
            && (state.await_sidebar.get()
                || state.last.borrow().as_deref() == Some(data.opening.as_str()))
        {
            return Some(None);
        }
        let generation = if old.is_some() {
            state.generation.get()
        } else {
            0
        };
        if data.generation < generation {
            return Some(None);
        }
        if data.style
            != if state.layout == RailLayout::Mac {
                "mac"
            } else {
                "windows"
            }
            || !(360..=480).contains(&data.width)
            || !fits(state.viewport.get().width, data.width)
            || data.generation != generation
            || data.searching != (old.is_some() && state.searching.get())
            || old.is_some_and(|g| g.space != space)
        {
            return None;
        }
        let issue = match data.issue {
            None => None,
            Some(raw)
                if data.searching
                    && serde_json::from_str::<String>(raw.get()).ok()? == "queryTooLong" =>
            {
                Some(SearchIssue::QueryTooLong)
            }
            _ => return None,
        };
        let body = data.body.get().as_bytes();
        let (session, revision) = ArchiveView::validate_frame(body, issue)?;
        if let Some(previous) = old.filter(|g| g.generation == generation) {
            if previous.session != session {
                return None;
            }
            if revision <= previous.revision {
                return Some(None);
            }
        } else if revision != 1 || current.as_ref().is_some_and(|g| g.session == session) {
            return None;
        }
        Some(Some(Grant {
            first: old.map_or(root, |g| g.first),
            root,
            opening: data.opening,
            space: space.into(),
            width: data.width,
            generation,
            session,
            revision,
            issue,
            body: body.into(),
        }))
    }

    pub(super) fn publish(&self, grant: Grant) {
        let state = &self.state;
        let grant = Rc::new(grant);
        if !grant.continuation() {
            state.await_sidebar.set(true);
            state.last.replace(Some(grant.opening.as_str().into()));
            state.generation.set(0);
            state.searching.set(false);
        }
        if grant.revision == 1 {
            state.initial.replace(Some(grant.clone()));
        }
        state.consumed.set(false);
        state.current.set(Some(grant));
    }

    pub(super) fn sidebar(&self) {
        self.close();
        self.state.await_sidebar.set(false);
    }

    pub(crate) fn close(&self) {
        self.state.close();
    }
}

impl State {
    fn close(&self) {
        self.initial.take();
        self.current.set(None);
    }

    fn active(&self, root: u64) -> Option<Rc<Grant>> {
        self.current
            .get()
            .filter(|g| g.root == root && fits(self.viewport.get().width, g.width))
    }

    fn send(&self, root: u64, action: &str) -> bool {
        let Some(g) = self.active(root) else {
            return false;
        };
        if g.generation != self.generation.get() || self.consumed.replace(true) {
            return false;
        }
        (self.emit)(format!("1|{}|{}|{action}", g.opening.as_str(), g.generation).as_bytes());
        true
    }

    fn edit(&self, root: u64, generation: u64, text: &str, clear: bool) -> bool {
        let Some(g) = self.active(root) else {
            return false;
        };
        if self.consumed.get()
            || self.generation.get().checked_add(1) != Some(generation)
            || !(self.callbacks.edit)(root, g.opening.as_str(), generation, text, clear)
        {
            if self.active(root).is_some() {
                self.close();
            }
            return false;
        }
        if self.active(root).is_none() {
            return false;
        }
        self.generation.set(generation);
        self.searching.set(!text.is_empty());
        true
    }

    fn attach(self: &Rc<Self>, ui: &mut Ui, item: Signal<Rc<Grant>>) {
        let width = item.clone();
        ui.style(move || {
            let width = f32::from(width.get().width);
            style! {width:width,grow:1,min_height:0,align:eidos::Align::Stretch}
        });
        let rail = self.clone();
        let body = self.clone();
        let rows = item.clone();
        let mut drawer = LibraryDrawer::mount(
            ui,
            item.get().opening.as_str(),
            move |root, action| match action {
                RailAction::Back => {
                    if rail.send(root, "back") {
                        rail.close();
                    }
                }
                RailAction::Select(Archived) => {
                    rail.send(root, "archived");
                }
                _ => {}
            },
            move |ui, _| body.attach_search(ui, rows.clone()),
        )
        .expect("validated Library opening");
        let state = self.clone();
        effect(move || {
            let g = item.get();
            untrack(|| {
                if state.active(g.root).is_some()
                    && !drawer.update(RailFrame {
                        opening: g.opening.as_str(),
                        revision: g.root,
                        available: &[Archived],
                        selected: Archived,
                        back_help: "Back to Browser",
                        layout: state.layout,
                    })
                {
                    state.close();
                }
            });
        });
    }

    fn attach_search(self: &Rc<Self>, ui: &mut Ui, item: Signal<Rc<Grant>>) {
        let mac = self.layout == RailLayout::Mac;
        let edits = self.clone();
        let restore = self.clone();
        let rendered = Rc::new(Cell::new(0));
        let source = rendered.clone();
        let target = rendered.clone();
        let mut search = ArchiveSearch::mount_header(
            ui,
            item.get().opening.as_str(),
            LibraryField::header_label(Archived, mac).unwrap(),
            self.layout,
            false,
            move |generation, text, clear| edits.edit(source.get(), generation, &text, clear),
            move |generation, intent| {
                if restore.generation.get() == generation {
                    if let Ok(wire) = String::from_utf8(intent.wire()) {
                        restore.send(target.get(), &format!("restore|{wire}"));
                    }
                }
            },
        )
        .expect("validated Archive search");
        let state = self.clone();
        effect(move || {
            let g = item.get();
            untrack(|| {
                if state.active(g.root).is_none() || rendered.get() == g.root {
                    return;
                }
                let apply = |grant: &Grant, search: &mut ArchiveSearch| {
                    grant.render(search, &state.callbacks, mac, state.searching.get())
                };
                let initial = state.initial.take();
                if initial.is_some_and(|first| first.root != g.root && !apply(&first, &mut search))
                    || !apply(&g, &mut search)
                {
                    if state.active(g.root).is_some() {
                        state.close();
                    }
                } else {
                    rendered.set(g.root);
                }
            });
        });
    }
}
