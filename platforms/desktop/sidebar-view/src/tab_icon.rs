//! Display only. The owner chooses the displayed tab, icon source and tooltip.
//! Images arrive as bounded encoded bytes, never paths or network locations.
use super::{
    footer::{catalog_icon, Platform},
    icon_slot, Action, Control, Id, Item, Row, SidebarView,
};
use aven_menu_view::{present, valid_text, Object};
use eidos::{
    signal, style, Align, Color, ColorScheme, Image, ImageFit, ImageSource, ImageStatus, Memo,
    Signal, Ui,
};
use serde::Deserialize;
#[cfg(feature = "visual-probe")]
pub(super) mod sample;
use std::{collections::HashMap, rc::Rc};

#[path = "../../settings-view/src/space_presets.rs"]
mod space_presets;

#[cfg(target_os = "macos")]
pub(super) fn preset_symbol(glyph: &str) -> Option<&'static str> {
    let mut chars = glyph.chars();
    let first = chars.next()?;
    if chars.next().is_some() {
        return None;
    }
    space_presets::PRESETS
        .iter()
        .find_map(|&(name, _, code)| (code == first).then_some(name))
}

#[derive(Clone, Copy, PartialEq)]
pub(super) enum Role {
    Essential,
    Pin,
    Regular,
}

impl Role {
    pub fn for_row(row: &Row) -> Option<Self> {
        match row {
            Row::Essential { .. } => Some(Self::Essential),
            Row::Pin { .. } | Row::FolderPin { .. } => Some(Self::Pin),
            Row::Regular { .. } => Some(Self::Regular),
            _ => None,
        }
    }
}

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
    #[serde(default, deserialize_with = "present")]
    role: Option<String>,
    #[serde(default, deserialize_with = "present")]
    label: Option<String>,
    #[serde(default, deserialize_with = "present")]
    help: Option<String>,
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
    pub(super) fn render(&self, ui: &mut Ui, size: f32, windows: Option<Memo<Tints>>) {
        icon_slot::slot(ui, size, |ui| {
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
                    ui.show_when(
                        move || !loaded.get(),
                        move |ui| Self::globe(ui, size, windows.clone()),
                    );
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
                Self::Globe => Self::globe(ui, size, windows.clone()),
            }
        });
    }

    fn globe(ui: &mut Ui, size: f32, windows: Option<Memo<Tints>>) {
        icon_slot::globe(ui, size, false, move || {
            windows.as_ref().map(|colors| colors.get().secondary)
        });
    }
}

#[derive(PartialEq)]
pub(super) struct Face {
    presentation: Id,
    revision: u64,
    icon: TabIcon,
    mac: bool,
    bytes: usize,
    label: String,
    help: String,
}

impl Frame {
    fn face(self, platform: Platform, role: Role, revision: u64, bytes: &[u8]) -> Option<Rc<Face>> {
        let mac = platform == Platform::Mac;
        if self.version != 1
            || self.revision != revision
            || self.style != if mac { "mac" } else { "windows" }
            || (self.kind != "favicon" && !bytes.is_empty())
        {
            return None;
        }
        let (label, help) = match (role, self.role.as_deref(), self.label, self.help) {
            (Role::Essential, None, Some(label), Some(help))
                if valid_text(&label, 4096)
                    && (valid_text(&help, 4096) || !mac && help.is_empty()) =>
            {
                (label, help)
            }
            (Role::Pin, Some("pin"), None, None) | (Role::Regular, Some("regular"), None, None) => {
                (String::new(), String::new())
            }
            _ => return None,
        };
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
            label,
            help,
            mac,
            bytes: bytes.len(),
        }))
    }
}

pub(super) type Current = Memo<Option<Rc<Face>>>;
#[derive(Clone, PartialEq)]
pub(super) struct Slot {
    revision: u64,
    role: Role,
    pub face: Option<Rc<Face>>,
}

pub(super) type Faces = Signal<HashMap<String, Slot>>;

