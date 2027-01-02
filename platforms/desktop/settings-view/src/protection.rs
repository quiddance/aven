//! Regular Privacy controls for Windows and the macOS fallback.
//! The owner supplies effective values and applies changes.
use crate::preferences::{present, symbol, Binding, Group, Object};
use aven_desktop_identity::Id;
use eidos::{signal, style, Align, Justify, Ui, Wrap};
use serde::Deserialize;
use std::rc::Rc;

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
    #[serde(default, deserialize_with = "present")]
    exceptions: Option<Vec<Object<Exception>>>,
}

#[derive(Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct Exception {
    host: String,
    allow_ads: bool,
    allow_trackers: bool,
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
    revision: u64,
    mac: bool,
    diagnostics: Option<Diagnostics>,
    exceptions: Option<Vec<Exception>>,
    ads: bool,
    trackers: bool,
    enabled: bool,
}

pub(super) const ARMOUR_TITLE: &str = "Aven Armour";
// Both weights of aven.armour in desktop/icons/aven_font_icons.h.
pub(super) const ARMOUR_ICON: &str = "\u{F1F4}";

pub enum SiteValidation {
    Invalid,
    Limit,
    Ready(u64),
}

pub type ValidateSite = dyn Fn(u64, &str) -> Option<SiteValidation>;

pub struct ProtectionControls(Group<Controls>);

