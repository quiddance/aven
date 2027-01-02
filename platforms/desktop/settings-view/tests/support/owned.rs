//! Keep the owning App allocation alive across synchronous Eidos host calls.
use eidos::{create_app, eidos_ui_destroy, Ui};
use std::ptr::NonNull;

pub fn with_app<T>(build: impl FnOnce() -> (Ui, T), run: impl FnOnce(&mut Ui, T)) {
    struct Owner(NonNull<Ui>);
    impl Drop for Owner {
        fn drop(&mut self) {
            // SAFETY: create_app owns this allocation. The non-Send guard stays on
            // the creating thread, and the synchronous borrow has ended.
            unsafe { eidos_ui_destroy(self.0.as_ptr()) }
        }
    }
    let mut fixture = None;
    let pointer = create_app(|| {
        let (ui, value) = build();
        fixture = Some(value);
        ui
    });
    let mut owner = Owner(NonNull::new(pointer).expect("Eidos fixture creation failed"));
    // SAFETY: the pointer is live, uniquely borrowed and confined to this call.
    run(unsafe { owner.0.as_mut() }, fixture.unwrap());
}
