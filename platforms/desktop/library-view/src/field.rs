//! One presentation of the shared Library editor. The owner validates the
//! current draft, composition and opening synchronously before accepting clear.
use super::Id;
use eidos::{batch, signal, style, Align, ButtonVariant, ColorScheme, Justify, Signal, Ui};
use std::{cell::Cell, rc::Rc};

const CLEAR: &str = "Clear Search";

#[derive(Clone)]
pub(super) enum Appearance {
    Header,
    FramedHeader,
    ArchiveProbe,
    History,
    Folder(Rc<dyn Fn(&eidos::Element)>),
}

struct Admission {
    shown: Signal<bool>,
    seed: Cell<String>,
    generation: Cell<Option<u64>>,
    admitting: Cell<bool>,
    edit: Box<dyn Fn(u64, String, bool) -> bool>,
}

impl Admission {
    fn retire(&self) {
        self.generation.set(None);
        self.seed.take();
        self.shown.set(false);
    }

    fn admit(&self, text: String, clear: bool) -> bool {
        let Some(current) = self.generation.get() else {
            return false;
        };
        if self.admitting.replace(true) || current == u64::MAX {
            self.retire();
            return false;
        }
        // Publish reactive result updates only once the owner has accepted the
        // generation. Direct reentrant edits and synchronous dismissal still win.
        batch(|| {
            let next = current + 1;
            let accepted = (self.edit)(next, text, clear);
            self.admitting.set(false);
            // A nested refusal or owner dismissal takes precedence.
            if !accepted || self.generation.get() != Some(current) {
                self.retire();
                return false;
            }
            self.generation.set(Some(next));
            true
        })
    }
}

pub struct LibraryField {
    opening: Id,
    state: Rc<Admission>,
}

impl LibraryField {
    /// Mac uses the full prompt as the field label. WinUI names the field
    /// without the ellipsis and displays the full prompt separately.
    pub fn header_label(section: super::RailSection, mac: bool) -> Option<&'static str> {
        use super::RailSection::*;
        let (name, prompt) = match section {
            Downloads => ("Search Downloads", "Search Downloads…"),
            Archived => ("Search Archived Tabs", "Search Archived Tabs…"),
            Media => ("Search Media & Clipboard", "Search Media & Clipboard…"),
            Folios => ("Search Folios", "Search Folios…"),
            Spaces => return None,
        };
        Some(if mac { prompt } else { name })
    }

    /// Decorative catalog artwork on the shared search row and its accessory.
    pub fn header_glyph(ui: &mut Ui, icon: char) {
        let colors = super::windows_colors(ui);
        ui.decorative_text(move || icon.to_string()).style(move || {
            let mut style = super::icon_slot::catalog_style(16.);
            style.inset_free_text = true;
            style.shrink = 0.;
            colors.get().muted(style)
        });
    }

    /// Frame the composed Library search field and an optional trailing control.
    /// The lower inset separates the retained header from changing results.
    pub fn header_row(ui: &mut Ui, field: impl FnOnce(&mut Ui), trailing: impl FnOnce(&mut Ui)) {
        ui.row(style! {align:Align::Center,padding:12,gap:8}, |ui| {
            ui.column(style! {grow:1,shrink:1,min_width:0}, field);
            trailing(ui);
        });
    }

    /// A composed section without a trailing control. Uses the same draft and
    /// synchronous edit admission contract as [Self::mount].
    pub fn mount_header(
        ui: &mut Ui,
        opening: &str,
        label: &str,
        edit: impl Fn(u64, String, bool) -> bool + 'static,
    ) -> Option<Self> {
        let field = Self::prepare(
            ui,
            opening,
            label,
            "",
            false,
            Appearance::FramedHeader,
            edit,
        )?;
        field.show();
        Some(field)
    }

    /// Bind a fresh opening, starting at generation zero without emitting the seed.
    /// The callback receives generation, committed text and explicit-clear flag.
    /// Never queue, serialize or log the text. Refusal permanently retires the field.
    pub fn mount(
        ui: &mut Ui,
        opening: &str,
        label: &str,
        seed: &str,
        focus: bool,
        edit: impl Fn(u64, String, bool) -> bool + 'static,
    ) -> Option<Self> {
        let field = Self::prepare(ui, opening, label, seed, focus, Appearance::Header, edit)?;
        field.show();
        Some(field)
    }

    pub(super) fn prepare(
        ui: &mut Ui,
        opening: &str,
        label: &str,
        seed: &str,
        focus: bool,
        appearance: Appearance,
        edit: impl Fn(u64, String, bool) -> bool + 'static,
    ) -> Option<Self> {
        let opening = Id::try_from(opening.to_owned()).ok()?;
        if label.trim().is_empty()
            || label.chars().any(char::is_control)
            || seed.contains(['\0', '\r', '\n'])
        {
            return None;
        }
        let state = Rc::new(Admission {
            shown: signal(false),
            seed: Cell::new(seed.to_owned()),
            generation: Cell::new(Some(0)),
            admitting: Cell::new(false),
            edit: Box::new(edit),
        });
        let shown = state.shown.clone();
        let weak = Rc::downgrade(&state);
        let label = label.to_owned();
        ui.show_when(
            move || shown.get(),
            move |ui| {
                if let Some(state) = weak.upgrade() {
                    let query = signal(state.seed.take());
                    let build =
                        |ui: &mut Ui, mode| editor(ui, state, label.clone(), query, focus, mode);
                    if matches!(appearance, Appearance::FramedHeader) {
                        Self::header_row(ui, |ui| build(ui, Appearance::Header), |_| {});
                    } else {
                        build(ui, appearance.clone());
                    }
                }
            },
        );
        Some(Self { opening, state })
    }

    pub fn opening(&self) -> &str {
        self.opening.as_str()
    }

    pub fn generation(&self) -> Option<u64> {
        self.state.generation.get()
    }

    pub fn retire(&self) {
        self.state.retire();
    }

    pub(super) fn admitting(&self) -> bool {
        self.state.admitting.get()
    }

    pub(super) fn show(&self) {
        if self.generation().is_some() {
            self.state.shown.set(true);
        }
    }
}

