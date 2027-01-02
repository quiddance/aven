use eidos::{eidos_ui_updates, Commands, Ui};

pub fn target(ui: &Ui, title: &str) -> (u32, u32) {
    let nodes = ui.inspect();
    let heading = nodes.iter().find(|n| n.text == title).unwrap().id;
    let scroll = nodes.iter().find(|n| n.kind == 6).unwrap().id;
    (heading, scroll)
}
pub fn requests(ui: &mut Ui) -> Vec<(u32, u32)> {
    let mut updates = Commands::default();
    let mut scrolls = vec![];
    // SAFETY: copy only scalar fields before calling into the owned UI again.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut updates), 1);
        for i in 0..updates.len {
            let cmd = &*updates.data.add(i);
            assert_ne!(cmd.op, 13, "unexpected focus request");
            assert_ne!(cmd.op, 30, "unexpected intent");
            if cmd.op == 64 {
                scrolls.push((cmd.id, cmd.index));
            }
        }
    }
    scrolls
}
