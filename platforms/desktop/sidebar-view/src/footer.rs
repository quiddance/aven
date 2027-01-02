//! Regular sidebar footer. The owner scopes visible Spaces and revalidates every intent.
pub(super) use crate::icon_slot::catalog_style;
use crate::tab_icon::{selection_tints, Tints};
use eidos::{
    signal, style, Align, ButtonFeedback, ButtonVariant, Color, Element, Justify, Layout, Memo,
    Signal, Ui,
};
use std::{
    collections::BTreeSet,
    rc::{Rc, Weak},
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Platform {
    Mac,
    Windows,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Space {
    pub id: String,
    /// Complete accessible name, including any protection status.
    pub label: String,
    /// Aven Interface Icons glyph from the shared icon catalog.
    pub icon: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Footer {
    pub window: String,
    pub presentation: String,
    pub platform: Platform,
    pub right: bool,
    pub spaces: Vec<Space>,
    pub selected: String,
    pub downloads_label: String,
    pub new_tab_only: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Action {
    LibraryDownloads,
    Downloads,
    SelectSpace(String),
    Create,
    NewTab,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Intent {
    pub window: String,
    pub presentation: String,
    pub action: Action,
}

pub(super) fn valid(text: &str) -> bool {
    !text.trim().is_empty() && !text.chars().any(char::is_control)
}

impl Footer {
    fn valid(&self) -> bool {
        let mut seen = BTreeSet::new();
        valid(&self.window)
            && valid(&self.presentation)
            && valid(&self.downloads_label)
            && self.spaces.iter().all(|s| {
                valid(&s.id)
                    && s.id.len() <= 256 - "sidebar.space.".len()
                    && seen.insert(&s.id)
                    && valid(&s.label)
                    && valid(&s.icon)
            })
    }

    fn same_mount(&self, other: &Self) -> bool {
        self.window == other.window
            && self.presentation == other.presentation
            && self.platform == other.platform
            && self.right == other.right
            && self.new_tab_only == other.new_tab_only
    }
}

const BOOKS: char = '\u{F042}';
pub(super) const PLUS: &str = "\u{F16B}";

/// Draw a decorative glyph from the shared Aven Interface Icons font.
pub fn catalog_icon(ui: &mut Ui, glyph: impl Fn() -> String + 'static, size: f32) {
    ui.decorative_text(glyph).style(move || catalog_style(size));
}

#[derive(Clone, PartialEq)]
struct Mount {
    generation: u64,
    footer: Footer,
}

#[derive(Clone)]
struct Controls {
    #[cfg(target_os = "macos")]
    templates: Option<(Color, Color)>,
    current: Signal<Option<Mount>>,
    tints: Memo<Tints>,
    emit: Weak<dyn Fn(Intent)>,
}

impl Controls {
    fn space_icon(
        &self,
        ui: &mut Ui,
        platform: Platform,
        glyph: String,
        secondary: impl Fn() -> bool + 'static,
    ) {
        #[cfg(target_os = "macos")]
        if let (Platform::Mac, Some((primary, muted))) = (platform, self.templates) {
            if let Some(key) = crate::tab_icon::preset_symbol(&glyph) {
                let icon = ui.required_template_icon(key, "");
                icon.style(move || {
                    let tint = if secondary() { muted } else { primary };
                    style! {width:16,height:16,shrink:0,foreground:tint}
                });
                return;
            }
        }
        self.icon(ui, platform, glyph, 13., secondary);
    }

    fn icon(
        &self,
        ui: &mut Ui,
        platform: Platform,
        glyph: String,
        size: f32,
        secondary: impl Fn() -> bool + 'static,
    ) {
        let tints = self.tints.clone();
        ui.decorative_text(move || glyph.clone()).style(move || {
            let mut icon = catalog_style(size);
            icon.inset_free_text = true;
            match platform {
                Platform::Windows => icon.foreground = Some(tints.get().secondary),
                Platform::Mac => icon.secondary_text = secondary(),
            }
            icon
        });
    }

    fn click(&self, mount: Signal<Mount>, action: Action) -> impl FnMut() {
        let controls = self.clone();
        move || {
            let intent = controls.current.with(|active| {
                let active = active.as_ref()?;
                mount.with(|rendered| {
                    (active == rendered).then(|| Intent {
                        window: active.footer.window.clone(),
                        presentation: active.footer.presentation.clone(),
                        action: action.clone(),
                    })
                })
            });
            if let (Some(intent), Some(emit)) = (intent, controls.emit.upgrade()) {
                emit(intent);
            }
        }
    }

    fn bind(
        &self,
        button: &Element,
        platform: Platform,
        selected: impl Fn() -> bool + Clone + 'static,
    ) {
        let tints = self.tints.clone();
        let resting = selected.clone();
        #[cfg(target_os = "macos")]
        let mac_selection = self.templates.map(|(primary, _)| {
            // Color.primary.opacity(0.10) multiplies the label's own opacity.
            let alpha = ((primary.0 & 0xff) + 5) / 10;
            Color((primary.0 & 0xffffff00) | alpha)
        });
        #[cfg(not(target_os = "macos"))]
        let mac_selection = None;
        button.style(move || button_style(platform, tints.get(), resting(), mac_selection));
        let tints = self.tints.clone();
        button.button_feedback(move || {
            // Eidos replaces the resting fill. On Mac, SidebarHover paints
            // behind the selected Space's 10% fill, so compose both alphas.
            let (hover, pressed) = match platform {
                Platform::Mac if selected() => (44, 58),
                Platform::Mac => (20, 36),
                Platform::Windows => {
                    // SidebarStyle::MakeButton(header=true) uses 12% and 14%.
                    let rgb = tints.get().primary(false).0 & 0xffffff00;
                    (rgb | 31, rgb | 36)
                }
            };
            Some(ButtonFeedback {
                hover: Color(hover),
                pressed: Color(pressed),
                macos_label_foreground: platform == Platform::Mac,
                macos_hover_ms: 140,
            })
        });
    }

    fn edge(&self, ui: &mut Ui, mount: Signal<Mount>, downloads: bool) {
        let (platform, new_tab) = mount.with(|m| (m.footer.platform, m.footer.new_tab_only));
        // Regular books.vertical and plus from desktop/icons/aven_font_icons.h.
        let (action, label, glyph, size) = if downloads {
            let action = match platform {
                Platform::Mac => Action::LibraryDownloads,
                Platform::Windows => Action::Downloads,
            };
            (
                action,
                mount.with(|m| m.footer.downloads_label.clone()),
                BOOKS.to_string(),
                if platform == Platform::Windows {
                    19.
                } else {
                    20.
                },
            )
        } else {
            let (action, label) = if new_tab {
                (Action::NewTab, "New Tab")
            } else {
                (Action::Create, "Create New")
            };
            (action, label.into(), PLUS.into(), 15.)
        };
        let button = ui.button_content(label, self.click(mount.clone(), action), |ui| {
            #[cfg(target_os = "macos")]
            if let (Platform::Mac, Some((primary, secondary))) = (platform, self.templates) {
                let (key, tint) = if downloads {
                    ("footer.books.vertical", secondary)
                } else {
                    ("plus", primary)
                };
                ui.required_template_icon(key, "")
                    .style(move || style! {width:size,height:size,shrink:0,foreground:tint});
                return;
            }
            #[cfg(target_os = "windows")]
            if downloads && platform == Platform::Windows {
                // DownloadViews.h centers the 19-DIP glyph in a 24-DIP indicator.
                // The decorative FontIcon can occupy that slot directly.
                let books = ui.icon(eidos::Icon::Note);
                books.windows_font_icon(crate::icon_slot::CATALOG_FAMILY, BOOKS, size);
                let tints = self.tints.clone();
                books.style(move || {
                    style! {width:24,height:24,font_size:size,foreground:tints.get().secondary}
                });
                return;
            }
            self.icon(ui, platform, glyph, size, move || downloads)
        });
        if downloads {
            button
                .button_accessible_label(move || mount.with(|m| m.footer.downloads_label.clone()));
            button.automation_id("sidebar.downloads");
        } else {
            button.automation_id("sidebar.create");
        }
        self.bind(&button, platform, || false);
    }

    fn render(&self, ui: &mut Ui, mount: Signal<Mount>) {
        let (platform, right) = mount.with(|m| (m.footer.platform, m.footer.right));
        let gap = match platform {
            Platform::Mac => 12.,
            Platform::Windows => 8.,
        };
        ui.row(
            style! {height:36,shrink:0,padding_x:12,align:Align::Center},
            |ui| {
                self.edge(ui, mount.clone(), !right);
                let source = mount.clone();
                let scope = mount.clone();
                let controls = self.clone();
                ui.for_each_keyed_layout(
                    Layout::Row,
                    style! {grow:1,min_width:0,gap:gap,justify:Justify::Center,align:Align::Center},
                    move || source.with(|m| m.footer.spaces.clone()),
                    |space| (space.id.clone(), space.icon.clone()),
                    move |ui, space| {
                        let Space {
                            id,
                            label,
                            icon: glyph,
                        } = space.get();
                        let click = controls.click(scope.clone(), Action::SelectSpace(id.clone()));
                        let automation = format!("sidebar.space.{id}");
                        let current = scope.clone();
                        let selected =
                            eidos::memo(move || current.with(|m| m.footer.selected == id));
                        let checked = selected.clone();
                        let primary = selected.clone();
                        let button = ui.selectable_row(
                            label,
                            move || checked.get(),
                            click,
                            |ui| controls.space_icon(ui, platform, glyph, move || !primary.get()),
                        );
                        button.automation_id(automation);
                        button.button_accessible_label(move || space.with(|s| s.label.clone()));
                        controls.bind(&button, platform, move || selected.get());
                    },
                );
                self.edge(ui, mount, right);
            },
        );
        ui.column(style! {height:8,shrink:0}, |_| {});
    }
}

/// Match both Aven desktop footers, including Eidos content button minima.
pub const BUTTON_SIZE: u16 = 28;

fn button_style(
    platform: Platform,
    tints: Tints,
    selected: bool,
    mac_selection: Option<Color>,
) -> eidos::Style {
    let size = f32::from(BUTTON_SIZE);
    let mut style = style! {width:size,height:size,min_width:size,min_height:size,shrink:0,padding_x:0,padding_y:0,radius:7,align:Align::Center,justify:Justify::Center,button_variant:ButtonVariant::Plain};
    let mac = platform == Platform::Mac;
    let rgb = tints.primary(mac).0 & 0xffffff00;
    // AvenView.sidebarFooter uses the same 10% neutral selection as tab rows.
    // WinUI SpaceButton uses SidebarStyle.result (11%, 35% in high contrast).
    if selected {
        style.background = Some(if mac {
            mac_selection.unwrap_or_else(|| tints.mac_row(false))
        } else {
            Color(rgb | if tints.high_contrast { 89 } else { 28 })
        });
    }
    if !mac {
        style.border_width = Some(0.);
    }
    style
}

pub struct FooterView {
    _emit: Rc<dyn Fn(Intent)>,
    current: Signal<Option<Mount>>,
    generation: std::cell::Cell<u64>,
}

impl FooterView {
    pub fn mount(ui: &mut Ui, emit: impl Fn(Intent) + 'static) -> Self {
        Self::mount_inner(ui, None, emit)
    }

    /// Register regular 16-point Space presets, 15-point `plus` and 20-point
    /// Books under `footer.books.vertical`. Supply native label colors for this appearance.
    #[cfg(target_os = "macos")]
    pub fn mount_with_mac_templates(
        ui: &mut Ui,
        primary: Color,
        secondary: Color,
        emit: impl Fn(Intent) + 'static,
    ) -> Self {
        Self::mount_inner(ui, Some((primary, secondary)), emit)
    }

    fn mount_inner(
        ui: &mut Ui,
        _templates: Option<(Color, Color)>,
        emit: impl Fn(Intent) + 'static,
    ) -> Self {
        let current = signal(None::<Mount>);
        let source = current.clone();
        let emit: Rc<dyn Fn(Intent)> = Rc::new(emit);
        let controls = Controls {
            #[cfg(target_os = "macos")]
            templates: _templates,
            tints: selection_tints(ui),
            current: current.clone(),
            emit: Rc::downgrade(&emit),
        };
        ui.for_each_keyed(
            move || source.get().into_iter().collect(),
            |m| m.generation,
            move |ui, mount| controls.render(ui, mount),
        );
        Self {
            current,
            generation: std::cell::Cell::new(0),
            _emit: emit,
        }
    }

    /// Apply a synchronous owner update. Rotate presentation when routing changes.
    /// Clear on loss of access or malformed control data.
    pub fn apply(&self, footer: Option<Footer>) -> bool {
        let Some(footer) = footer.filter(Footer::valid) else {
            self.current.set(None);
            return false;
        };
        if !self.current.with(|active| {
            active
                .as_ref()
                .is_some_and(|m| m.footer.same_mount(&footer))
        }) {
            self.generation.set(
                self.generation
                    .get()
                    .checked_add(1)
                    .expect("footer generation exhausted"),
            );
        }
        self.current.set(Some(Mount {
            generation: self.generation.get(),
            footer,
        }));
        true
    }
}

impl Drop for FooterView {
    fn drop(&mut self) {
        self.current.set(None);
    }
}
