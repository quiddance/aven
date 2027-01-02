use super::Frame;
use eidos::{style, Color, ColorScheme, Element, Ui};

const FAMILY: &str = "ms-appx:///AvenIcons.ttf#Aven Interface Icons";

// Regular mappings from platforms/desktop/icons/aven_font_icons.h.
pub(crate) fn glyph(symbol: &str) -> Option<char> {
    match symbol {
        "connection.secure" => Some('\u{F1F3}'),
        "connection.insecure" => Some('\u{F1F2}'),
        "exclamationmark.triangle" => Some('\u{F1E0}'),
        "exclamationmark.triangle.fill" => Some('\u{F1E2}'),
        "info.circle" => Some('\u{F111}'),
        _ => None,
    }
}

pub(crate) fn help(frame: &Frame) -> String {
    if !frame.inspect {
        frame.detail.clone()
    } else if frame.detail.is_empty() {
        "View Certificate".into()
    } else {
        format!("{} View Certificate", frame.detail)
    }
}

fn color(security: u8, insecure: bool, dark: bool, contrast: bool) -> Option<Color> {
    if contrast {
        return None;
    }
    let (light, night) = match security {
        1 => (0x00693a, 0x66df9a),
        2 => (0x934b00, 0xffbe5c),
        3 => (0x96231c, 0xffb3aa),
        _ if insecure => (0x96231c, 0xffb3aa),
        _ => return None,
    };
    Some(Color::rgb(if dark { night } else { light }))
}

pub(crate) fn icon(ui: &mut Ui, code: char, security: u8) -> Element {
    let palette = ui.windows_palette();
    let scheme = ui.color_scheme();
    let icon = ui.text(move || code.to_string());
    icon.style(move || {
        let mut style = style! {font_family:FAMILY,font_size:17,shrink:0};
        style.foreground = color(
            security,
            code == '\u{F1F2}',
            scheme.get() == Some(ColorScheme::Dark),
            palette.get().is_some_and(|p| p.high_contrast),
        );
        style
    });
    icon
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn regular_catalog_and_windows_brushes() {
        let header = include_str!("../../icons/aven_font_icons.h");
        for name in crate::SYMBOLS {
            let value = glyph(name).unwrap() as u32;
            assert!(header.contains(&format!(r#"L"{name}", L"\u{value:04X}""#)));
        }
        assert_eq!(glyph("unknown"), None);
        for (security, insecure, light, dark) in [
            (1, false, 0x00693a, 0x66df9a),
            (0, true, 0x96231c, 0xffb3aa),
            (2, true, 0x934b00, 0xffbe5c),
            (3, true, 0x96231c, 0xffb3aa),
        ] {
            assert_eq!(
                color(security, insecure, false, false),
                Some(Color::rgb(light))
            );
            assert_eq!(
                color(security, insecure, true, false),
                Some(Color::rgb(dark))
            );
            assert_eq!(color(security, insecure, true, true), None);
        }
        assert_eq!(color(0, false, true, false), None);
    }
}
