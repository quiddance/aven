use aven_module_kit::{
    eidos::{signal, style, Signal, Ui},
    general_sections, open_keyboard_shortcuts, Appearance, GeneralSection,
};

fn preview(ui: &mut Ui, theme: Signal<Option<Appearance>>) {
    ui.column(style! {gap: 8}, |ui| {
        ui.text(move || match theme.get() {
            Some(Appearance::Light) => "Current appearance: Light",
            Some(Appearance::Dark) => "Current appearance: Dark",
            None => "Checking appearance…",
        }.into());
        let show = signal(false);
        ui.toggle("Show details", show.clone());
        ui.show_when(move || show.get(), |ui| {
            ui.text(|| "This example follows the appearance of the Settings window. Closing this section clears its local state.".into());
        });
    });
}

fn keyboard(ui: &mut Ui, _: Signal<Option<Appearance>>) {
    let open = open_keyboard_shortcuts(ui);
    ui.button("Open Keyboard Shortcuts", open);
}

general_sections![
    GeneralSection {
        id: c"example.appearance",
        title: c"Appearance example",
        build: preview
    },
    GeneralSection {
        id: c"example.keyboard",
        title: c"Navigation example",
        build: keyboard
    },
];