impl ProtectionControls {
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Self::mount_inner(ui, window, session, None, emit)
    }

    pub(super) fn mount_inner(
        ui: &mut Ui,
        window: &str,
        session: &str,
        validate: Option<Rc<ValidateSite>>,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Group::<Controls>::mount_with_target(
            ui,
            window,
            session,
            signal(None),
            emit,
            move |ui, controls, binding| {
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
                if let Some(rules) = &controls.exceptions {
                    exceptions(ui, &binding, rules, &controls, validate.clone());
                }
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
        // Preserve the tighter global-only and Diagnostics transfer limits.
        self.0
            .apply_bounded(revision, bytes, 1 << 20, |owner, data| {
                let frame: Frame = serde_json::from_slice(data).ok()?;
                let limit = match (&frame.exceptions, &frame.diagnostics) {
                    (Some(_), _) => 1 << 20,
                    (None, Some(_)) => 32 << 10,
                    (None, None) => 4096,
                };
                if data.len() > limit
                    || !owner.matches(frame.version, frame.window, frame.session, frame.revision)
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
                let exceptions = frame
                    .exceptions
                    .map(|rows| rows.into_iter().map(|r| r.0).collect::<Vec<_>>());
                if let Some(rows) = &exceptions {
                    if !within_exception_budget(rows)
                        || rows.windows(2).any(|pair| pair[0].host >= pair[1].host)
                        || rows.iter().any(|r| {
                            r.host.is_empty()
                                || r.host.len() > 4096
                                || !r.host.bytes().all(|b| {
                                    b.is_ascii_lowercase()
                                        || b.is_ascii_digit()
                                        || b".-:[]%_~".contains(&b)
                                })
                                || (!r.allow_ads && !r.allow_trackers)
                        })
                    {
                        return None;
                    }
                }
                Some(Controls {
                    revision,
                    exceptions,
                    mac,
                    diagnostics,
                    ads: frame.ads,
                    trackers: frame.trackers,
                    enabled: frame.enabled,
                })
            })
    }
}

// Match the owner’s transfer budget even when compact JSON fits under the wire cap.
fn within_exception_budget(rows: &[Exception]) -> bool {
    rows.len() <= 4096 && rows.iter().map(|row| row.host.len() + 64).sum::<usize>() <= 960 << 10
}

fn site_entry(ui: &mut Ui, binding: &Binding, controls: &Controls, validate: Rc<ValidateSite>) {
    let (enabled, revision, mac) = (controls.enabled, controls.revision, controls.mac);
    let error = signal("");
    ui.row(
        style! {align:Align::Center, gap:if mac {8.} else {12.}},
        |ui| {
            let text = signal(String::new());
            let committed = signal(String::new());
            let field = ui.input("Site address for Aven Armour exception", text.clone());
            field.input_placeholder(|| "Site address, e.g. example.com".into());
            let live = binding.clone();
            field.style(
                move || style! {grow:1,shrink:1,min_width:0,enabled:enabled && live.enabled()},
            );
            let composing = field.is_composing();
            let edits = committed.clone();
            field.on_committed_edit(move |value| edits.set(value));

            let live = binding.clone();
            let shown = text.clone();
            let current = move || {
                enabled
                    && live.enabled()
                    && !composing.get()
                    && shown.with(|value| {
                        !value.trim().is_empty() && committed.with(|edit| edit == value)
                    })
            };
            let ready = current.clone();
            let action = binding.clone();
            let feedback = error.clone();
            let submit = move || {
                if !ready() {
                    return;
                }
                let value = text.get();
                let result = if value.len() > 16_384 || value.contains('\0') {
                    Some(SiteValidation::Invalid)
                } else {
                    validate(revision, &value)
                };
                match result {
                    Some(SiteValidation::Ready(token)) if token != 0 => {
                        action.send("siteAdd", &token.to_string())
                    }
                    Some(SiteValidation::Invalid) => feedback.set("Enter a valid website address."),
                    Some(SiteValidation::Limit) => feedback.set(if mac {
                        "Could not save this site exception."
                    } else {
                        "Could not save Aven Armour settings. Try again."
                    }),
                    _ => {}
                }
            };
            field.on_submit(submit.clone());
            ui.button_content("Add site exception", submit, |ui| {
                ui.decorative_text(|| "Add Site".into());
            })
            .style(move || style! {enabled:current()});
        },
    );
    let message = error.clone();
    let feedback = ui.text(move || message.get().into());
    feedback.visible(move || !error.get().is_empty());
    if mac {
        feedback.style(|| style! {error_text:true});
    } else {
        feedback.windows_live_polite();
    }
}

fn exceptions(
    ui: &mut Ui,
    binding: &Binding,
    rules: &[Exception],
    controls: &Controls,
    validate: Option<Rc<ValidateSite>>,
) {
    let (enabled, mac) = (controls.enabled, controls.mac);
    ui.text(|| "Site exceptions".into())
        .accessibility_heading(2);
    ui.text(move || if mac {
        "Allow ads, trackers, or both on a host across all profiles. Subdomains have their own settings.".into()
    } else {
        "Exceptions apply to the exact host across all profiles. Subdomains have their own settings.".into()
    })
        .style(|| style! {secondary_text:true,font_size:13});
    if let Some(validate) = validate {
        site_entry(ui, binding, controls, validate);
    }
    for (index, rule) in rules.iter().enumerate() {
        ui.column(style! {gap:10}, |ui| {
            let host = rule.host.clone();
            ui.row(
                style! {align:Align::Center,justify:Justify::SpaceBetween,gap:8,wrap:Wrap::Wrap},
                |ui| {
                    let name = host.clone();
                    ui.text(move || name.clone())
                        .style(|| style! {font_weight:600,shrink:1,min_width:0});
                    let remove = binding.clone();
                    let live = binding.clone();
                    ui.button_content(
                        format!("Remove exception for {host}"),
                        move || {
                            if enabled {
                                remove.send("siteRemove", &index.to_string());
                            }
                        },
                        |ui| {
                            ui.decorative_text(|| "Remove".into());
                        },
                    )
                    .style(move || style! {enabled:enabled && live.enabled()});
                },
            );
            for (kind, field, checked) in [
                ("ads", "siteAds", rule.allow_ads),
                ("trackers", "siteTrackers", rule.allow_trackers),
            ] {
                ui.row(
                    style! {align:Align::Center,justify:Justify::SpaceBetween,gap:8},
                    |ui| {
                        ui.decorative_text(move || format!("Allow {kind} on this site"));
                        let action = binding.clone();
                        binding.switch_with_action(
                            ui,
                            format!("Allow {kind} on {host}"),
                            signal(checked),
                            enabled,
                            move |value| {
                                if enabled && value != checked {
                                    action.send(field, &format!("{index}|{}", u8::from(value)));
                                }
                            },
                        );
                    },
                );
            }
        });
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn exception_budget_includes_row_overhead() {
        let mut rows: Vec<_> = (0..4096)
            .map(|index| Exception {
                host: format!("{index:04}{}.net", format!(".{}", "a".repeat(55)).repeat(3)),
                allow_ads: true,
                allow_trackers: false,
            })
            .collect();
        assert_eq!(rows[0].host.len(), 176);
        assert!(within_exception_budget(&rows));
        rows[0].host.push('a');
        assert!(!within_exception_budget(&rows));
        // Keep this list comfortably below the byte budget to isolate the count limit.
        for row in &mut rows {
            row.host.truncate(4);
        }
        assert!(within_exception_budget(&rows));
        rows.push(Exception {
            host: "4096".into(),
            allow_ads: true,
            allow_trackers: false,
        });
        assert!(!within_exception_budget(&rows));
    }
}
