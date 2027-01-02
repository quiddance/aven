//! Empty results for an admitted Library page. Absence withdraws the message.
use super::RailLayout;
use eidos::{style, Align, Ui};

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum EmptyReason {
    NoItems,
    NoMatches,
}

#[derive(Clone, Copy)]
pub enum LibraryMessage {
    Downloads,
    ArchivedTabs,
}

impl LibraryMessage {
    pub const fn mac_icon(self) -> &'static str {
        match self {
            Self::Downloads => "arrow.down.circle",
            Self::ArchivedTabs => "archivebox",
        }
    }

    fn copy(self, mac: bool, reason: EmptyReason) -> (&'static str, &'static str) {
        match (self, reason) {
            (Self::Downloads, EmptyReason::NoItems) => (
                "No Downloads Yet",
                "Your downloaded files will appear here.",
            ),
            (Self::Downloads, EmptyReason::NoMatches) => {
                ("No Matches", "Try another name, source, or filter.")
            }
            (Self::ArchivedTabs, _) if mac => (
                "No Archived Tabs",
                "Closed tabs appear here. Click one to restore it.",
            ),
            (Self::ArchivedTabs, EmptyReason::NoItems) => (
                "No Archived Tabs",
                "Closed tabs appear here. Select one to restore it.",
            ),
            (Self::ArchivedTabs, EmptyReason::NoMatches) => ("No Matches", "Try another search."),
        }
    }

    pub fn mount(
        self,
        ui: &mut Ui,
        layout: RailLayout,
        reason: impl Fn() -> Option<EmptyReason> + Clone + 'static,
    ) {
        let mac = layout != RailLayout::Windows;
        let visible = reason.clone();
        ui.show_when(
            move || visible().is_some(),
            move |ui| {
                let colors = super::windows_colors(ui);
                ui.column(style! {height:80}, |_| {});
                ui.column(style! {align:Align::Center,gap:8}, |ui| {
                    #[cfg(target_vendor = "apple")]
                    if mac {
                        ui.required_template_icon(self.mac_icon(), "").style(|| {
                            style! {
                                width:48,height:48,font_size:48,font_weight:700,secondary_text:true
                            }
                        });
                    }
                    if !mac {
                        let icon = colors.clone();
                        ui.decorative_text(move || match self {
                            Self::Downloads => "\u{F009}".into(),
                            Self::ArchivedTabs => "\u{E7B8}".into(),
                        })
                        .style(move || icon.get().muted(super::icon_slot::catalog_style(30.)));
                    }
                    let title = reason.clone();
                    let heading = ui.text(move || {
                        title()
                            .map(|r| self.copy(mac, r).0.into())
                            .unwrap_or_default()
                    });
                    let title_colors = colors.clone();
                    heading.style(move || {
                        let mut style = style! {font_size:16,font_weight:600};
                        style.foreground = title_colors.get().primary;
                        style
                    });
                    heading.center_text();
                    if !mac {
                        heading.windows_live_polite();
                    }
                    let text = reason.clone();
                    let detail = ui.text(move || {
                        text()
                            .map(|r| self.copy(mac, r).1.into())
                            .unwrap_or_default()
                    });
                    detail.style(move || colors.get().muted(style! {font_size:12}));
                    detail.center_text();
                });
            },
        );
    }
}
