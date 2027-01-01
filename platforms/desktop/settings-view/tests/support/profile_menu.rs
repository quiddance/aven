//! Synthetic native menu events scoped to the current profile menu presentation.
use eidos::{eidos_ui_event, eidos_ui_menu, eidos_ui_updates, Bytes, Commands, Ui};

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
    let mut commands = Commands::default();
    // SAFETY: The UI is live and the show request is copied before another dispatch.
    unsafe {
        assert_eq!(eidos_ui_event(ui, button, 0, Bytes::default(), 0), 1);
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        assert!(commands.len > 0 && !commands.data.is_null());
        let show = std::slice::from_raw_parts(commands.data, commands.len)
            .iter()
            .find(|c| c.op == 18 && c.parent == button as i32)
            .unwrap();
        assert!(show.text.len == 16 && !show.text.data.is_null());
        let mut event = 1u32.to_le_bytes().to_vec();
        event.extend(show.id.to_le_bytes());
        event.extend_from_slice(std::slice::from_raw_parts(show.text.data, show.text.len));
        event.extend(1u32.to_le_bytes());
        event
    }
}

pub fn invoke(ui: &mut Ui, presentation: &[u8], action: u32) {
    let mut bytes = presentation.to_vec();
    bytes.extend(action.to_le_bytes());
    // SAFETY: Both the event and synthetic UI remain live through synchronous dispatch.
    unsafe {
        assert_eq!(
            eidos_ui_menu(
                ui,
                Bytes {
                    data: bytes.as_ptr(),
                    len: bytes.len()
                }
            ),
            1
        );
    }
}