fn target(c: &Control) -> Option<(&str, Role)> {
    match &c.intent.action {
        Action::Activate(id) if c.editor.is_none() => Some((id, c.icon_role?)),
        _ => None,
    }
}

pub(super) fn retain_current(faces: &Faces, rows: &[Item]) {
    let visible: HashMap<_, _> = rows
        .iter()
        .flat_map(|r| &r.controls)
        .filter_map(target)
        .collect();
    faces.update(|map| {
        for (id, slot) in map {
            if visible.get(id.as_str()) != Some(&slot.role) {
                slot.face = None;
            }
        }
    });
}

pub(super) fn current(control: &Signal<Control>, faces: Faces) -> Option<Current> {
    let id = control.with(|c| target(c).map(|(id, _)| id.to_owned()))?;
    Some(eidos::memo(move || {
        faces.with(|map| map.get(&id).and_then(|slot| slot.face.clone()))
    }))
}

#[derive(Clone, Copy, PartialEq)]
pub(super) struct Tints {
    mac: Color,
    windows: Color,
    pub(super) secondary: Color,
    pub(super) high_contrast: bool,
}

pub(super) const ROW_RADIUS: f32 = 11.;

impl Tints {
    pub fn primary(self, mac: bool) -> Color {
        if mac {
            self.mac
        } else {
            self.windows
        }
    }

    pub fn mac_row(self, active: bool) -> Color {
        self.row(true, active)
    }

    // TabSidebar, RefreshTabVisual and SidebarStyle use 16% for active,
    // 35% for Windows high-contrast active, 10% for selection and hover.
    fn row(self, mac: bool, active: bool) -> Color {
        let primary = self.primary(mac);
        let alpha = if !active {
            26
        } else if !mac && self.high_contrast {
            89
        } else {
            41
        };
        Color((primary.0 & 0xffffff00) | alpha)
    }
}

pub(super) fn selection_tints(ui: &Ui) -> Memo<Tints> {
    let scheme = ui.color_scheme();
    let palette = ui.windows_palette();
    eidos::memo(move || {
        let contrast = palette
            .get()
            .filter(|p| p.high_contrast)
            .map(|p| p.foreground.0);
        let (primary, secondary) = super::windows_ink::ink(scheme.get(), contrast);
        Tints {
            mac: Color::rgb(if scheme.get() == Some(ColorScheme::Dark) {
                0xffffff
            } else {
                0
            }),
            windows: Color(primary),
            secondary: Color(secondary),
            high_contrast: contrast.is_some(),
        }
    })
}

impl Face {
    pub fn row_style(&self, style: &mut eidos::Style, tints: Tints, active: bool, selected: bool) {
        style.radius = Some(ROW_RADIUS);
        let fill = if self.mac {
            tints.mac_row(active)
        } else {
            tints.row(false, active)
        };
        style.background = (active || selected).then_some(fill);
        style.hover_background = Some(fill);
        style.gap_x = Some(0.);
        style.height = Some(37.);
        style.shrink = 0.;
        style.padding_y = Some(0.);
        style.padding_x = Some(if self.mac { 0. } else { 10. });
        if !self.mac {
            style.border_width = Some(0.);
        }
    }
}

