//! Inline editing for one authorized regular tab. The owner alone decides
//! trimming, persistence, retry and disposition of the surrounding sidebar.
use super::{tab_menu, Id, Item, Row, Snapshot};
use aven_menu_view::{valid_text, Object};
use eidos::{effect, signal, style, Memo, Signal, SubmitModifiers, Ui};
use serde::Deserialize;
use std::{
    cell::{Cell, RefCell},
    rc::{Rc, Weak},
};

pub enum RenameExit {
    Blur,
    Cancel,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    window: Id,
    space: Id,
    presentation: Id,
    session: Id,
    tab: Id,
    revision: u64,
    style: String,
    title: String,
    draft: String,
    failed: bool,
}

type Edit = Box<dyn Fn(&str, u64, &str) -> bool>;

pub(super) struct Binding {
    rows: Signal<Vec<Item>>,
    last: RefCell<Option<String>>,
    serial: Cell<u64>,
    edit: Edit,
    emit: tab_menu::Emit,
}

impl Binding {
    pub fn new(
        rows: Signal<Vec<Item>>,
        edit: impl Fn(&str, u64, &str) -> bool + 'static,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Rc<Self> {
        Rc::new(Self {
            rows,
            last: RefCell::new(None),
            serial: Cell::new(0),
            edit: Box::new(edit),
            emit: Box::new(emit),
        })
    }

    // Consult published rows even when the retained native callbacks have
    // not been disposed yet (e.g. replacement inside an outer batch).
    fn current(&self) -> Option<Editor> {
        self.rows.with(|rows| {
            rows.iter()
                .find_map(|row| row.controls.first()?.editor.clone())
        })
    }

    pub fn grant(
        self: &Rc<Self>,
        snapshot: &Snapshot,
        presentation: &str,
        bytes: &[u8],
        menus: &tab_menu::Binding,
    ) -> Option<(usize, Editor)> {
        if bytes.len() > 64 * 1024 {
            return None;
        }
        let Object(frame): Object<Frame> = serde_json::from_slice(bytes).ok()?;
        let scope = [&frame.window, &frame.space, &frame.presentation, &frame.tab];
        if frame.version != 1
            || frame.window != snapshot.window
            || frame.space != snapshot.space
            || frame.presentation.as_str() != presentation
            || scope.contains(&&frame.session)
            || menus.used(&frame.session)
            || !matches!(frame.style.as_str(), "mac" | "windows")
            || !valid_text(&frame.title, 16384)
            || !valid_text(&frame.draft, 16384)
        {
            return None;
        }
        let index = snapshot.rows.iter().position(|row| {
            matches!(row, Row::Regular { tab } if tab.id == frame.tab && tab.title == frame.title)
        })?;
        if frame.failed {
            let editor = self.current()?;
            editor.retry(&frame).then_some((index, editor))
        } else {
            let mut last = self.last.borrow_mut();
            if frame.revision != 1
                || frame.draft != frame.title
                || last.as_deref() == Some(frame.session.as_str())
            {
                return None;
            }
            let serial = self.serial.get().checked_add(1)?;
            self.serial.set(serial);
            *last = Some(frame.session.as_str().to_owned());
            Some((
                index,
                Editor(Rc::new(State {
                    owner: Rc::downgrade(self),
                    serial,
                    text: signal(frame.draft.clone()),
                    committed: RefCell::new(frame.draft.clone()),
                    revision: signal(1),
                    phase: Cell::new(Phase::Ready),
                    field: RefCell::new(None),
                    frame,
                })),
            ))
        }
    }

    pub fn finish(&self, session: &str, revision: u64, reason: RenameExit) -> bool {
        let Some(editor) = self.current() else {
            return false;
        };
        let state = &editor.0;
        if session != state.frame.session.as_str() || revision != state.revision.get() {
            return false;
        }
        let Some(field) = state.field.borrow().clone() else {
            return false;
        };
        let action = match reason {
            RenameExit::Cancel if field.focused.get() && !field.composing.get() => "cancel",
            RenameExit::Blur if field.had_focus.get() && !field.focused.get() => {
                // A failed save can leave the field unfocused. A retry
                // needs a new focus cycle before another blur can submit.
                field.had_focus.set(false);
                if field.composing.get() {
                    "cancel"
                } else {
                    "blur"
                }
            }
            _ => return false,
        };
        editor.send(action)
    }
}

#[derive(Clone)]
struct Field {
    focused: Memo<bool>,
    composing: Memo<bool>,
    had_focus: Rc<Cell<bool>>,
}

