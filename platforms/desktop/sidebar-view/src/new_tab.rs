//! Shortcut help is presentation data. The existing New Tab row owns the click.
use super::{
    footer::{self, Platform},
    Action, Id, SidebarView,
};
use aven_menu_view::{valid_text, Object};
use eidos::{style, Element, Signal, Style, Ui};
use serde::Deserialize;

#[path = "../../find-ui/src/windows_ink.rs"]
mod windows_ink;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    window: Id,
    space: Id,
    presentation: Id,
    style: String,
    revision: u64,
    help: String,
    accelerator: String,
}

#[derive(Clone, PartialEq)]
pub(super) struct Hint {
    pub revision: u64,
    mac: bool,
    help: String,
    accelerator: String,
}

impl Hint {
    pub fn plain(platform: Option<Platform>, revision: u64) -> Self {
        Self {
            revision,
            mac: platform.map_or(!cfg!(windows), |p| p == Platform::Mac),
            help: "New Tab".into(),
            accelerator: String::new(),
        }
    }

    fn style(&self, style: &mut Style) {
        style.padding_x = Some(if self.mac { 12. } else { 10. });
        style.padding_y = Some(0.);
        style.height = Some(36.);
        style.gap_x = Some(if self.mac { 8. } else { 0. });
        style.shrink = 0.;
        if !self.mac {
            // SidebarStyle::MakeButton removes the native WinUI border.
            style.border_width = Some(0.);
        }
    }
}

/// Mount the same standalone New Tab row without a shortcut grant.
pub fn mount_new_tab(ui: &mut Ui, platform: Platform, activate: impl FnMut() + 'static) {
    mount(ui, eidos::signal(Hint::plain(Some(platform), 0)), activate);
}

pub(super) fn mount(ui: &mut Ui, hint: Signal<Hint>, activate: impl FnMut() + 'static) {
    let row = ui.selectable_row(
        "New Tab",
        || false,
        activate,
        |ui| content(ui, hint.clone()),
    );
    bind(&row, hint.clone());
    let tokens = ui.tokens();
    row.style(move || {
        let mut style = tokens.list_item_style();
        hint.with(|help| help.style(&mut style));
        style
    });
}

fn content(ui: &mut Ui, hint: Signal<Hint>) {
    let scheme = ui.color_scheme();
    let palette = ui.windows_palette();
    let ink = eidos::memo(move || {
        if hint.with(|h| h.mac) {
            return None;
        }
        let contrast = palette
            .get()
            .filter(|p| p.high_contrast)
            .map(|p| p.foreground.0);
        let (_, secondary) = windows_ink::ink(scheme.get(), contrast);
        Some(eidos::Color(secondary))
    });
    let plus = ink.clone();
    ui.decorative_text(|| footer::PLUS.into()).style(move || {
        let foreground = plus.get();
        let mac = foreground.is_none();
        let mut glyph = footer::catalog_style(if mac { 13. } else { 15. });
        glyph.secondary_text = mac;
        glyph.foreground = foreground;
        glyph.inset_free_text = true;
        glyph.width = Some(if mac { 13. } else { 27. });
        glyph.shrink = 0.;
        glyph
    });
    ui.decorative_text(|| "New Tab".into()).style(move || {
        let mut label = style! {
            font_size:13, character_ellipsis:true,
            inset_free_text:true, min_width:0, shrink:1
        };
        label.foreground = ink.get();
        label.secondary_text = label.foreground.is_none();
        label
    });
}

fn bind(row: &Element, hint: Signal<Hint>) {
    let tooltip = hint.clone();
    row.tooltip(move || tooltip.with(|h| h.help.clone()));
    row.windows_accelerator_key(move || hint.with(|h| h.accelerator.clone()));
}

impl SidebarView {
    /// Missing or malformed current help restores the plain tooltip. The row
    /// and its action remain governed by the sidebar, never by this delivery.
    pub fn apply_new_tab_help(
        &self,
        platform: Platform,
        presentation: &str,
        revision: u64,
        bytes: Option<&[u8]>,
    ) -> bool {
        let binding = &self.counts;
        if binding.new_tab.with(|hint| revision <= hint.revision)
            || binding.platform.get().is_some_and(|p| p != platform)
        {
            return false;
        }
        let frame = bytes
            .filter(|b| b.len() <= 32 * 1024)
            .and_then(|b| serde_json::from_slice::<Object<Frame>>(b).ok())
            .map(|f| f.0);
        let current = self.items.with(|rows| {
            rows.iter().flat_map(|r| &r.controls).any(|c| {
                c.intent.action == Action::NewTab
                    && c.intent.presentation == presentation
                    && frame.as_ref().is_none_or(|f| {
                        f.window.as_str() == c.intent.window
                            && f.space.as_str() == c.intent.space
                            && f.presentation.as_str() == presentation
                    })
            })
        });
        if !current {
            return false;
        }
        let mut hint = Hint::plain(Some(platform), revision);
        let approved = frame.filter(|f| {
            let key = f
                .help
                .strip_prefix("New Tab (")
                .and_then(|s| s.strip_suffix(')'));
            f.version == 1
                && f.revision == revision
                && f.style == if hint.mac { "mac" } else { "windows" }
                && valid_text(&f.help, 4096)
                && if hint.mac {
                    f.accelerator.is_empty()
                        && (f.help == "New Tab" || key.is_some_and(|s| valid_text(s, 4096)))
                } else if f.accelerator.is_empty() {
                    f.help == "New Tab"
                } else {
                    valid_text(&f.accelerator, 4096) && key == Some(f.accelerator.as_str())
                }
        });
        let valid = approved.is_some();
        if let Some(f) = approved {
            hint.help = f.help;
            hint.accelerator = f.accelerator;
        }
        binding.platform.set(Some(platform));
        binding.new_tab.set(hint);
        valid
    }
}
