//! Shared Settings composition. The owner supplies navigation and one section
//! together, with independent revision counters for each presentation.
use crate::{
    autofill::AutofillControls,
    general::{GeneralPane, OptionalGroups, Sessions},
    links::LinksSettings,
    profiles::{ProfileControls, ValidateProvider},
    protection::ProtectionControls,
    shortcuts::ShortcutControls,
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
    Protection {
        revision: u64,
        frame: &'a [u8],
    },
    Shortcuts {
        revision: u64,
        frame: &'a [u8],
    },
    Autofill {
        revision: u64,
        frame: &'a [u8],
    },
    Profiles {
        revision: u64,
        frame: &'a [u8],
    },
    Links {
        revision: u64,
        frame: &'a [u8],
    },
}

pub struct PaneSessions {
    pub navigation: Id,
    pub general: Sessions,
    pub links: Id,
    pub profiles: Id,
    pub protection: Id,
    pub autofill: Id,
    pub shortcuts: Id,
}

fn scroll_section<T>(
    ui: &mut Ui,
    visible: &Signal<Option<u8>>,
    section: u8,
    mount: impl FnOnce(&mut Ui) -> Option<T>,
) -> Option<T> {
    let visible = visible.clone();
    let mut view = None;
    ui.scroll(style! {grow:1,shrink:1,min_width:0,min_height:0}, |ui| {
        view = mount(ui)
    })
    .visible(move || visible.get() == Some(section));
    view
}

pub struct SettingsPanes {
    sidebar: SettingsView,
    general: GeneralPane,
    links: LinksSettings,
    profiles: ProfileControls,
    protection: ProtectionControls,
    autofill: AutofillControls,
    shortcuts: ShortcutControls,
    visible: Signal<Option<u8>>,
}

impl SettingsPanes {
    /// Mount once for a regular Settings window. Keep the original session
    /// identities until dismissal, then drop this composition and its UI.
    pub fn mount(
        ui: &mut Ui,
        window: &Id,
        sessions: PaneSessions,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Self::mount_inner(ui, window, sessions, None, emit)
    }

    /// Opt in to the draft form on frames that expose custom providers.
    /// The owner validates committed text and resolves the returned token.
    pub fn mount_with_provider_validation(
        ui: &mut Ui,
        window: &Id,
        sessions: PaneSessions,
        validate: impl Fn(u64, &str, &str) -> Option<(u64, bool)> + 'static,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Self::mount_inner(ui, window, sessions, Some(Rc::new(validate)), emit)
    }

    fn mount_inner(
        ui: &mut Ui,
        window: &Id,
        sessions: PaneSessions,
        validate: Option<Rc<ValidateProvider>>,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        let PaneSessions {
            navigation,
            general,
            links,
            profiles,
            protection,
            autofill,
            shortcuts,
        } = sessions;
        let ids = [
            &navigation,
            &links,
            &profiles,
            &protection,
            &autofill,
            &shortcuts,
        ];
        if ids
            .iter()
            .enumerate()
            .any(|(i, id)| general.contains(id) || ids[..i].contains(id))
        {
            return None;
        }
        let emit = Rc::new(emit);
        let nav = emit.clone();
        let prefs = emit.clone();
        let visible = signal(None);
        let show_general = visible.clone();
        let mut shortcut_controls = None;
        let mut autofill_controls = None;
        let mut protection_controls = None;
        let mut profile_controls = None;
        let mut sidebar = None;
        let mut pane = None;
        let mut link_controls = None;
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
                .visible(move || show_general.get() == Some(1));
                link_controls = scroll_section(ui, &visible, 6, |ui| {
                    let emit = emit.clone();
                    LinksSettings::mount(ui, window.as_str(), links.as_str(), move |e| emit(e))
                });
                protection_controls = scroll_section(ui, &visible, 3, |ui| {
                    let emit = emit.clone();
                    ProtectionControls::mount(ui, window.as_str(), protection.as_str(), move |e| {
                        emit(e)
                    })
                });
                profile_controls = scroll_section(ui, &visible, 4, |ui| {
                    let emit = emit.clone();
                    ProfileControls::mount_inner(
                        ui,
                        window.as_str(),
                        profiles.as_str(),
                        validate,
                        move |e| emit(e),
                    )
                });
                shortcut_controls = scroll_section(ui, &visible, 9, |ui| {
                    let emit = emit.clone();
                    ShortcutControls::mount(ui, window.as_str(), shortcuts.as_str(), move |e| {
                        emit(e)
                    })
                });
                autofill_controls = scroll_section(ui, &visible, 5, |ui| {
                    AutofillControls::mount(ui, window.as_str(), autofill.as_str(), move |e| {
                        emit(e)
                    })
                });
            },
        );
        Some(Self {
            sidebar: sidebar?,
            general: pane?,
            links: link_controls?,
            autofill: autofill_controls?,
            shortcuts: shortcut_controls?,
            profiles: profile_controls?,
            protection: protection_controls?,
            visible,
        })
    }

    /// An invalid, stale, disabled or mismatched presentation must not leave a
    /// previous section interactive. A fresh presentation can recover.
    pub fn present(&mut self, revision: u64, navigation: &[u8], pane: Pane<'_>) -> bool {
        batch(|| {
            // Revoke every prior action before publishing the selected section.
            // The batch exposes only the final layout, including on error.
            // Hold committed text only across this delivery. Revocation still
            // precedes navigation and every previous field loses its binding.
            let previous = self.profiles.take_editor();
            self.hide();
            if !self.sidebar.apply(revision, Some(navigation)) {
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
                ) => self.general.publish(revision, groups, extra),
                (Some(6), Pane::Links { revision, frame }) => {
                    self.links.apply(revision, Some(frame))
                }
                (Some(3), Pane::Protection { revision, frame }) => {
                    self.protection.apply(revision, Some(frame))
                }
                (Some(4), Pane::Profiles { revision, frame }) => {
                    self.profiles
                        .apply_with_previous(revision, Some(frame), previous)
                }
                (Some(5), Pane::Autofill { revision, frame }) => {
                    self.autofill.apply(revision, Some(frame))
                }
                (Some(9), Pane::Shortcuts { revision, frame }) => {
                    self.shortcuts.apply(revision, Some(frame))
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
        self.profiles.apply(0, None);
        self.protection.apply(0, None);
        self.autofill.apply(0, None);
        self.shortcuts.apply(0, None);
        self.visible.set(None);
    }

    pub fn clear(&mut self, revision: u64) {
        batch(|| {
            self.sidebar.apply(revision, None);
            self.hide();
        });
    }
}
