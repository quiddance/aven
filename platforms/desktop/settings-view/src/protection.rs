//! Regular Privacy controls for Windows and the macOS fallback.
//! The owner supplies effective values and applies changes.
use crate::preferences::{present, symbol, Binding, Group, Object};
use aven_desktop_identity::Id;
use eidos::{signal, style, Align, Ui, Wrap};
use serde::Deserialize;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    window: Id,
    session: Id,
    revision: u64,
    style: String,
    ads: bool,
    trackers: bool,
    enabled: bool,
    #[serde(default, deserialize_with = "present")]
    diagnostics: Option<Object<Diagnostics>>,
}

#[derive(Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
struct Diagnostics {
    enabled: bool,
    paused: bool,
    retry: bool,
    #[serde(default, deserialize_with = "present")]
    warning: Option<String>,
}

#[derive(Clone, PartialEq)]
struct Controls {
    mac: bool,
    diagnostics: Option<Diagnostics>,
    ads: bool,
    trackers: bool,
    enabled: bool,
}

pub(super) const ARMOUR_TITLE: &str = "Aven Armour";
// Both weights of aven.armour in desktop/icons/aven_font_icons.h.
pub(super) const ARMOUR_ICON: &str = "\u{F1F4}";

pub struct ProtectionControls(Group<Controls>);

impl ProtectionControls {
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Group::<Controls>::mount_with_target(
            ui,
            window,
            session,
            signal(None),
            emit,
            |ui, controls, binding| {
                let heading = ui.row(style! {align:Align::Center,gap:6}, |ui| {
                    symbol(ui, ARMOUR_ICON, if controls.mac { 15. } else { 16. }, false);
                    let title = ui.text(|| ARMOUR_TITLE.into());
                    title.accessibility_heading(2);
                    title.style(
                        move || style! {font_size:if controls.mac {11.}else{14.},font_weight:600},
                    );
                });
                binding.toggle(ui, "Block ads", "ads", controls.ads, controls.enabled);
                binding.toggle(
                    ui,
                    "Block trackers",
                    "trackers",
                    controls.trackers,
                    controls.enabled,
                );
                ui.text(|| {
                    "Ads and trackers can overlap. Reload open pages after changing these settings."
                        .into()
                })
                .style(|| style! {secondary_text:true,font_size:13});
                if let Some(summary) = controls.diagnostics {
                    diagnostics(ui, binding, controls.mac, summary);
                }
                (heading, || true)
            },
        )
        .map(Self)
    }

    pub fn reveal(&self, revision: u64) -> bool {
        self.0.reveal(revision)
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        // Leave room for a fully JSON-escaped 4096-byte warning.
        self.0
            .apply_bounded(revision, bytes, 32 << 10, |owner, data| {
                let frame: Frame = serde_json::from_slice(data).ok()?;
                if !owner.matches(frame.version, frame.window, frame.session, frame.revision)
                    || (frame.diagnostics.is_none() && data.len() > 4096)
                {
                    return None;
                }
                let mac = match frame.style.as_str() {
                    "mac" => true,
                    "windows" => false,
                    _ => return None,
                };
                let diagnostics = frame.diagnostics.map(|value| value.0);
                if diagnostics
                    .as_ref()
                    .and_then(|d| d.warning.as_ref())
                    .is_some_and(|text| {
                        text.len() > 4096
                            || text.trim().is_empty()
                            || text.chars().any(char::is_control)
                    })
                {
                    return None;
                }
                Some(Controls {
                    mac,
                    diagnostics,
                    ads: frame.ads,
                    trackers: frame.trackers,
                    enabled: frame.enabled,
                })
            })
    }
}

fn diagnostics(ui: &mut Ui, binding: Binding, mac: bool, state: Diagnostics) {
    ui.text(|| "Diagnostics".into()).accessibility_heading(2);
    let (title, field) = if mac {
        (MAC_REPORTING, "shareDiagnostics")
    } else {
        explanation(
            ui,
            concat!(
                "Reporting to Aven is unavailable on Windows. These reports stay on this PC. ",
                "You can keep a local log of new installations and updates, Aven and Windows ",
                "versions, and handled errors. Crash collection is unavailable."
            ),
        );
        explanation(
            ui,
            concat!(
                "The log excludes sites, searches, passwords, location, clicks, typing, ",
                "recordings and user or device IDs. Even when logging is off, Aven remembers ",
                "installed copies on this PC so they won’t be counted later."
            ),
        );
        ("Keep diagnostics on this PC", "localDiagnostics")
    };
    binding.toggle(
        ui,
        title,
        field,
        state.enabled,
        !state.retry && !state.paused,
    );
    if mac {
        mac_summary(ui);
    }
    if let Some(warning) = state.warning {
        let message = ui.text(move || warning.clone());
        if mac {
            message.style(|| style! {error_text:true});
        } else {
            message.windows_live_polite();
        }
    }
    if state.retry {
        ui.row(style! {}, |ui| {
            binding.action(ui, "retry", "Retry Turning Off", || true, || {});
        });
    }
}

fn explanation(ui: &mut Ui, text: &'static str) {
    ui.text(move || text.into())
        .style(|| style! {secondary_text:true,font_size:13});
}

pub(crate) const MAC_REPORTING: &str = "Share diagnostics with Aven";

pub(crate) fn mac_summary(ui: &mut Ui) {
    // Semibold headings and regular items from desktop/icons/aven_font_icons.h.
    let shared = [
        ("Shared if enabled", "\u{F0C1}"),
        ("First install count", "\u{F009}"),
        ("Update counts", "\u{F00C}"),
        ("Aven and OS versions", "\u{F09F}"),
        ("Crash reports", "\u{F1E0}"),
        ("Error reports", "\u{F051}"),
    ];
    let excluded = [
        ("Never shared", "\u{F187}"),
        ("Sites and searches", "\u{F0F0}"),
        ("Location", "\u{F135}"),
        ("Clicks and typing", "\u{F117}"),
        ("Screen recordings", "\u{F0C6}"),
        ("User and device IDs", "\u{F1D1}"),
    ];
    ui.column(style! {padding_y:3,gap:14}, |ui| {
        ui.row(style! {wrap:Wrap::Wrap,gap_x:22,gap_y:16}, |ui| {
            for items in [shared, excluded] {
                ui.column(style! {grow:1,min_width:220,gap:5}, |ui| {
                    for (i, (name, glyph)) in items.into_iter().enumerate() {
                        let heading = i == 0;
                        ui.row(style! {align:Align::Center,gap:8,min_height:18}, |ui| {
                            ui.column(style! {width:26,align:Align::Center}, |ui| {
                                symbol(ui, glyph, if heading { 16. } else { 15. }, !heading);
                            });
                            let label = ui.text(move || name.into());
                            if heading {
                                label.accessibility_heading(3);
                            }
                        });
                    }
                });
            }
        });
        ui.column(style! {gap:4}, |ui| {
            explanation(
                ui,
                "Aven counts the first install once and each later install as an update.",
            );
            explanation(
                ui,
                "Crash and error reports can show which part of Aven failed and roughly how often.",
            );
            explanation(
                ui,
                "Aven forwards reports to PostHog without your IP address.",
            );
        });
    });
}
