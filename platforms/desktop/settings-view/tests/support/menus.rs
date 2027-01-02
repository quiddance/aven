//! Synthetic host for dev.eidos.choice v1, including the menu's own option revision.
use eidos::{eidos_ui_extension_event, eidos_ui_updates, Bytes, Commands, Ui};

pub fn menus(ui: &mut Ui, expected: [u32; 3]) -> [u32; 3] {
    let nodes = ui.inspect();
    assert!(nodes.iter().any(|n| n.text == "Tab switcher"));
    let ids = ["View", "Number of tabs", "Include tabs from"].map(|title| {
        assert!(nodes.iter().any(|n| n.text == title));
        nodes.iter().find(|n| n.label == title).unwrap().id
    });
    let options: [&[(&str, &str)]; 3] = [
        &[("list", "List"), ("gallery", "Gallery")],
        &[("3", "3"), ("5", "5"), ("7", "7")],
        &[
            ("currentSpace", "Current Space"),
            ("allSpaces", "All Spaces"),
        ],
    ];
    assert_options(ui, ids, options, expected);
    ids
}

pub fn assert_options<const N: usize>(
    ui: &mut Ui,
    ids: [u32; N],
    options: [&[(&str, &str)]; N],
    expected: [u32; N],
) {
    let mut commands = Commands::default();
    // SAFETY: inspect the owned UI's command buffer before the next UI operation.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        assert!(commands.len > 0);
        let updates = std::slice::from_raw_parts(commands.data, commands.len);
        for ((id, items), selected) in ids.into_iter().zip(options).zip(expected) {
            let ext = updates
                .iter()
                .find(|c| c.id == id && c.native_extension.version == 1)
                .unwrap()
                .native_extension;
            assert_eq!(
                std::slice::from_raw_parts(ext.name.data, ext.name.len),
                b"dev.eidos.choice"
            );
            let mut bytes = 1u64.to_le_bytes().to_vec();
            bytes.extend((items.len() as u32).to_le_bytes());
            bytes.extend(selected.to_le_bytes());
            for (key, label) in items {
                bytes.extend((key.len() as u32).to_le_bytes());
                bytes.extend((label.len() as u32).to_le_bytes());
                bytes.extend(key.as_bytes());
                bytes.extend(label.as_bytes());
            }
            assert_eq!(
                std::slice::from_raw_parts(ext.properties.data, ext.properties.len),
                bytes
            );
        }
    }
}

pub fn pick(ui: &mut Ui, id: u32, index: u32) -> bool {
    let bytes = [1u64.to_le_bytes().as_slice(), &index.to_le_bytes()].concat();
    // SAFETY: payload and UI outlive synchronous dispatch on their owning thread.
    unsafe {
        eidos_ui_extension_event(
            ui,
            id,
            Bytes {
                data: bytes.as_ptr(),
                len: bytes.len(),
            },
        ) == 1
    }
}
