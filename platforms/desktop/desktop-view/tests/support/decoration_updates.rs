use aven_toolbar_view::Host;
use eidos::{eidos_ui_updates, Commands, Ui};

/// Inspect the existing row's actual help and the decorative count. Neither
/// decoration should request focus or produce a host intent.
pub fn check(ui: &mut Ui, host: Host, button: u32, badge: bool, help: bool) {
    let expected = match (help, host) {
        (false, _) => "New Tab",
        (true, Host::Mac) => "New Tab (⌘T)",
        (true, Host::Windows) => "New Tab (Ctrl+T)",
    };
    let mut tooltip = None;
    let mut commands = Commands::default();
    // SAFETY: command storage is read only during this synchronous borrow.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        for index in 0..commands.len {
            let cmd = &*commands.data.add(index);
            assert!(!matches!(cmd.op, 13 | 30));
            if cmd.id == button && cmd.op == 33 {
                assert!(cmd.text.len > 0);
                tooltip = Some(std::slice::from_raw_parts(cmd.text.data, cmd.text.len));
            }
        }
        assert_eq!(tooltip, Some(expected.as_bytes()));
    }
    assert_eq!(
        ui.inspect()
            .iter()
            .filter(|n| n.kind == 2 && n.text == "2")
            .count(),
        usize::from(badge)
    );
}
