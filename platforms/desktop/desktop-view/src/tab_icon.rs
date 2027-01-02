//! Window handoff only. The shared form owns icon decoding, retry and save tickets.
use crate::host::object;
use aven_settings_view::profile_editor::ProfileEditor;
use aven_sidebar_ui::Id;
use aven_sidebar_view::{footer::Platform, heading::Heading};
use eidos::{signal, Align, Layout, Signal, Ui};
use serde::Deserialize;
use serde_json::{value::RawValue, Value};
use std::{
    cell::{Cell, RefCell},
    rc::Rc,
};

type Validate = dyn Fn(u64, &str, u64, i32, &str) -> Option<u64>;
type Emit = Rc<dyn Fn(&[u8])>;
type Attach = Box<dyn FnOnce(&mut Ui)>;

#[derive(Clone)]
pub(super) struct Callbacks {
    pub normalize: Rc<dyn Fn(&str) -> String>,
    pub validate: Rc<Validate>,
}

#[derive(Clone)]
struct Opening {
    root: u64,
    attach: Rc<RefCell<Option<Attach>>>,
}

impl PartialEq for Opening {
    fn eq(&self, other: &Self) -> bool {
        self.root == other.root
    }
}

struct Grant {
    menu: String,
    tab: String,
    heading: Heading,
    rows: Value,
    reserved: Vec<String>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Handoff<'a> {
    menu: Id,
    tab: Id,
    #[serde(borrow)]
    editor: &'a RawValue,
}

#[derive(Deserialize)]
struct Route {
    session: Id,
    revision: u64,
    style: String,
}

pub(super) struct Slot {
    callbacks: Callbacks,
    emit: Emit,
    pending: Cell<bool>,
    root: Rc<Cell<u64>>,
    grant: RefCell<Option<Grant>>,
    editor: RefCell<Option<ProfileEditor>>,
    last_session: RefCell<Option<String>>,
    opening: Signal<Option<Opening>>,
}

impl Slot {
    pub fn new(callbacks: Callbacks, emit: crate::HostOutput) -> Self {
        Self {
            callbacks,
            emit: emit.into(),
            pending: Cell::new(false),
            root: Rc::new(Cell::new(0)),
            grant: RefCell::default(),
            editor: RefCell::default(),
            last_session: RefCell::default(),
            opening: signal(None),
        }
    }

    pub fn mount(&self, ui: &mut Ui) {
        let pages = self.opening.clone();
        let mut area = crate::page::page_area();
        area.align_self = Some(Align::Center);
        area.justify_self = Some(Align::Center);
        // Only size a mounted editor. A hidden parent would suppress the
        // field's first focus request during the same snapshot.
        ui.for_each_keyed_layout(
            Layout::Column,
            area,
            move || pages.get().into_iter().collect(),
            |opening| opening.root,
            move |ui, item| {
                if let Some(attach) = item.get().attach.take() {
                    ui.column(eidos::style! {width:350,height:540}, attach);
                }
            },
        );
    }

    pub fn retire(&self) {
        self.pending.set(false);
        self.grant.take();
        self.editor.take();
        self.opening.set(None);
    }

    pub fn sent(&self, kind: &str, payload: &str) {
        if (kind == "tabMenu" && payload.ends_with("|icon"))
            || (kind == "tabIcon" && payload.contains("|save|"))
        {
            self.pending.set(true);
        } else {
            self.retire();
        }
    }

    pub fn menu(&self, heading: &Heading, rows: &[u8], raw: &RawValue) -> Option<()> {
        // SidebarView admits the complete menu. Keep only the handoff evidence.
        let menu: Value = object(raw.get().as_bytes())?;
        if menu["editing"]["icon"] == true && menu["editing"]["style"] == style(heading) {
            let reserved = [
                &menu["window"],
                &menu["space"],
                &menu["presentation"],
                &menu["tab"],
                &menu["session"],
                &menu["moveTo"]["session"],
                &menu["websiteProfile"]["session"],
            ]
            .into_iter()
            .filter_map(|v| v.as_str().map(str::to_owned))
            .collect();
            self.grant.replace(Some(Grant {
                menu: menu["session"].as_str()?.to_owned(),
                tab: menu["tab"].as_str()?.to_owned(),
                heading: heading.clone(),
                rows: object(rows)?,
                reserved,
            }));
        }
        Some(())
    }

    pub fn apply(&self, root: u64, heading: &Heading, rows: &[u8], raw: &RawValue) -> Option<()> {
        let handoff: Handoff<'_> = object(raw.get().as_bytes())?;
        let bytes = handoff.editor.get().as_bytes();
        let grant = self.grant.borrow();
        let grant = grant.as_ref()?;
        if !self.pending.replace(false)
            || bytes.len() > 64 * 1024
            || handoff.menu.as_str() != grant.menu
            || handoff.tab.as_str() != grant.tab
            || heading != &grant.heading
            || object::<Value>(rows)? != grant.rows
        {
            return None;
        }
        let route: Route = object(bytes)?;
        let session = route.session.as_str();
        if route.style != style(heading) || grant.reserved.iter().any(|id| id == session) {
            return None;
        }
        self.root.set(root);
        let mut editor = self.editor.borrow_mut();
        if editor.is_none() {
            if self.last_session.borrow().as_deref() == Some(session) {
                return None;
            }
            self.last_session.replace(Some(session.to_owned()));
            let validate = self.callbacks.validate.clone();
            let normalize = self.callbacks.normalize.clone();
            let emit = self.emit.clone();
            let latest = self.root.clone();
            let id = session.to_owned();
            let (form, attach) = ProfileEditor::prepare_tab_icon(
                session,
                move |raw| normalize(raw),
                move |revision, preset, text| validate(latest.get(), &id, revision, preset, text),
                move |bytes| emit(bytes),
            )?;
            *editor = Some(form);
            self.opening.set(Some(Opening {
                root,
                attach: Rc::new(RefCell::new(Some(Box::new(attach)))),
            }));
        }
        editor
            .as_mut()?
            .apply(route.revision, Some(bytes))
            .then_some(())
    }
}

fn style(heading: &Heading) -> &'static str {
    match heading.platform {
        Platform::Mac => "mac",
        Platform::Windows => "windows",
    }
}
