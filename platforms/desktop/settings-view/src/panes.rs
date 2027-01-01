//! Shared Settings composition. The owner supplies navigation and one section
//! together, with independent revision counters for each presentation.
use crate::{
    general::{GeneralPane, OptionalGroups, Sessions},
    links::LinksSettings,
    SettingsView,
};
use aven_desktop_identity::Id;
use eidos::{batch, signal, style, Align, Signal, Ui};
use std::rc::Rc;

pub enum Pane<'a> {
    General {
        revision: u64,
        groups: [&'a [u8]; 3],
        extra: OptionalGroups<'a>,
    },
    Links {
        revision: u64,
        frame: &'a [u8],
    },
}

pub struct SettingsPanes {
    sidebar: SettingsView,
    general: GeneralPane,
    links: LinksSettings,
    visible: Signal<Option<u8>>,
}

impl SettingsPanes {
    /// Mount once for a regular Settings window. Keep the original session
    /// identities until dismissal, then drop this composition and its UI.
    pub fn mount(
        ui: &mut Ui,
        window: &Id,
        navigation: &Id,
        general: Sessions,
        links: &Id,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        if navigation == links || general.contains(navigation) || general.contains(links) {
            return None;
        }
        let emit = Rc::new(emit);
        let nav = emit.clone();
        let prefs = emit.clone();
        let visible = signal(None);
        let first = visible.clone();
        let second = visible.clone();
        let mut sidebar = None;
        let mut pane = None;
        let mut preview = None;
        ui.row(
            style! {grow:1,shrink:1,min_height:0,align:Align::Stretch},
            |ui| {
                ui.scroll(style! {width:216,shrink:0}, |ui| {
                    sidebar = SettingsView::mount(
                        ui,
                        window.as_str(),
                        navigation.as_str(),
                        move |intent| nav(&intent.wire()),
                    );
                });
                ui.column(style! {grow:1,shrink:1,min_width:0,min_height:0}, |ui| {
                    pane = Some(GeneralPane::mount(
                        ui,
                        window,
                        general,
                        |_| {},
                        move |e| prefs(e),
                    ));
                })
                .visible(move || first.get() == Some(1));
                ui.scroll(style! {grow:1,shrink:1,min_width:0,min_height:0}, |ui| {
                    preview =
                        LinksSettings::mount(ui, window.as_str(), links.as_str(), move |e| emit(e));
                })
                .visible(move || second.get() == Some(6));
            },
        );
        Some(Self {
            sidebar: sidebar?,
            general: pane?,
            links: preview?,
            visible,
        })
    }

    /// An invalid, stale, disabled or mismatched presentation must not leave a
    /// previous section interactive. A fresh presentation can recover.
    pub fn present(&mut self, revision: u64, navigation: &[u8], pane: Pane<'_>) -> bool {
        batch(|| {
            if !self.sidebar.apply(revision, Some(navigation)) {
                self.hide();
                return false;
            }
            let selected = self.sidebar.current_section;
            let valid = match (selected, pane) {
                (
                    Some(1),
                    Pane::General {
                        revision,
                        groups,
                        extra,
                    },
                ) => {
                    self.links.apply(0, None);
                    self.general.publish(revision, groups, extra)
                }
                (Some(6), Pane::Links { revision, frame }) => {
                    self.general.clear(0);
                    self.links.apply(revision, Some(frame))
                }
                _ => false,
            };
            if valid {
                self.visible.set(selected);
            } else {
                // Navigation is part of the same delivery as the section.
                self.clear(revision);
            }
            valid
        })
    }

    fn hide(&mut self) {
        // Zero clears without advancing a section's independent high water mark.
        self.general.clear(0);
        self.links.apply(0, None);
        self.visible.set(None);
    }

    pub fn clear(&mut self, revision: u64) {
        batch(|| {
            self.sidebar.apply(revision, None);
            self.hide();
        });
    }
}
