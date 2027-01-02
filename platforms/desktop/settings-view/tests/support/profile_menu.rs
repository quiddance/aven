//! Synthetic native menu events scoped to the current profile menu presentation.
#[path = "native_menu.rs"]
mod native_menu;
use eidos::Ui;
pub use native_menu::invoke;

pub fn open(ui: &mut Ui) -> Vec<u8> {
    open_named(ui, "Manage Profiles")
}

pub fn open_named(ui: &mut Ui, title: &str) -> Vec<u8> {
    let button = ui
        .inspect()
        .into_iter()
        .find(|node| node.kind == 3 && node.text == title)
        .unwrap()
        .id;
    native_menu::open_button(ui, button, 0)
}
