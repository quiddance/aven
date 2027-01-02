use super::{Action, CommandView, Split};
use eidos::{batch, signal, style, Signal, SubmitModifiers, Ui};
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

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum EditorPlatform {
    Mac,
    Windows,
}

impl EditorPlatform {
    pub(super) fn native() -> Self {
        if cfg!(windows) {
            Self::Windows
        } else {
            Self::Mac
        }
    }
}

/// A synchronous plain Tab request. The owner supplies external focus, completion
/// and scope checks. No editor text is included.
pub struct TabRequest {
    pub session: Rc<str>,
    pub revision: u64,
    pub generation: u64,
}

struct Keys {
    platform: EditorPlatform,
    admit: Rc<dyn Fn(TabRequest) -> bool>,
}

struct Opening {
    keys: Option<Keys>,
    view: RefCell<CommandView>,
    visible: Signal<bool>,
    revision: Cell<Option<u64>>,
    retired: Cell<bool>,
    label: String,
    attached: Cell<bool>,
    seed: RefCell<String>,
    generation: Cell<u64>,
    emit: Rc<dyn Fn(EditorEvent)>,
}

impl Opening {
    fn field(self: &Rc<Self>, ui: &mut Ui, label: String) {
        let field = ui.input(label, signal(self.seed.take()));
        field.style(|| style! {grow:1,shrink:1,min_width:0});
        field.automation_id("CommandBarInput");
        field.plain_input(0, 0);
        let edits = self.clone();
        field.on_committed_edit(move |text| edits.send(EditorInput::Edit(text)));
        let submissions = self.clone();
        let submit = move |mods| submissions.send(EditorInput::Submit(mods));
        if let Some(keys) = &self.keys {
            let tabs = self.clone();
            let admit = keys.admit.clone();
            field.on_plain_tab(move || tabs.tab(admit.as_ref()));
        }
        if self
            .keys
            .as_ref()
            .is_some_and(|keys| keys.platform == EditorPlatform::Windows)
        {
            field.on_submit_once_with_modifiers(submit);
        } else {
            field.on_submit_with_modifiers(submit);
        }
        field.request_focus();
    }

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

    fn tab(&self, admit: &dyn Fn(TabRequest) -> bool) -> bool {
        let Some(revision) = self.revision.get() else {
            return false;
        };
        let generation = self.generation.get();
        let current = || {
            self.view.borrow().current.get() == Some(revision)
                && self.generation.get() == generation
        };
        if !current() {
            return false;
        }
        let session = self.view.borrow().session.clone();
        // Admission may synchronously replace or retire this presentation.
        if !admit(TabRequest {
            session,
            revision,
            generation,
        }) || !current()
        {
            return false;
        }
        self.view.borrow().clear();
        true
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
        let editor = Self::prepare(session, label, initial, emit, None)?;
        editor.attach(ui);
        Some(editor)
    }

    /// The owner must decline when native completion or another command owns Tab.
    pub fn mount_with_keys(
        ui: &mut Ui,
        session: &str,
        label: &str,
        initial: String,
        platform: EditorPlatform,
        emit: impl Fn(EditorEvent) + 'static,
        admit: impl Fn(TabRequest) -> bool + 'static,
    ) -> Option<Self> {
        let editor = Self::prepare_with_keys(session, label, initial, platform, emit, admit)?;
        editor.attach(ui);
        Some(editor)
    }

    /// Prepare before the host publishes the keyed opening. Attach exactly once.
    pub fn prepare_with_keys(
        session: &str,
        label: &str,
        initial: String,
        platform: EditorPlatform,
        emit: impl Fn(EditorEvent) + 'static,
        admit: impl Fn(TabRequest) -> bool + 'static,
    ) -> Option<Self> {
        Self::prepare(
            session,
            label,
            initial,
            emit,
            Some(Keys {
                platform,
                admit: Rc::new(admit),
            }),
        )
    }

    fn prepare(
        session: &str,
        label: &str,
        initial: String,
        emit: impl Fn(EditorEvent) + 'static,
        keys: Option<Keys>,
    ) -> Option<Self> {
        if label.trim().is_empty() || label.contains('\0') || initial.contains('\0') {
            return None;
        }
        let platform = keys
            .as_ref()
            .map_or_else(EditorPlatform::native, |keys| keys.platform);
        let state = Rc::new(Opening {
            keys,
            view: RefCell::new(CommandView::prepare_for(session, platform)?),
            visible: signal(false),
            revision: Cell::new(None),
            retired: Cell::new(false),
            label: label.to_owned(),
            attached: Cell::new(false),
            seed: RefCell::new(initial),
            generation: Cell::new(0),
            emit: Rc::new(emit),
        });
        Some(Self(state))
    }

    pub fn generation(&self) -> Option<u64> {
        (!self.0.retired.get()).then(|| self.0.generation.get())
    }

    pub fn attach(&self, ui: &mut Ui) {
        let state = &self.0;
        if state.retired.get() || state.attached.replace(true) {
            return;
        }
        let visible = state.visible.clone();
        let mount = Rc::downgrade(state);
        let label = state.label.clone();

        ui.show_when(
            move || visible.get(),
            move |ui| {
                let Some(mount) = mount.upgrade() else {
                    return;
                };
                let view = mount.view.borrow();
                let split = view.split.clone();
                let mac = view.platform == EditorPlatform::Mac;
                drop(view);
                ui.row(style! {align:eidos::Align::Center}, |ui| {
                    mount.field(ui, label.clone());
                    ui.show_when(
                        move || split.get() == Some(Split::Ready),
                        move |ui| {
                            let (text, size, name) = if mac {
                                ("⌥↩ Add to Split", 11., "Option Return: Add to Split View")
                            } else {
                                (
                                    "Alt+Enter  Add to Split",
                                    12.,
                                    "Alt Enter: Add to Split View",
                                )
                            };
                            let hint = ui.text(move || text.into());
                            hint.style(
                                move || style! {font_size:size,secondary_text:true,shrink:0},
                            );
                            hint.text_accessible_label(move || name.into());
                        },
                    );
                });
                let selection = mount.clone();
                mount.view.borrow().attach(ui, move |intent| {
                    selection.send(EditorInput::Select(intent.action))
                });
            },
        );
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
