//! WinUI owns editing, focus and popup navigation. Swift owns all filtering.
use super::{Gate, Suggestions, WindowsHeader};
use eidos::{signal, style, Align, Choice, Signal, Ui, WindowsSuggestionEvent, WindowsSuggestions};
use std::cell::Cell;
use std::rc::Rc;

#[derive(Clone)]
pub(super) struct Search {
    query: Signal<String>,
    enabled: Signal<bool>,
    // Only apply a delayed owner clear if the editor still corresponds to that revision.
    displayed: Rc<Cell<Option<u64>>>,
    results: Signal<WindowsSuggestions>,
    gate: Gate,
}

impl Search {
    pub(super) fn retire(&self) {
        self.displayed.set(None);
        self.enabled.set(false);
        self.results.set(WindowsSuggestions::default());
        self.query.set(String::new());
    }

    pub(super) fn present(&self, revision: u64, shown: Option<&Suggestions>) {
        self.displayed.set(Some(revision));
        self.enabled.set(true);
        self.results
            .set(shown.map_or_else(WindowsSuggestions::default, |list| {
                WindowsSuggestions {
                    items: list
                        .rows
                        .iter()
                        .enumerate()
                        .map(|(index, label)| Choice {
                            key: format!("{revision}:{index}"),
                            label: label.clone(),
                        })
                        .collect(),
                    empty_label: list.empty.clone(),
                    open: true,
                }
            }));
    }

    fn live(&self) -> Option<u64> {
        self.gate
            .active
            .get()
            .filter(|revision| self.displayed.get() == Some(*revision))
    }

    fn popup(&self) -> WindowsSuggestions {
        if self.live().is_some() {
            self.results.get()
        } else {
            WindowsSuggestions::default()
        }
    }

    fn submit(&self, key: Option<&str>) {
        let Some(revision) = self.live() else { return };
        let action = self.results.with(|results| {
            if !results.open || results.items.is_empty() {
                return None;
            }
            match key {
                None => Some("enter".to_owned()),
                Some(key) => results
                    .items
                    .iter()
                    .position(|item| item.key == key)
                    .map(|index| format!("pick:{index}")),
            }
        });
        if let Some(action) = action {
            self.gate.send(revision, &action);
        }
    }

    fn event(&self, event: WindowsSuggestionEvent, visibility: &impl Fn(u64, bool)) {
        match event {
            WindowsSuggestionEvent::Chosen(_) => {}
            WindowsSuggestionEvent::Submitted(key) => self.submit(Some(&key)),
            WindowsSuggestionEvent::OpenChanged(open) => {
                let Some(revision) = self.live() else { return };
                // Ignore programmatic closure of an already empty list.
                if !self.results.with(|r| r.open) {
                    return;
                }
                if !open {
                    self.gate.active.set(None);
                    self.results.set(WindowsSuggestions::default());
                }
                visibility(revision, open);
            }
        }
    }

    fn bind(
        &self,
        ui: &mut Ui,
        edit: impl Fn(&str) + 'static,
        visibility: impl Fn(u64, bool) + 'static,
    ) {
        let field = ui.search_field("Find a setting", self.query.clone());
        field.automation_id("SettingsSearch");
        field.windows_query_icon(super::ICON_FONT, '\u{F132}', 15.);
        field.windows_max_suggestion_list_height(320.);
        let enabled = self.enabled.clone();
        field.style(move || style! {grow:1,min_width:0,max_width:448,enabled:enabled.get()});
        let edits = self.clone();
        field.on_committed_edit(move |text| {
            if !edits.enabled.get() {
                return;
            }
            edits.displayed.set(None);
            edits.gate.active.set(None);
            edit(&text);
        });
        let read = self.clone();
        let handle = self.clone();
        field.windows_suggestions(
            move || read.popup(),
            move |event| handle.event(event, &visibility),
        );
        let submit = self.clone();
        field.on_submit(move || submit.submit(None));
    }
}

impl WindowsHeader {
    /// Windows only. Pass committed edits directly to the owner on this thread.
    /// Visibility reports native observations, never an inferred Escape action.
    pub fn mount_with_search(
        ui: &mut Ui,
        window: &str,
        session: &str,
        available: impl Fn(&str) -> bool,
        emit: impl Fn(&[u8]) + 'static,
        edit: impl Fn(&str) + 'static,
        visibility: impl Fn(u64, bool) + 'static,
    ) -> Option<Self> {
        if !available("magnifyingglass") {
            return None;
        }
        let mut result = None;
        ui.row(style! {align:Align::Center,height:48,gap:10}, |ui| {
            let Some(mut header) = Self::mount(ui, window, session, available, emit) else {
                return;
            };
            let search = Search {
                query: signal(String::new()),
                enabled: signal(false),
                displayed: Rc::new(Cell::new(None)),
                results: signal(WindowsSuggestions::default()),
                gate: header.results.gate.clone(),
            };
            search.bind(ui, edit, visibility);
            header.search = Some(search);
            result = Some(header);
        });
        result
    }

    /// Apply the owner's clear effect before delivering its next frame.
    pub fn clear_query(&self, revision: u64) -> bool {
        let Some(search) = &self.search else {
            return false;
        };
        if search.displayed.get() != Some(revision) {
            return false;
        }
        search.displayed.set(None);
        self.results.gate.active.set(None);
        search.query.set(String::new());
        true
    }
}

#[cfg(test)]
mod tests;
