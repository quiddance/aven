use eidos::{eidos_ui_event, eidos_ui_updates, Bytes, Commands, Ui};

pub fn switches(ui: &mut Ui, values: [bool; 2], enabled: [bool; 2]) -> [u32; 2] {
    named_switches(
        ui,
        "Startup",
        [
            "Restore browsing windows when Aven opens",
            "Warn before quitting",
        ],
        values,
        enabled,
    )
}

pub fn named_switches(
    ui: &mut Ui,
    heading: &str,
    labels: [&str; 2],
    values: [bool; 2],
    enabled: [bool; 2],
) -> [u32; 2] {
    let nodes = ui.inspect();
    assert!(nodes.iter().any(|n| n.text == heading));
    let ids = labels.map(|label| {
        assert!(nodes.iter().any(|n| n.text == label));
        nodes
            .iter()
            .find(|n| n.label == label && n.kind == 11)
            .unwrap()
            .id
    });
    let mut batch = Commands::default();
    let mut checked = [None; 2];
    let mut live = [None; 2];
    // SAFETY: copy scalar switch properties before any further call on this UI.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut batch), 1);
        for i in 0..batch.len {
            let cmd = &*batch.data.add(i);
            if let Some(index) = ids.iter().position(|id| *id == cmd.id) {
                if cmd.op == 0 || cmd.op == 3 {
                    checked[index] = Some(cmd.checked != 0);
                }
                if cmd.appearance.mask & (1 << 7) != 0 {
                    live[index] = Some(cmd.appearance.enabled != 0);
                }
            }
        }
    }
    assert_eq!(checked, values.map(Some));
    assert_eq!(live, enabled.map(Some));
    ids
}

pub fn toggle(ui: &mut Ui, id: u32, value: bool) -> bool {
    // SAFETY: synchronous checked-value event on this owned UI with no text.
    unsafe { eidos_ui_event(ui, id, 2, Bytes::default(), u8::from(value)) == 1 }
}
