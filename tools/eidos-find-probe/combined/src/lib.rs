//! Non-shipping host linkage check. Folio owns the only default entry point.
pub use folio_toolbar::{aven_lorica_page, aven_lorica_privacy, eidos_app_create};

#[no_mangle]
pub extern "C" fn aven_find_create() -> *mut eidos::Ui {
    eidos::create_app(aven_find_probe::surface)
}
