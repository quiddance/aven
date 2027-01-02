use eidos::{eidos_ui_updates, Commands, Ui};

// Synthetic peer checks the owner-provided ordering and the actual radio marks.
pub const ENGINES: [(&str, &str); 5] = [
    ("DuckDuckGo", "duckduckgo.com"),
    ("Google", "google.com"),
    ("Microsoft Bing", "bing.com"),
    ("Brave", "search.brave.com"),
    ("Ecosia", "ecosia.org"),
];

pub fn verify(ui: &mut Ui, windows: bool, selected: usize) -> u32 {
    let nodes = ui.inspect();
    assert!(nodes.iter().any(|n| n.text == "Default search engine"));
    assert_eq!(
        nodes.iter().any(|n| n.text == "Choose a search engine"),
        windows
    );
    assert_eq!(nodes.iter().filter(|n| n.kind == 20).count(), ENGINES.len());
    let ids = ENGINES.map(|(name, keyword)| {
        let separator = if windows { "  ·  " } else { "  " };
        let title = format!("{name}{separator}{keyword}");
        nodes
            .iter()
            .find(|n| n.kind == 20 && n.text == title)
            .unwrap()
            .id
    });
    let mut marks = [None; ENGINES.len()];
    let mut commands = Commands::default();
    // SAFETY: copy scalar radio states before calling back into the owned UI.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        for i in 0..commands.len {
            let cmd = &*commands.data.add(i);
            if cmd.op == 42 {
                if let Some(index) = ids.iter().position(|id| *id == cmd.id) {
                    marks[index] = Some(cmd.index);
                }
            }
        }
    }
    for (index, mark) in marks.into_iter().enumerate() {
        assert_eq!(mark, Some(u32::from(index == selected)));
    }
    ids[2]
}
