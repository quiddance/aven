use eidos::{eidos_ui_updates, Commands, Ui};

pub fn layout(
    ui: &mut Ui,
    width: f32,
    height: f32,
    frames: &mut std::collections::HashMap<u32, eidos::Frame>,
) {
    unsafe extern "C" fn measure(
        _: *mut std::ffi::c_void,
        _: u32,
        _: f32,
        _: f32,
    ) -> eidos::UiSize {
        eidos::UiSize {
            width: 96.,
            height: 18.,
        }
    }
    let mut updates = eidos::Frames::default();
    // SAFETY: The synthetic UI stays live while copying each changed absolute frame.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut Commands::default()), 1);
        assert_eq!(
            eidos::eidos_ui_layout(
                ui,
                width,
                height,
                Some(measure),
                std::ptr::null_mut(),
                &mut updates
            ),
            1
        );
        for index in 0..updates.len {
            let frame = *updates.data.add(index);
            frames.insert(frame.id, frame);
        }
    }
}
