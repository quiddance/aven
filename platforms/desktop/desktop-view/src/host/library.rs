//! One owner-authorized Library section beside a retained regular page.
use super::{footer::fits, mount, object, present, Body, Host, Id, Platform, RawValue};
use aven_download_view::{DownloadDrawer, DownloadView, Host as DownloadsHost};
use aven_library_view::{
    ArchiveSearch, ArchiveView, LibraryDrawer, LibraryField, RailAction, RailFrame, RailLayout,
    RailSection::{self, Archived, Downloads},
    SearchFrame, SearchIssue,
};
use eidos::{effect, signal, style, untrack, Element, Layout, Signal, Ui};
use serde::Deserialize;
use std::{
    cell::{Cell, RefCell},
    collections::HashSet,
    rc::Rc,
};

type Edit = dyn Fn(u64, &str, u64, &str, bool) -> bool;

#[derive(Clone)]
pub(super) struct Callbacks {
    edit: Rc<Edit>,
    section: Section,
}

#[derive(Clone)]
enum Section {
    Archive(Rc<dyn Fn(f64) -> String>),
    Downloads(DownloadDrawer),
}

impl Callbacks {
    pub(super) fn kind(&self) -> &'static str {
        match self.section {
            Section::Archive(_) => "archive",
            Section::Downloads(_) => "downloads",
        }
    }

    fn rail(&self) -> RailSection {
        match self.section {
            Section::Archive(_) => Archived,
            Section::Downloads(_) => Downloads,
        }
    }
}

