//! Regular sidebar footer. The owner scopes visible Spaces and revalidates every intent.
use eidos::{signal, style, Align, ButtonVariant, Justify, Layout, Signal, Ui};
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

fn icon(ui: &mut Ui, glyph: String, size: f32) {
    catalog_icon(ui, move || glyph.clone(), size);
}

pub(super) const PLUS: &str = "\u{F16B}";

/// Draw a decorative glyph from the shared Aven Interface Icons font.
pub fn catalog_icon(ui: &mut Ui, glyph: impl Fn() -> String + 'static, size: f32) {
    ui.decorative_text(glyph).style(move || catalog_style(size));
}

pub(super) fn catalog_style(size: f32) -> eidos::Style {
    #[cfg(target_os = "windows")]
    const FAMILY: &str = "ms-appx:///AvenIcons.ttf#Aven Interface Icons";
    #[cfg(not(target_os = "windows"))]
    const FAMILY: &str = "Aven Interface Icons";
    style! {font_family:FAMILY,font_size:size}
}

#[derive(Clone, PartialEq)]
struct Mount {
    generation: u64,
    footer: Footer,
}

#[derive(Clone)]
struct Controls {
    current: Signal<Option<Mount>>,
    emit: Weak<dyn Fn(Intent)>,
}

impl Controls {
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
                "\u{F042}",
                20.,
            )
        } else {
            let (action, label) = if new_tab {
                (Action::NewTab, "New Tab")
            } else {
                (Action::Create, "Create New")
            };
            (action, label.into(), PLUS, 15.)
        };
        let button = ui.button_content(label, self.click(mount.clone(), action), |ui| {
            icon(ui, glyph.into(), size)
        });
        if downloads {
            button
                .button_accessible_label(move || mount.with(|m| m.footer.downloads_label.clone()));
            button.automation_id("sidebar.downloads");
        } else {
            button.automation_id("sidebar.create");
        }
        button.style(button_style);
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
                        let selected = scope.clone();
                        let click = controls.click(scope.clone(), Action::SelectSpace(id.clone()));
                        let automation = format!("sidebar.space.{id}");
                        let button = ui.selectable_row(
                            label,
                            move || selected.with(|m| m.footer.selected == id),
                            click,
                            |ui| icon(ui, glyph, 13.),
                        );
                        button.automation_id(automation);
                        button.button_accessible_label(move || space.with(|s| s.label.clone()));
                        button.style(button_style);
                    },
                );
                self.edge(ui, mount, right);
            },
        );
        ui.column(style! {height:8,shrink:0}, |_| {});
    }
}

fn button_style() -> eidos::Style {
    style! {width:28,height:28,shrink:0,padding_x:0,padding_y:0,radius:7,align:Align::Center,justify:Justify::Center,button_variant:ButtonVariant::Plain}
}

pub struct FooterView {
    _emit: Rc<dyn Fn(Intent)>,
    current: Signal<Option<Mount>>,
    generation: std::cell::Cell<u64>,
}

impl FooterView {
    pub fn mount(ui: &mut Ui, emit: impl Fn(Intent) + 'static) -> Self {
        let current = signal(None::<Mount>);
        let source = current.clone();
        let emit: Rc<dyn Fn(Intent)> = Rc::new(emit);
        let controls = Controls {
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
