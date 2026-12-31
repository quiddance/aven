//! A retained native container. The host alone resolves the page key.
use eidos::{signal, style, Align, Element, NativeExtension, Signal, Ui};

struct Page;

impl NativeExtension for Page {
    const NAME: &'static str = "space.aven.page";
    const VERSION: u32 = 1;
    type Properties = u64;
    type Event = ();

    fn encode(key: &u64) -> Vec<u8> {
        key.to_le_bytes().to_vec()
    }

    fn decode_event(_: &[u8]) -> Result<(), String> {
        Err("The page slot does not accept events".into())
    }
}

pub(super) struct Slot {
    pub key: Signal<u64>,
    pub element: Element,
}

impl Slot {
    pub fn publish(&self, key: u64, interrupt: bool) {
        let previous = self.key.get();
        if previous != 0 && (previous != key || interrupt) {
            // A delayed native request targets the wrapper, which can outlive its page.
            self.element.cancel_pending_focus();
        }
        self.key.set(key);
    }
}

pub(super) fn mount(
    ui: &mut Ui,
    commands: impl FnOnce(&mut Ui),
    find: impl FnOnce(&mut Ui),
    shield: Option<impl FnOnce(&mut Ui)>,
) -> Slot {
    let mut page = None;
    ui.stack(style! {grow:1,shrink:1,min_width:0,min_height:0}, |ui| {
        page = Some(native_page(ui));
        let mount_commands = |ui: &mut Ui| {
            let centered = style! {justify_self:Align::Center,align_self:Align::Center,min_width:0,min_height:0};
            ui.column(centered, commands);
        };
        let mount_find = |ui: &mut Ui| {
            // Give the editor spare width even when its intrinsic text is empty.
            ui.row(
                style! {justify_self:Align::Stretch,align_self:Align::Start,min_width:0,min_height:0,justify:eidos::Justify::End},
                |ui| {
                    ui.column(style! {width:360,shrink:1,min_width:0}, find);
                },
            );
        };
        if let Some(shield) = shield {
            mount_find(ui);
            shield(ui);
            mount_commands(ui);
        } else {
            mount_commands(ui);
            mount_find(ui);
        }
    });
    page.expect("synchronous page stack")
}

fn native_page(ui: &mut Ui) -> Slot {
    let key = signal(0);
    let visible = key.clone();
    let properties = key.clone();
    let slot = ui.native::<Page>("", move || properties.get(), |_| {});
    slot.style(|| style! {grow:1, shrink:1, min_width:0, min_height:0});
    slot.visible(move || visible.get() != 0);
    Slot { key, element: slot }
}
