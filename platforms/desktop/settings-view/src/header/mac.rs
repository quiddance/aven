//! One explicitly requested Mac editor. AppKit owns its child panel and navigation.
use super::{popup, Gate, Results};
use eidos::{batch, signal, style, Align, SearchSuggestionEvent, SearchSuggestions, Signal, Ui};
use std::rc::Rc;

pub enum MacEvent {
    /// Deliver committed text directly to the local owner. Never log or serialize it.
    Edit(String),
    Escape,
    OpenChanged(bool),
}

#[derive(Clone, Copy, PartialEq)]
enum Phase {
    Ready,
    Open(u64),
    Retired,
}

#[derive(Clone)]
struct Editor {
    phase: Signal<Phase>,
    popup: Signal<SearchSuggestions>,
    back: Signal<Vec<u64>>,
    gate: Gate,
    observe: Rc<dyn Fn(u64, MacEvent)>,
}

impl Editor {
    fn revoke(&self) {
        self.gate.active.set(None);
        self.popup.set(SearchSuggestions::default());
        self.back.set(Vec::new());
    }

    fn edit(&self, text: String) {
        if let Phase::Open(revision) = self.phase.get() {
            self.revoke();
            (self.observe)(revision, MacEvent::Edit(text));
        }
    }

    fn submit(&self, key: Option<&str>) {
        if let Phase::Open(revision) = self.phase.get() {
            self.gate.submit(revision, &self.popup, key);
        }
    }

    fn event(&self, event: SearchSuggestionEvent) {
        let Phase::Open(revision) = self.phase.get() else {
            return;
        };
        match event {
            SearchSuggestionEvent::Chosen(_) => {}
            SearchSuggestionEvent::Submitted(key) => self.submit(Some(&key)),
            SearchSuggestionEvent::OpenChanged(open) => {
                if !self.popup.with(|p| p.open) {
                    return;
                }
                if !open {
                    self.popup.set(SearchSuggestions::default());
                }
                (self.observe)(revision, MacEvent::OpenChanged(open));
            }
            SearchSuggestionEvent::Escape => {
                self.phase.set(Phase::Retired);
                self.revoke();
                (self.observe)(revision, MacEvent::Escape);
            }
        }
    }

    fn build(&self, ui: &mut Ui) {
        ui.row(style! {align:Align::Center,height:36,gap:8}, |ui| {
            let read = self.back.clone();
            let actions = self.gate.clone();
            ui.for_each_keyed(
                move || read.get(),
                |revision| *revision,
                move |ui, item| {
                    let revision = item.get();
                    let click = actions.clone();
                    ui.button("Back", move || {
                        click.send(revision, "back");
                    });
                },
            );
            let field = ui.search_field("Find a setting", signal(String::new()));
            field.automation_id("SettingsSearch");
            field.style(|| style! {grow:1,min_width:0});
            let edits = self.clone();
            field.on_committed_edit(move |text| edits.edit(text));
            let read = self.popup.clone();
            let handle = self.clone();
            field.search_suggestions(move || read.get(), move |event| handle.event(event));
            let submit = self.clone();
            field.on_submit(move || submit.submit(None));
            field.request_focus();
        });
    }
}

/// The first valid owner frame opens the editor. Use a fresh mount and session on reopen.
pub struct MacSearch {
    results: Results,
    editor: Editor,
}

impl MacSearch {
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        emit: impl Fn(&[u8]) + 'static,
        observe: impl Fn(u64, MacEvent) + 'static,
    ) -> Option<Self> {
        let phase = signal(Phase::Ready);
        let close = phase.clone();
        let results = Results::new(window, session, move |action| {
            close.set(Phase::Retired);
            emit(action);
        })?;
        let editor = Editor {
            phase: phase.clone(),
            popup: signal(SearchSuggestions::default()),
            back: signal(Vec::new()),
            gate: results.gate.clone(),
            observe: Rc::new(observe),
        };
        let build = editor.clone();
        ui.show_when(
            move || matches!(phase.get(), Phase::Open(_)),
            move |ui| build.build(ui),
        );
        Some(Self { results, editor })
    }

    /// A rejected frame ends this opening. A blank result keeps the editor.
    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        batch(|| {
            if self.editor.phase.get() == Phase::Retired {
                return false;
            }
            if !self.results.apply(revision, bytes) {
                self.dismiss();
                return false;
            }
            self.editor
                .popup
                .set(popup(revision, self.results.suggestions.as_deref()));
            self.editor.back.set(if self.results.back {
                vec![revision]
            } else {
                vec![]
            });
            self.editor.phase.set(Phase::Open(revision));
            true
        })
    }

    pub fn dismiss(&mut self) {
        batch(|| {
            self.editor.phase.set(Phase::Retired);
            self.editor.revoke();
        });
    }
}

impl Drop for MacSearch {
    fn drop(&mut self) {
        self.dismiss();
    }
}
