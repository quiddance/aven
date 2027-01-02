//! Inactive web Quick View action rail. The owner supplies phase and capability decisions.
use crate::{
    preferences::{symbol, Object},
    profiles::valid_text,
};
use aven_desktop_identity::Id;
use eidos::{signal, style, Align, ButtonVariant, Justify, Signal, Ui};
use serde::Deserialize;
use std::rc::Rc;

const CLOSE: &str = "Close Quick View";

#[derive(Deserialize, PartialEq)]
#[serde(rename_all = "lowercase")]
enum Style {
    Mac,
    Windows,
}

#[derive(Deserialize, PartialEq)]
#[serde(rename_all = "lowercase")]
enum Maximize {
    Hidden,
    Disabled,
    Enabled,
}

#[derive(Deserialize, PartialEq)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct Frame {
    version: u8,
    session: Id,
    revision: u64,
    style: Style,
    interactive: bool,
    close_hint: String,
    maximize: Maximize,
    split: bool,
    highlighted: bool,
}

impl Frame {
    fn valid(&self) -> bool {
        match self.style {
            Style::Mac => {
                valid_text(&self.close_hint, 4096)
                    && self.maximize != Maximize::Disabled
                    && (self.interactive || !(self.split || self.highlighted))
            }
            Style::Windows => self.close_hint == CLOSE && !self.split && !self.highlighted,
        }
    }

    fn render(&self, ui: &mut Ui, send: impl Fn(&str) + Clone + 'static) {
        let mac = self.style == Style::Mac;
        let interactive = self.interactive;
        // The desktop catalog maps these same three symbols on both hosts.
        // Use its bold glyphs for the Mac semibold rail and regular on Windows.
        ui.column(style! {width:36,padding:4,gap:4,radius:9,shrink:0}, |ui| {
            let mut button = |action: &'static str,
                              title: &'static str,
                              hint: &str,
                              glyph: char,
                              available: bool| {
                let dispatch = send.clone();
                let enabled = interactive && available;
                let control = ui.button_content(
                    title,
                    move || {
                        if enabled {
                            dispatch(action);
                        }
                    },
                    |ui| symbol(ui, glyph, 12., false),
                );
                let help = hint.to_owned();
                control.tooltip(move || help.clone());
                // A visible Windows promotion can be unavailable even on an active rail.
                control.button_accessibility_hidden(move || !interactive);
                let highlighted = mac && action == "close" && self.highlighted;
                if highlighted {
                    let value = hint.to_owned();
                    control.accessible_details(move || (value.clone(), String::new()));
                    control.macos_accent_fill(|| 0.35);
                }
                control.style(move || {
                    let mut style = style! {
                        width:28,height:28,min_width:28,min_height:28,padding:0,align:Align::Center,justify:Justify::Center,
                        enabled:enabled,button_variant:ButtonVariant::Plain
                    };
                    if highlighted {
                        style.radius = Some(6.);
                    }
                    style
                });
            };
            button(
                "close",
                CLOSE,
                &self.close_hint,
                if mac { '\u{F1ED}' } else { '\u{F1EC}' },
                true,
            );
            if self.maximize != Maximize::Hidden {
                button(
                    "maximize",
                    "Maximize Quick View",
                    "Maximize into a New Tab",
                    if mac { '\u{F02B}' } else { '\u{F02A}' },
                    self.maximize == Maximize::Enabled,
                );
            }
            if self.split {
                button("split", "Open in Split", "Open in Split", '\u{F08E}', true);
            }
        });
    }
}

pub struct QuickView {
    session: Id,
    latest: u64,
    current: Signal<Option<Rc<Frame>>>,
}

impl QuickView {
    pub fn mount(ui: &mut Ui, session: &str, emit: impl Fn(&[u8]) + 'static) -> Option<Self> {
        let session = Id::try_from(session.to_owned()).ok()?;
        let current = signal(None::<Rc<Frame>>);
        let pages = current.clone();
        let live = current.clone();
        let emit = Rc::new(emit);
        ui.for_each_keyed(
            move || pages.get().into_iter().collect(),
            |page| page.revision,
            move |ui, item| {
                let frame = item.get();
                let opening = frame.clone();
                let active = live.clone();
                let sink = emit.clone();
                frame.render(ui, move |action| {
                    // A queued click may precede removal of the old native control.
                    if active.with(|value| value.as_ref().is_some_and(|v| Rc::ptr_eq(v, &opening)))
                    {
                        active.set(None);
                        sink(
                            format!(
                                "1|{}|{}|{action}",
                                opening.session.as_str(),
                                opening.revision
                            )
                            .as_bytes(),
                        );
                    }
                });
            },
        );
        Some(Self {
            session,
            latest: 0,
            current,
        })
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        if revision <= self.latest {
            return false;
        }
        self.latest = revision;
        let next = bytes
            .filter(|b| b.len() <= 32 * 1024)
            .and_then(|b| serde_json::from_slice::<Object<Frame>>(b).ok())
            .map(|Object(frame)| frame)
            .filter(|frame| {
                frame.version == 1
                    && frame.session == self.session
                    && frame.revision == revision
                    && frame.valid()
            });
        let accepted = next.is_some();
        self.current.set(next.map(Rc::new));
        accepted
    }
}

impl Drop for QuickView {
    fn drop(&mut self) {
        self.current.set(None);
    }
}
