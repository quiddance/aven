//! Shared Library layout. Section lifetimes belong to the selected destination.
//! The outer browser owns opening, dismissal, transition and width.
use crate::{LibraryRail, RailAction, RailFrame, RailSection};
use eidos::{batch, signal, style, Align, Layout, Signal, Ui};

use std::rc::Rc;

type SectionBody = dyn Fn(&mut Ui, RailSection);

pub struct LibraryDrawer {
    _body: Rc<SectionBody>,
    rail: LibraryRail,
    section: Signal<Option<(RailSection, u64)>>,
}

impl LibraryDrawer {
    /// Mount once for an opening. Make the content reactive or register
    /// its teardown with on_cleanup. Revisions within a section keep its controls.
    pub fn mount(
        ui: &mut Ui,
        opening: &str,
        emit: impl Fn(u64, RailAction) + 'static,
        body: impl Fn(&mut Ui, RailSection) + 'static,
    ) -> Option<Self> {
        let owner: Rc<SectionBody> = Rc::new(body);
        let body = Rc::downgrade(&owner);
        let section = signal(None::<(RailSection, u64)>);
        let visible = section.clone();
        let current = section.clone();
        let mut rail = None;
        ui.row(
            style! {grow:1, shrink:1, min_height:0, min_width:0, align:Align::Stretch},
            |ui| {
                rail = LibraryRail::mount(ui, opening, emit);
                if rail.is_some() {
                    ui.for_each_keyed_layout(
                        Layout::Column,
                        style! {grow:1, shrink:1, min_width:0, min_height:0, align:Align::Stretch},
                        move || current.get().into_iter().collect(),
                        |destination| *destination,
                        move |ui, destination| {
                            ui.style(
                                || style! {grow:1, shrink:1, min_height:0, min_width:0, align:Align::Stretch},
                            );
                            if let Some(render) = body.upgrade() {
                                render(ui, destination.get().0);
                            }
                        },
                    );
                }
            },
        )
        .visible(move || visible.with(Option::is_some));
        Some(Self {
            _body: owner,
            rail: rail?,
            section,
        })
    }

    pub fn update(&mut self, frame: RailFrame<'_>) -> bool {
        eidos::untrack(|| {
            batch(|| {
                let revision = frame.revision;
                let valid = self.rail.update(frame);
                // A departure and return in one batch still starts a fresh body.
                let selected = self.rail.selected();
                if self.section.get().map(|(s, _)| s) != selected {
                    self.section.set(selected.map(|s| (s, revision)));
                }
                valid
            })
        })
    }

    pub fn dismiss(&self) -> bool {
        self.rail.dismiss()
    }

    pub fn retire(&mut self) {
        batch(|| {
            self.rail.retire();
            self.section.set(None);
        });
    }
}

impl Drop for LibraryDrawer {
    fn drop(&mut self) {
        self.retire();
    }
}
