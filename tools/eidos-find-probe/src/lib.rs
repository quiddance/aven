//! Synthetic, non-shipping Find surface. Browser decisions belong to its host.
#[cfg(any(test, target_os = "windows"))]
mod browser;
mod presentation;

// The WinUI builder checks the archive before linking a host that sends the
// second environment format. The shipping app does not link this probe.
#[cfg(all(target_os = "windows", feature = "windows-palette"))]
#[no_mangle]
pub static aven_find_windows_palette_v1: u8 = 1;

use aven_find_ui::{Appearance, FindView};
use aven_find_wire::{Delivery, Snapshot};
use eidos::Ui;
#[cfg(test)]
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

pub fn find_view(ui: &mut Ui) {
    mount(ui, false);
}

fn mount(ui: &mut Ui, presented: bool) {
    let active = Rc::new(RefCell::new(Delivery::default()));
    let binding = active.clone();
    let intents = ui.host_intents();
    let appearance = if presented {
        Appearance::Desktop
    } else {
        Appearance::Plain
    };
    let view = FindView::mount(ui, appearance, move |intent| {
        binding
            .borrow()
            .emit(intent, |payload| intents.send(payload))
    });
    ui.on_snapshot(move |bytes| {
        let state: Snapshot = serde_json::from_slice(bytes).map_err(|_| "Invalid Find snapshot")?;
        let (next, state) = active.borrow().prepare(state)?;
        view.apply(state)?;
        active.replace(next);
        Ok(())
    });
}

pub fn surface() -> Ui {
    let mut ui = Ui::new("Find", "space.aven.findprobe", 600., 64.);
    find_view(&mut ui);
    ui
}

#[cfg(feature = "default-factory")]
eidos::app!(surface);

#[cfg(test)]
mod generation_tests;

#[cfg(test)]
mod help_tests;
