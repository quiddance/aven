use aven_module_kit::{
    aven_modules,
    eidos::{signal, style, Ui},
    open_keyboard_shortcuts, stateless, AccountStatus, Appearance, HostState, Module, Section,
    ACCOUNT_STATUS, OPEN_SHORTCUTS,
};

fn preview(ui: &mut Ui, state: HostState) {
    ui.column(style! {gap: 8}, |ui| {
        ui.text(move || match state.appearance.get() {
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

fn keyboard(ui: &mut Ui, _: HostState) {
    let open = open_keyboard_shortcuts(ui);
    ui.button("Open Keyboard Shortcuts", open);
}

fn account(ui: &mut Ui, state: HostState) {
    ui.text(move || {
        match state.account.get() {
            None => "Checking account…",
            Some(AccountStatus::Unverified) => "Account unverified",
            Some(AccountStatus::Connected) => "Account connected",
            Some(AccountStatus::NeedsSubscription) => "Subscription inactive",
            Some(AccountStatus::Entitled) => "Subscription active",
            Some(AccountStatus::Closed) => "Account closed",
        }
        .into()
    });
}

aven_modules![
    Module {
        id: c"example.navigation",
        requires: &[c"example.appearance"],
        capabilities: OPEN_SHORTCUTS,
        start: stateless,
        general: &[Section {
            id: c"example.keyboard",
            title: c"Navigation example",
            build: keyboard
        }],
    },
    Module {
        id: c"example.appearance",
        requires: &[],
        capabilities: 0,
        start: stateless,
        general: &[Section {
            id: c"example.appearance",
            title: c"Appearance example",
            build: preview
        }],
    },
    Module {
        id: c"example.account",
        requires: &[],
        capabilities: ACCOUNT_STATUS,
        start: stateless,
        general: &[Section {
            id: c"example.account",
            title: c"Account example",
            build: account
        }],
    },
];