impl Drop for LibraryField {
    fn drop(&mut self) {
        self.retire();
    }
}

pub(super) fn glyph(ui: &mut Ui, icon: char, size: f32) {
    let family = if cfg!(target_os = "windows") {
        "ms-appx:///AvenIcons.ttf#Aven Interface Icons"
    } else {
        "Aven Interface Icons"
    };
    ui.decorative_text(move || icon.to_string()).style(move || {
        style! {font_family:family, font_size:size, inset_free_text:true, secondary_text:true, shrink:0}
    });
}

fn editor(
    ui: &mut Ui,
    state: Rc<Admission>,
    label: String,
    query: Signal<String>,
    focus: bool,
    appearance: Appearance,
) {
    let header = matches!(appearance, Appearance::Header);
    let folder = matches!(appearance, Appearance::Folder(_));
    let colors = header.then(|| super::windows_colors(ui));
    let row = ui.row(style! {}, |ui| {
        let colors = colors.clone();
        if header {
            LibraryField::header_glyph(ui, '\u{F132}');
        } else if folder {
            glyph(ui, '\u{F132}', 14.);
        }
        let field = ui.input(label.clone(), query.clone());
        if folder || (header && !label.ends_with('…')) {
            field.input_placeholder(move || format!("{label}…"));
        }
        if let Appearance::Folder(bind) = &appearance {
            field.plain_input(0, 0);
            bind(&field);
        } else {
            field.automation_id("library.search");
        }
        if header {
            field.plain_input_content_bounds(0, 0);
        }
        field.style(move || {
            let mut style = style! {grow:1, shrink:1, min_width:0, secondary_placeholder:true};
            if folder {
                style.font_size = Some(13.);
            } else if header {
                style.font_size = Some(14.);
                style.font_weight = Some(500);
                if let Some(colors) = &colors {
                    let ink = colors.get();
                    style.foreground = ink.primary;
                    style.placeholder_color = ink.secondary;
                }
            }
            style
        });
        let edits = state.clone();
        field.on_committed_edit(move |text| {
            edits.admit(text, false);
        });
        if focus {
            field.request_focus();
        }
        // History and folder previews clear by editing the field itself.
        if folder || matches!(appearance, Appearance::History) {
            return;
        }
        let visible = query.clone();
        ui.show_when(move || visible.with(|text| !text.is_empty()), move |ui| {
            let field = field.clone();
            let query = query.clone();
            let clear = state.clone();
            let click = move || {
                if !query.with(String::is_empty) && clear.admit(String::new(), true) {
                    batch(|| {
                        query.set(String::new());
                        field.request_focus();
                    });
                }
            };
            let button = if header {
                let button = ui.button_content(CLEAR, click, |ui| LibraryField::header_glyph(ui, '\u{F1F1}'));
                button.style(|| style! {width:28, height:28, padding:0, radius:14,
                    align:Align::Center, justify:Justify::Center, button_variant:ButtonVariant::Plain});
                button.tooltip(|| CLEAR.into());
                button
            } else {
                ui.button(CLEAR, click)
            };
            button.automation_id("library.clear");
        });
    });
    let scheme = ui.color_scheme();
    row.style(move || {
        if folder {
            return style! {height:46,padding_x:12,gap:9,align:Align::Center,shrink:0,min_width:0};
        }
        if !header {
            return style! {grow:0, shrink:0};
        }
        let fill = if let Some(primary) = colors.as_ref().and_then(|c| c.get().primary) {
            // SidebarStyle::Apply uses the primary RGB at 7.5% opacity.
            (primary.0 & 0xffffff00) | 19
        } else if scheme.get() == Some(ColorScheme::Dark) {
            0xffffff13u32
        } else {
            0x00000013
        };
        style! {height:42, radius:13, padding_x:13, gap:10, align:Align::Center,
        grow:0, shrink:0, min_width:0, background:fill}
    });
}
