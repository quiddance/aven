//! Inspect the complete menu model published to the native host.
use eidos::{eidos_ui_updates, Commands, Ui};

pub fn assert_menu(ui: &mut Ui, rows: &[(u32, u32, &str)]) {
    let entries: Vec<_> = rows
        .iter()
        .map(|&(action, flags, label)| (u32::from(action == 0), action, 0, flags, label))
        .collect();
    assert_tree(ui, &entries);
}

pub fn assert_tree(ui: &mut Ui, rows: &[(u32, u32, u32, u32, &str)]) {
    let mut expected = 1u64.to_le_bytes().to_vec();
    expected.extend((rows.len() as u32).to_le_bytes());
    for &(kind, action, depth, flags, label) in rows {
        for word in [kind, action, depth, flags, label.len() as u32] {
            expected.extend(word.to_le_bytes());
        }
        expected.extend(label.as_bytes());
    }
    let mut commands = Commands::default();
    // SAFETY: Inspect the borrowed menu bytes before any other UI operation.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        assert!(commands.len > 0 && !commands.data.is_null());
        let cmd = std::slice::from_raw_parts(commands.data, commands.len)
            .iter()
            .find(|c| c.op == 17 && c.index == 1)
            .unwrap();
        assert!(!cmd.text.data.is_null());
        assert_eq!(
            std::slice::from_raw_parts(cmd.text.data, cmd.text.len),
            expected
        );
    }
}