/// Mount a regular Library Downloads owner. Opening the Windows footer
/// flyout remains a separate host action and never grants this section.
pub fn mount_window_with_downloads(
    ui: &mut Ui,
    window: String,
    host: DownloadsHost,
    edit: impl Fn(u64, &str, u64, &str, bool) -> bool + 'static,
    narrow: Signal<bool>,
    available: impl Fn(&str) -> bool + 'static,
) -> Result<(), String> {
    let placement = match host {
        #[cfg(target_vendor = "apple")]
        DownloadsHost::Mac => Host::Mac,
        DownloadsHost::Windows { .. } => Host::Windows,
    };
    let drawer = DownloadDrawer::new(&window, host, narrow, available)
        .ok_or("invalid Downloads configuration")?;
    mount(
        ui,
        window,
        Some(placement),
        Body::Library(Callbacks {
            edit: Rc::new(edit),
            section: Section::Downloads(drawer),
        }),
    )
    .map(drop)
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
        Body::Library(Callbacks {
            edit: Rc::new(edit),
            section: Section::Archive(Rc::new(age)),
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
    #[serde(borrow, default, deserialize_with = "present")]
    revision: Option<&'a RawValue>,
    #[serde(borrow, default, deserialize_with = "present")]
    lifetime: Option<&'a RawValue>,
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
    lifetime: u64,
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
        age: &dyn Fn(f64) -> String,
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
            age,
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
    // Bound the pilot replay ledger to this window, including retired openings.
    spent: RefCell<HashSet<String>>,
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
            spent: RefCell::default(),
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

    pub(super) fn accepts(&self, archive: bool, downloads: bool) -> bool {
        (archive, downloads)
            == match self.state.callbacks.section {
                Section::Archive(_) => (true, false),
                Section::Downloads(_) => (false, true),
            }
    }

    /// None is malformed. Some(None) is an old delivery and must not evict the current section.
    pub(super) fn prepare(&self, raw: &RawValue, space: &str, root: u64) -> Option<Option<Grant>> {
        let state = &self.state;
        let data: Data = object(raw.get().as_bytes())?;
        let current = state.current.get();
        let old = current.as_ref().filter(|g| g.opening == data.opening);
        // Switching openings requires an intervening ordinary sidebar frame.
        if old.is_none()
            && (state.await_sidebar.get() || state.spent.borrow().contains(data.opening.as_str()))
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
        let (session, revision, lifetime) = match &state.callbacks.section {
            Section::Archive(_) => {
                if data.revision.is_some() || data.lifetime.is_some() {
                    return None;
                }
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
                (session, revision, 0)
            }
            Section::Downloads(drawer) => {
                if issue.is_some() {
                    return None;
                }
                let revision: u64 = serde_json::from_str(data.revision?.get()).ok()?;
                let lifetime: u64 = serde_json::from_str(data.lifetime?.get()).ok()?;
                if lifetime == 0 || revision == 0 {
                    return None;
                }
                if let Some(previous) = old {
                    if revision <= previous.revision
                        || lifetime < previous.lifetime
                        || (previous.generation != generation && lifetime == previous.lifetime)
                    {
                        return Some(None);
                    }
                } else if (revision, lifetime) != (1, 1) {
                    return None;
                }
                let token = drawer.validate_frame(body)?;
                if state.spent.borrow().contains(&token) {
                    return Some(None);
                }
                if token == data.opening.as_str() {
                    return None;
                }
                (token, revision, lifetime)
            }
        };
        if state.spent.borrow().len() + usize::from(old.is_none()) + usize::from(lifetime != 0)
            > 65536
        {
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
            lifetime,
            issue,
            body: body.into(),
        }))
    }

    pub(super) fn publish(&self, grant: Grant) {
        let state = &self.state;
        let grant = Rc::new(grant);
        if !grant.continuation() {
            state.await_sidebar.set(true);
            state
                .spent
                .borrow_mut()
                .insert(grant.opening.as_str().into());
            state.generation.set(0);
            state.searching.set(false);
        }
        if grant.lifetime != 0 {
            state.spent.borrow_mut().insert(grant.session.clone());
        } else if grant.revision == 1 {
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
            style! {width:width,grow:1,shrink:1,min_height:0,align:eidos::Align::Stretch}
        });
        let rail = self.clone();
        let body = self.clone();
        let rows = item.clone();
        let section = self.callbacks.rail();
        let mut drawer = LibraryDrawer::mount(
            ui,
            item.get().opening.as_str(),
            move |root, action| match action {
                RailAction::Back => {
                    if rail.send(root, "back") {
                        rail.close();
                    }
                }
                RailAction::Select(choice) if choice == section => {
                    rail.send(
                        root,
                        if section == Archived {
                            "archived"
                        } else {
                            "downloads"
                        },
                    );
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
                        available: &[section],
                        selected: section,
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
        let actions = self.clone();
        let rendered = Rc::new(Cell::new(0));
        let source = rendered.clone();
        let target = rendered.clone();
        let label = LibraryField::header_label(self.callbacks.rail(), mac).unwrap();
        match &self.callbacks.section {
            Section::Downloads(drawer) => {
                let view = Rc::new(RefCell::new(None::<DownloadView>));
                let owner = view.clone();
                let mut field = None;
                let opening = item.get();
                let first = opening.first;
                let downloads = drawer.mount(
                    ui,
                    |ui| {
                        field = LibraryField::mount(
                            ui,
                            opening.opening.as_str(),
                            label,
                            "",
                            false,
                            move |generation, text, clear| {
                                // The editor belongs to the opening, even while this
                                // batch replaces progress rows. Never let an earlier
                                // opening submit text into a replacement editor.
                                let Some(g) = edits.current.get().filter(|g| g.first == first)
                                else {
                                    return false;
                                };
                                if let Some(view) = owner.borrow().as_ref() {
                                    view.withdraw();
                                }
                                edits.edit(g.root, generation, &text, clear)
                            },
                        );
                    },
                    move |revision, lifetime, bytes| {
                        let root = target.get();
                        if actions
                            .active(root)
                            .is_some_and(|g| (g.revision, g.lifetime) == (revision, lifetime))
                        {
                            if let Ok(wire) = std::str::from_utf8(bytes) {
                                actions.send(root, &format!("action|{wire}"));
                            }
                        }
                    },
                );
                let (Some(field), Some(downloads)) = (field, downloads) else {
                    self.close();
                    return;
                };
                view.replace(Some(downloads));
                self.watch(item, rendered, move |g| {
                    let _keep = &field;
                    view.borrow_mut()
                        .as_mut()
                        .is_some_and(|view| view.apply(g.revision, g.lifetime, &g.body))
                });
            }
            Section::Archive(age) => {
                let mut search = ArchiveSearch::mount_header(
                    ui,
                    item.get().opening.as_str(),
                    label,
                    self.layout,
                    false,
                    move |generation, text, clear| {
                        edits.edit(source.get(), generation, &text, clear)
                    },
                    move |generation, intent| {
                        if actions.generation.get() == generation {
                            if let Ok(wire) = String::from_utf8(intent.wire()) {
                                actions.send(target.get(), &format!("restore|{wire}"));
                            }
                        }
                    },
                )
                .expect("validated Archive search");
                let age = age.clone();
                let state = self.clone();
                self.watch(item, rendered, move |grant| {
                    grant.render(&mut search, age.as_ref(), mac, state.searching.get())
                });
            }
        }
    }

    fn watch(
        self: &Rc<Self>,
        item: Signal<Rc<Grant>>,
        rendered: Rc<Cell<u64>>,
        mut apply: impl FnMut(&Grant) -> bool + 'static,
    ) {
        let state = self.clone();
        effect(move || {
            let g = item.get();
            untrack(|| {
                if state.active(g.root).is_none()
                    || rendered.get() == g.root
                    || (g.lifetime != 0 && state.generation.get() != g.generation)
                {
                    return;
                }
                let initial = state.initial.take();
                if initial.is_some_and(|first| first.root != g.root && !apply(&first)) || !apply(&g)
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