#[derive(PartialEq, Clone, Copy)]
enum Phase {
    Ready,
    Editing,
    Submitted,
    Cancelled,
}

struct State {
    serial: u64,
    owner: Weak<Binding>,
    frame: Frame,
    text: Signal<String>,
    committed: RefCell<String>,
    revision: Signal<u64>,
    phase: Cell<Phase>,
    field: RefCell<Option<Field>>,
}

#[derive(Clone)]
pub(super) struct Editor(Rc<State>);

impl PartialEq for Editor {
    fn eq(&self, other: &Self) -> bool {
        Rc::ptr_eq(&self.0, &other.0)
    }
}

impl Editor {
    // Session strings can repeat across batched replacements. Only retries
    // of the same grant may retain its native draft and callbacks.
    pub fn key(&self) -> u64 {
        self.0.serial
    }

    pub fn matches_menu(
        &self,
        menus: &tab_menu::Binding,
        platform: super::footer::Platform,
    ) -> bool {
        let frame = &self.0.frame;
        let mac = platform == super::footer::Platform::Mac;
        (frame.style == "mac") == mac && menus.matches_target(&frame.presentation, &frame.tab, mac)
    }

    fn retry(&self, frame: &Frame) -> bool {
        let state = &self.0;
        let old = &state.frame;
        if state.phase.get() != Phase::Submitted
            || old.style != "windows"
            || frame.style != old.style
            || frame.session != old.session
            || frame.tab != old.tab
            || frame.window != old.window
            || frame.space != old.space
            || frame.presentation != old.presentation
            || frame.title != old.title
            || state.revision.get().checked_add(1) != Some(frame.revision)
            || *state.committed.borrow() != frame.draft
            || state.text.get() != frame.draft
        {
            return false;
        }
        // A Return submission can lose focus while awaiting the save.
        // That focus cycle belongs to the previous revision.
        let Some(field) = state.field.borrow().clone() else {
            return false;
        };
        field.had_focus.set(field.focused.get());
        state.phase.set(Phase::Ready);
        state.revision.set(frame.revision);
        true
    }

    fn ready(&self) -> Option<Rc<Binding>> {
        let owner = self.0.owner.upgrade()?;
        (self.0.phase.get() == Phase::Ready && owner.current().as_ref() == Some(self))
            .then_some(owner)
    }

    fn edit(&self, text: String) {
        let Some(owner) = self.ready() else { return };
        let state = &self.0;
        state.phase.set(Phase::Editing);
        let accepted = (owner.edit)(state.frame.session.as_str(), state.revision.get(), &text);
        if owner.current().as_ref() != Some(self) {
            return;
        }
        if accepted {
            state.committed.replace(text);
            state.phase.set(Phase::Ready);
        } else {
            owner.rows.set(Vec::new());
        }
    }

    fn send(&self, action: &str) -> bool {
        let Some(owner) = self.ready() else {
            return false;
        };
        let state = &self.0;
        if action == "cancel" {
            state.phase.set(Phase::Cancelled);
        } else {
            if state.text.get() != *state.committed.borrow() {
                return false;
            }
            state.phase.set(Phase::Submitted);
        }
        let request = format!(
            "1|{}|{}|{action}",
            state.frame.session.as_str(),
            state.revision.get()
        );
        (owner.emit)(request.as_bytes());
        true
    }

    pub fn mount(self, ui: &mut Ui, active: bool) {
        let state = &self.0;
        let input = ui.input(format!("Rename {}", state.frame.title), state.text.clone());
        if state.frame.style == "mac" {
            input.plain_input(0, 0);
        }
        let weight = if active { 500 } else { 400 };
        input.style(move || style! {min_width:0, font_size:13, font_weight:weight});
        let field = Field {
            focused: input.focused(),
            composing: input.is_composing(),
            had_focus: Rc::new(Cell::new(false)),
        };
        state.field.replace(Some(field.clone()));
        let focus = field.clone();
        effect(move || {
            if focus.focused.get() {
                focus.had_focus.set(true);
            }
        });
        let editor = self.clone();
        input.on_committed_edit(move |text| editor.edit(text));
        let editor = self.clone();
        input.on_submit_once_with_modifiers(move |keys| {
            if keys == SubmitModifiers::default() && field.focused.get() && !field.composing.get() {
                editor.send("submit");
            }
        });
        input.request_focus();
        if state.frame.style == "windows" {
            let revision = state.revision.clone();
            ui.show_when(
                move || revision.get() > 1,
                |ui| {
                    ui.text(|| "Could not rename this tab. Press Enter to retry.".into());
                },
            );
        }
    }
}
