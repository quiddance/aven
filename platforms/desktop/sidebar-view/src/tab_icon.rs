//! Display only. The owner chooses the displayed tab, icon source and tooltip.
//! Images arrive as bounded encoded bytes, never paths or network locations.
use super::{
    footer::{catalog_icon, Platform},
    Action, Control, Id, SidebarView,
};
use aven_menu_view::{valid_text, Object};
use eidos::{signal, style, Align, Image, ImageFit, ImageSource, ImageStatus, Memo, Signal, Ui};
use serde::Deserialize;
use std::{collections::HashMap, rc::Rc};

#[path = "../../settings-view/src/space_presets.rs"]
mod space_presets;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    window: Id,
    space: Id,
    presentation: Id,
    revision: u64,
    tab: Id,
    style: String,
    kind: String,
    icon: String,
    label: String,
    help: String,
}

#[derive(PartialEq)]
pub(super) enum TabIcon {
    Favicon(ImageSource),
    Glyph(char),
    Emoji(String),
    Folio,
    Globe,
}

impl TabIcon {
    pub(super) fn render(&self, ui: &mut Ui, size: f32) {
        ui.stack(
            style! {width:size,height:size,align:Align::Center,justify_items:Align::Center},
            |ui| {
                match self {
                    Self::Favicon(source) => {
                        let source = source.clone();
                        // The keyed branch owns this status. It never writes to the
                        // current grant, even when a decoder finishes during a batch.
                        let ready = signal(false);
                        let loaded = ready.clone();
                        ui.image(
                            move || Image {
                                source: source.clone(),
                                fit: ImageFit::Contain,
                                description: None,
                            },
                            move |status| ready.set(matches!(status, ImageStatus::Ready { .. })),
                        )
                        .style(move || style! {width:size,height:size});
                        ui.show_when(move || !loaded.get(), move |ui| Self::globe(ui, size));
                    }
                    Self::Glyph(icon) => {
                        let icon = *icon;
                        catalog_icon(ui, move || icon.to_string(), size);
                    }
                    Self::Emoji(value) => {
                        let value = value.clone();
                        ui.decorative_text(move || value.clone())
                            .style(move || style! {font_size:size,inset_free_text:true});
                    }
                    Self::Folio => catalog_icon(ui, || "\u{F0C0}".into(), size - 2.),
                    Self::Globe => Self::globe(ui, size),
                }
            },
        );
    }

    fn globe(ui: &mut Ui, size: f32) {
        catalog_icon(ui, || "\u{F0F0}".into(), size - 2.);
    }
}

#[derive(PartialEq)]
pub(super) struct Face {
    presentation: Id,
    revision: u64,
    icon: TabIcon,
    label: String,
    help: String,
}

impl Frame {
    fn face(self, platform: Platform, revision: u64, bytes: &[u8]) -> Option<Rc<Face>> {
        let mac = platform == Platform::Mac;
        if self.version != 1
            || self.revision != revision
            || self.style != if mac { "mac" } else { "windows" }
            || !valid_text(&self.label, 4096)
            || !(valid_text(&self.help, 4096) || !mac && self.help.is_empty())
            || (self.kind != "favicon" && !bytes.is_empty())
        {
            return None;
        }
        let icon = match self.kind.as_str() {
            "globe" if self.icon.is_empty() => TabIcon::Globe,
            "folio" if self.icon.is_empty() => TabIcon::Folio,
            "preset" => TabIcon::Glyph(
                space_presets::PRESETS
                    .iter()
                    .find(|(key, _, _)| *key == self.icon)?
                    .2,
            ),
            "emoji" if valid_text(&self.icon, 16384) => TabIcon::Emoji(self.icon),
            "favicon" if self.icon.is_empty() && (1..=1 << 20).contains(&bytes.len()) => {
                ImageSource::from_bytes(bytes.to_vec())
                    .map(TabIcon::Favicon)
                    .unwrap_or(TabIcon::Globe)
            }
            _ => return None,
        };
        Some(Rc::new(Face {
            presentation: self.presentation,
            revision,
            icon,
            label: self.label,
            help: self.help,
        }))
    }
}

pub(super) type Current = Memo<Option<Rc<Face>>>;
pub(super) type Faces = Signal<HashMap<String, (u64, Option<Rc<Face>>)>>;

impl SidebarView {
    /// Apply one tile's metadata and separate encoded favicon. A current withdrawal
    /// or invalid delivery removes only that face and consumes its revision.
    pub fn apply_essential_icon(
        &self,
        platform: Platform,
        presentation: &str,
        tab: &str,
        revision: u64,
        delivery: Option<(&[u8], &[u8])>,
    ) -> bool {
        let binding = &self.counts;
        let faces = &binding.faces;
        if revision == 0
            || binding.platform.get().is_some_and(|p| p != platform)
            || faces.with(|map| {
                map.get(tab)
                    .map_or(map.len() >= 12, |(latest, _)| revision <= *latest)
            })
        {
            return false;
        }
        let frame = delivery.and_then(|(metadata, bytes)| {
            if metadata.len() > 32 * 1024 {
                return None;
            }
            let Object(frame) = serde_json::from_slice::<Object<Frame>>(metadata).ok()?;
            Some((frame, bytes))
        });
        let current = self.items.with(|rows| {
            rows.iter().filter_map(super::Item::essential).any(|tile| {
                let intent = &tile.intent;
                matches!(&intent.action, Action::Activate(id) if id == tab)
                    && intent.presentation == presentation
                    && frame.as_ref().is_none_or(|(f, _)| {
                        f.presentation.as_str() == presentation
                            && f.tab.as_str() == tab
                            && f.window.as_str() == intent.window
                            && f.space.as_str() == intent.space
                    })
            })
        });
        if !current {
            return false;
        }
        let face = frame.and_then(|(f, bytes)| f.face(platform, revision, bytes));
        let valid = face.is_some();
        binding.platform.set(Some(platform));
        faces.update(|map| {
            map.insert(tab.to_owned(), (revision, face));
        });
        valid
    }
}

pub(super) fn bind(row: &eidos::Element, control: Signal<Control>, face: Current) {
    let help = face.clone();
    row.tooltip(move || help.get().map_or_else(String::new, |f| f.help.clone()));
    row.button_accessible_label(move || {
        control.with(|c| match face.get() {
            Some(f) if !c.status.is_empty() => format!("{}, {}", f.label, c.status),
            Some(f) => f.label.clone(),
            None => c.label.clone(),
        })
    });
}

pub(super) fn content(ui: &mut Ui, control: Signal<Control>, face: Current) -> eidos::Element {
    ui.for_each_keyed(
        move || vec![face.get()],
        |item| {
            item.as_ref()
                .map(|face| (face.presentation.as_str().to_owned(), face.revision))
        },
        move |ui, item| {
            if let Some(face) = item.get() {
                face.icon.render(ui, 24.);
            } else {
                let title = control.clone();
                let status = control.clone();
                ui.text(move || title.with(|c| c.title.clone()))
                    .style(|| style! {character_ellipsis:true});
                ui.text(move || status.with(|c| c.status.clone()))
                    .style(|| style! {character_ellipsis:true,secondary_text:true});
            }
        },
    )
}
