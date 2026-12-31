use eidos::{eidos_ui_event, eidos_ui_updates, Bytes, Commands, Ui};

pub fn rows(ui: &mut Ui, selected: usize) -> [u32; 2] {
    let nodes = ui.inspect();
    assert!(nodes.iter().any(|n| n.text == "Recent Tabs"));
    assert!(nodes
        .iter()
        .any(|n| n.text == format!("{} of 2", selected + 1)));
    let ids = [1, 2].map(|pos| {
        nodes
            .iter()
            .find(|n| n.label == format!("Same, General, {pos} of 2"))
            .unwrap()
            .id
    });
    let mut batch = Commands::default();
    let mut checked = [None; 2];
    // SAFETY: read scalar selection commands before the next call on this UI.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut batch), 1);
        for i in 0..batch.len {
            let cmd = &*batch.data.add(i);
            if cmd.op == 35 {
                if let Some(index) = ids.iter().position(|id| *id == cmd.id) {
                    checked[index] = Some(cmd.checked != 0);
                }
            }
        }
    }
    assert_eq!(checked, [Some(selected == 0), Some(selected == 1)]);
    ids
}

pub fn click(ui: &mut Ui, id: u32) -> i32 {
    // SAFETY: the UI and empty click payload are live during dispatch.
    unsafe {
        eidos_ui_event(
            ui,
            id,
            0,
            Bytes {
                data: b"".as_ptr(),
                len: 0,
            },
            0,
        )
    }
}
