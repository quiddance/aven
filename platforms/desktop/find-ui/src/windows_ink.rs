//! Primary and secondary RGBA from BrowserBackground::Apply and SidebarStyle::Apply.
//! Pass the system foreground only in high contrast.
pub(super) fn ink(scheme: Option<eidos::ColorScheme>, contrast: Option<u32>) -> (u32, u32) {
    if let Some(foreground) = contrast {
        return (foreground, foreground | 255);
    }
    let rgb = if scheme == Some(eidos::ColorScheme::Dark) {
        0xf5f7fa00
    } else {
        0x1a202b00
    };
    (rgb | 255, rgb | 184)
}
