//! Inactive Page Actions indicator. Swift owns all security and inspection decisions.
mod frame;
mod windows;

use aven_desktop_identity::Id;
use eidos::{signal, style, Align, ButtonVariant, Color, Element, Justify, Signal, Ui};
use frame::Frame;
use std::{cell::Cell, rc::Rc};

pub const SYMBOLS: [&str; 5] = [
    "connection.secure",
    "connection.insecure",
    "exclamationmark.triangle",
    "exclamationmark.triangle.fill",
    "info.circle",
];

#[derive(Clone, Copy, PartialEq)]
pub struct MacColors {
    pub green: Color,
    pub orange: Color,
    pub red: Color,
    pub secondary: Color,
}

#[derive(Clone)]
pub enum Host {
    #[cfg(target_vendor = "apple")]
    Mac(Signal<MacColors>),
    Windows,
}

#[derive(Clone, PartialEq)]
struct Item {
    lifetime: u64,
    revision: u64,
    symbol: String,
    security: u8,
    title: String,
    tooltip: String,
    value: String,
    hint: String,
    event: Option<String>,
}

impl Item {
    fn new(host: &Host, frame: Frame, window: &Id, revision: u64) -> (Self, Id) {
        let tooltip = frame.tooltip();
        let (value, hint) = match host {
            #[cfg(target_vendor = "apple")]
            Host::Mac(_) => (
                frame.detail.clone(),
                if frame.inspect {
                    "Inspect this site's certificate".into()
                } else {
                    String::new()
                },
            ),
            Host::Windows => (String::new(), windows::help(&frame)),
        };
        (
            Self {
                lifetime: revision,
                revision,
                symbol: frame.symbol,
                security: frame.security,
                title: frame.title,
                tooltip,
                value,
                hint,
                event: frame
                    .inspect
                    .then(|| format!("1|{}|{}|certificate", window.as_str(), frame.token.as_str())),
            },
            frame.token,
        )
    }

    // Queued native clicks target the old node even after the signal batch drains.
    // Only passive controls can safely keep their node across token changes.
    fn same_passive_indicator(&self, other: &Self) -> bool {
        self.event.is_none()
            && other.event.is_none()
            && self.security == other.security
            && self.symbol == other.symbol
            && self.title == other.title
            && self.value == other.value
            && self.hint == other.hint
    }

    #[cfg(target_vendor = "apple")]
    fn mac_icon(&self, ui: &mut Ui, colors: Signal<MacColors>) -> Element {
        let label = if self.event.is_some() {
            ""
        } else {
            self.title.as_str()
        };
        let icon = ui.required_template_icon(self.symbol.as_str(), label);
        let security = self.security;
        let insecure = self.symbol == "connection.insecure";
        icon.style(move || {
            let palette = colors.get();
            let color = match security {
                1 => palette.green,
                2 => palette.orange,
                3 => palette.red,
                _ if insecure => palette.red,
                _ => palette.secondary,
            };
            style! {width:17,height:17,shrink:0,foreground:color}
        });
        icon
    }

    fn icon(&self, ui: &mut Ui, host: &Host) -> Element {
        match host {
            Host::Windows => {
                let glyph = windows::glyph(&self.symbol).expect("validated catalog symbol");
                let icon = windows::icon(ui, glyph, self.security);
                if self.event.is_none() {
                    icon.windows_disable_text_scaling();
                    let label = self.title.clone();
                    icon.text_accessible_label(move || label.clone());
                }
                icon
            }
            #[cfg(target_vendor = "apple")]
            Host::Mac(colors) => self.mac_icon(ui, colors.clone()),
        }
    }
}

pub struct ConnectionView {
    window: Id,
    host: Host,
    revision: u64,
    opening: u64,
    token: Option<Id>,
    current: Rc<Cell<Option<u64>>>,
    items: Signal<Vec<Item>>,
}

impl ConnectionView {
    /// Verify all five template registrations or packaged font glyphs before building.
    /// Close this mount if the host loses those resources.
    pub fn mount(
        ui: &mut Ui,
        host: Host,
        window: &str,
        available: impl Fn(&str) -> bool,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        let window = Id::try_from(window.to_owned()).ok()?;
        if !SYMBOLS.into_iter().all(available) {
            return None;
        }
        let items = signal(Vec::<Item>::new());
        let current = Rc::new(Cell::new(None));
        let rows = items.clone();
        let active = current.clone();
        let platform = host.clone();
        let emit = Rc::new(emit);
        let slot = style! {width:28,height:28,shrink:0,align:Align::Center,justify:Justify::Center};
        ui.for_each_keyed_layout(
            eidos::Layout::Row,
            slot,
            move || rows.get(),
            |item| item.lifetime,
            move |ui, item| {
                let state = item.get();
                let control = if state.event.is_some() {
                    let send = emit.clone();
                    let live = active.clone();
                    let button = ui.button_content(
                        state.title.clone(),
                        move || {
                            let event = item.with(|b| {
                                if live.get() == Some(b.revision) {
                                    b.event.clone()
                                } else {
                                    None
                                }
                            });
                            if let Some(event) = event {
                                live.set(None);
                                send(event.as_bytes());
                            }
                        },
                        |ui| {
                            state.icon(ui, &platform);
                        },
                    );
                    button.style(|| {
                        style! {
                            button_variant: ButtonVariant::Plain, width: 28, height: 28,
                            min_width: 28, min_height: 28, padding: 0,
                            align: Align::Center, justify: Justify::Center
                        }
                    });
                    button
                } else {
                    state.icon(ui, &platform)
                };
                control.tooltip(move || state.tooltip.clone());
                control.accessible_details(move || (state.value.clone(), state.hint.clone()));
            },
        );
        Some(Self {
            window,
            host,
            revision: 0,
            opening: 0,
            token: None,
            current,
            items,
        })
    }

    /// Assign revisions before queuing and advance opening on every page, document or panel replacement.
    pub fn apply(&mut self, revision: u64, opening: u64, bytes: Option<&[u8]>) -> bool {
        self.current.set(None);
        let same = self.opening == opening;
        let fresh = revision > self.revision && opening >= self.opening && opening > 0;
        if revision > self.revision {
            self.revision = revision;
            self.opening = self.opening.max(opening);
        }
        let frame = bytes
            .filter(|_| fresh)
            .and_then(|b| Frame::decode(b, &self.window))
            .filter(|f| Some(&f.token) != self.token.as_ref());
        let Some(frame) = frame else {
            self.items.set(Vec::new());
            return false;
        };
        let (mut item, token) = Item::new(&self.host, frame, &self.window, revision);
        self.token = Some(token);
        if same {
            if let Some(previous) = self.items.with(|rows| {
                rows.first()
                    .filter(|b| b.same_passive_indicator(&item))
                    .map(|b| b.lifetime)
            }) {
                item.lifetime = previous;
            }
        }
        if item.event.is_some() {
            self.current.set(Some(revision));
        }
        self.items.set(vec![item]);
        true
    }
}

impl Drop for ConnectionView {
    fn drop(&mut self) {
        self.current.set(None);
        self.items.set(Vec::new());
    }
}
