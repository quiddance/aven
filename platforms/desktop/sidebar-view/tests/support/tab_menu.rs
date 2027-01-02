#[path = "../../../settings-view/tests/support/native_menu.rs"]
mod native_menu;
pub use native_menu::invoke;

pub fn open(ui: &mut eidos::Ui, button: u32) -> Vec<u8> {
    native_menu::open_button(ui, button, 6)
}
