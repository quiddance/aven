//! Noninteractive tab decoration. The caller owns artwork selection and lifetime.
use eidos::{style, Align, Color, Ui};

#[cfg(target_os = "windows")]
pub(super) const CATALOG_FAMILY: &str = "ms-appx:///AvenIcons.ttf#Aven Interface Icons";
#[cfg(not(target_os = "windows"))]
const CATALOG_FAMILY: &str = "Aven Interface Icons";

pub(super) fn catalog_style(size: f32) -> eidos::Style {
    style! {font_family:CATALOG_FAMILY,font_size:size}
}

pub(super) fn slot(ui: &mut Ui, size: f32, content: impl FnOnce(&mut Ui)) {
    ui.stack(
        style! {width:size,height:size,align:Align::Center,justify_items:Align::Center},
        content,
    );
}

pub(super) fn globe(
    ui: &mut Ui,
    size: f32,
    secondary_text: bool,
    foreground: impl Fn() -> Option<Color> + 'static,
) {
    ui.decorative_text(|| "\u{F0F0}".into()).style(move || {
        let mut glyph = catalog_style(size - 2.);
        glyph.foreground = foreground();
        glyph.secondary_text = secondary_text;
        glyph
    });
}
