use super::{Action, CommandView};
use eidos::{batch, signal, Signal, SubmitModifiers, Ui};
use std::{
    cell::{Cell, RefCell},
    rc::Rc,
};

/// Synchronous local input only. Never log, queue or persist editor text.
pub enum EditorInput {
    Edit(String),
    Submit(SubmitModifiers),
    Select(Action),
}

pub struct EditorEvent {
    pub session: Rc<str>,
    pub revision: u64,
    pub generation: u64,
    pub input: EditorInput,
}

struct Opening {
    view: RefCell<CommandView>,
    visible: Signal<bool>,
    revision: Cell<Option<u64>>,
    retired: Cell<bool>,
    seed: RefCell<String>,
    generation: Cell<u64>,
    emit: Rc<dyn Fn(EditorEvent)>,
}

impl Opening {
    fn send(&self, input: EditorInput) {
        let Some(revision) = self.revision.get() else {
            return;
        };
        if matches!(input, EditorInput::Edit(_)) {
            let Some(next) = self.generation.get().checked_add(1) else {
                self.close();
                return;
            };
            self.generation.set(next);
        } else if self.view.borrow().current.get() != Some(revision) {
            return;
        }
        // Do not hold a model borrow across the owner callback.
        let session = {
            let view = self.view.borrow();
            view.clear();
            view.session.clone()
        };
        (self.emit)(EditorEvent {
            session,
            revision,
            generation: self.generation.get(),
            input,
        });
    }

    fn close(&self) {
        self.retired.set(true);
        self.seed.take();
        self.revision.set(None);
        self.view.borrow().clear();
        self.visible.set(false);
    }
}

/// Opt-in plain command editor. Use a fresh session and mount for every opening.
pub struct CommandEditor(Rc<Opening>);

impl CommandEditor {
    pub fn mount(
        ui: &mut Ui,
        session: &str,
        label: &str,
        initial: String,
        emit: impl Fn(EditorEvent) + 'static,
    ) -> Option<Self> {
        if label.trim().is_empty() || label.contains('\0') || initial.contains('\0') {
            return None;
        }
        let state = Rc::new(Opening {
            view: RefCell::new(CommandView::prepare(session)?),
            visible: signal(false),
            revision: Cell::new(None),
            retired: Cell::new(false),
            seed: RefCell::new(initial),
            generation: Cell::new(0),
            emit: Rc::new(emit),
        });
        let visible = state.visible.clone();
        let mount = Rc::downgrade(&state);
        let label = label.to_owned();

        ui.show_when(
            move || visible.get(),
            move |ui| {
                let Some(mount) = mount.upgrade() else {
                    return;
                };
                let field = ui.input(label.clone(), signal(mount.seed.take()));
                field.automation_id("CommandBarInput");
                field.plain_input(0, 0);
                let edits = mount.clone();
                field.on_committed_edit(move |text| edits.send(EditorInput::Edit(text)));
                let submissions = mount.clone();
                field.on_submit_with_modifiers(move |mods| {
                    submissions.send(EditorInput::Submit(mods))
                });
                let selection = mount.clone();
                mount.view.borrow().attach(ui, move |intent| {
                    selection.send(EditorInput::Select(intent.action))
                });
                field.request_focus();
            },
        );
        Some(Self(state))
    }

    /// Generation zero identifies the initial query. Only apply results for the
    /// latest committed edit. A missing or rejected current frame ends this opening.
    pub fn apply(&mut self, generation: u64, revision: u64, bytes: Option<&[u8]>) -> bool {
        let state = &self.0;
        if state.retired.get() {
            return false;
        }
        if bytes.is_some() && generation < state.generation.get() {
            return false;
        }
        batch(|| {
            if generation != state.generation.get()
                || !state.view.borrow_mut().apply(revision, bytes)
            {
                state.close();
                return false;
            }
            state.revision.set(Some(revision));
            state.visible.set(true);
            true
        })
    }
    pub fn retire(&mut self) {
        self.0.close();
    }
}

impl Drop for CommandEditor {
    fn drop(&mut self) {
        self.retire();
    }
}
