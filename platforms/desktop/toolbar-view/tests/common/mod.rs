use aven_toolbar_view::{Host, ToolbarView};
use eidos::{eidos_ui_event, style, Bytes, Ui};
use std::{cell::RefCell, rc::Rc};

pub type Events = Rc<RefCell<Vec<Vec<u8>>>>;

pub fn mount(host: Host, window: &str) -> Option<(Ui, ToolbarView, Events)> {
    let mut ui = Ui::new("Toolbar", "space.aven.component", 600., 100.);
    let events = Events::default();
    let output = events.clone();
    let view = ToolbarView::mount(
        &mut ui,
        host,
        window,
        move |bytes| output.borrow_mut().push(bytes.to_vec()),
        |ui, slots| {
            match host {
                Host::Mac => ui.column(style! {}, |ui| {
                    ui.row(style! {}, |ui| slots.navigation(ui));
                    slots.address(ui);
                }),
                Host::Windows => ui.row(style! {}, |ui| {
                    slots.navigation(ui);
                    slots.address(ui);
                }),
            };
        },
    )?;
    ui.on_snapshot(|_| Ok(()));
    Some((ui, view, events))
}

pub fn click(ui: &mut Ui, id: u32) {
    // SAFETY: empty click payload and synthetic UI live through synchronous dispatch.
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
        );
    }
}