pub(super) fn row_content(
    ui: &mut Ui,
    control: Signal<Control>,
    face: Current,
    tints: Memo<Tints>,
) {
    let role = control.clone();
    let title = control.clone();
    let weight = control.clone();
    let trailing = face.clone();
    let fallback = face.clone();
    let visible = face.clone();
    let decorated = face.clone();
    let ink = tints.clone();
    let leading = ui.for_each_keyed(
        move || face.get().into_iter().collect(),
        |art| (art.presentation.as_str().to_owned(), art.revision),
        move |ui, art| {
            let art = art.get();
            let slot = if art.mac {
                style! {width:37,height:37,align:Align::Center,justify_items:Align::Center}
            } else {
                style! {width:27,height:16,align:Align::Center,justify_items:Align::Start}
            };
            ui.stack(slot, |ui| {
                art.icon.render(ui, 16., (!art.mac).then(|| ink.clone()))
            });
        },
    );
    leading.style(|| style! {shrink:0});
    leading.visible(move || visible.with(Option::is_some));
    ui.text(move || title.with(|item| item.title.clone()))
        .style(move || {
            if let Some(art) = decorated.get() {
                let active = weight.with(|item| item.active);
                let mut label = style! {
                    font_size:13, font_weight:if active {500} else {400},
                    character_ellipsis:true, min_width:0, grow:1, shrink:1, inset_free_text:true
                };
                label.foreground = (!art.mac).then(|| tints.get().windows);
                label
            } else {
                style! {}
            }
        });
    // TabSidebar reserves 10 after the title plus a 24-wide close slot and 6 inset.
    // WinUI includes 10 in the row padding and reserves 30 more on regular
    // rows even when the close control is transparent. No pin close ticket here.
    ui.show_when(
        move || fallback.with(Option::is_none),
        move |ui| {
            let status = control.clone();
            ui.text(move || status.with(|item| item.status.clone()));
        },
    )
    .style(move || match trailing.get() {
        Some(art) if art.mac => style! {width:40, shrink:0},
        Some(_) if role.with(|c| c.icon_role == Some(Role::Regular)) => style! {width:30, shrink:0},
        Some(_) => style! {width:0},
        None => style! {},
    });
}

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
        self.apply_icon(platform, presentation, tab, revision, delivery, true)
    }

    /// Ordinary pin and regular artwork cannot change the sidebar's row name or action.
    pub fn apply_row_icon(
        &self,
        platform: Platform,
        presentation: &str,
        tab: &str,
        revision: u64,
        delivery: Option<(&[u8], &[u8])>,
    ) -> bool {
        self.apply_icon(platform, presentation, tab, revision, delivery, false)
    }

    fn apply_icon(
        &self,
        platform: Platform,
        presentation: &str,
        tab: &str,
        revision: u64,
        delivery: Option<(&[u8], &[u8])>,
        tile: bool,
    ) -> bool {
        let binding = &self.counts;
        let faces = &binding.faces;
        if revision == 0
            || binding.platform.get().is_some_and(|p| p != platform)
            || faces.with(|map| {
                if let Some(slot) = map.get(tab) {
                    if revision <= slot.revision {
                        return true;
                    }
                    if (slot.role == Role::Essential) == tile {
                        return false;
                    }
                }
                // Include withdrawn revision markers in each presentation's limit.
                map.values()
                    .filter(|s| (s.role == Role::Essential) == tile)
                    .count()
                    >= if tile { 12 } else { 256 }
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
        let role = self.items.with(|rows| {
            rows.iter()
                .flat_map(|row| &row.controls)
                .find_map(|control| {
                    let (id, role) = target(control)?;
                    let intent = &control.intent;
                    (id == tab
                        && (role == Role::Essential) == tile
                        && intent.presentation == presentation
                        && frame.as_ref().is_none_or(|(f, _)| {
                            f.presentation.as_str() == presentation
                                && f.tab.as_str() == tab
                                && f.window.as_str() == intent.window
                                && f.space.as_str() == intent.space
                        }))
                    .then_some(role)
                })
        });
        let Some(role) = role else {
            return false;
        };
        let face = frame.and_then(|(f, bytes)| {
            if !tile && !bytes.is_empty() {
                let retained = faces.with(|map| {
                    map.iter()
                        .filter(|(id, slot)| id.as_str() != tab && slot.role != Role::Essential)
                        .filter_map(|(_, slot)| slot.face.as_ref().map(|face| face.bytes))
                        .sum::<usize>()
                });
                if bytes.len() > (8 << 20) - retained {
                    return None;
                }
            }
            f.face(platform, role, revision, bytes)
        });
        let valid = face.is_some();
        binding.platform.set(Some(platform));
        faces.update(|map| {
            map.insert(
                tab.to_owned(),
                Slot {
                    revision,
                    role,
                    face,
                },
            );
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
                face.icon.render(ui, 24., None);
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
