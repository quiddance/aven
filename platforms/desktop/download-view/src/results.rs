//! The owner determines day boundaries and the reason for empty results.
use super::{filter::Header, Item};
use aven_library_view::{LibraryMessage, RailLayout};
use eidos::{style, Signal, Ui};

pub(super) const ICON: &str = LibraryMessage::Downloads.mac_icon();

pub(super) fn day(ui: &mut Ui, item: Signal<Item>, mac: bool) {
    let present = item.clone();
    ui.show_when(
        move || present.with(|i| i.row.day.is_some()),
        move |ui| {
            let first = item.clone();
            ui.column(style! {}, |_| {}).style(move || {
                style! {
                    height:if !mac {14} else if first.with(|i|i.first){0}else{20}
                }
            });
            ui.column(style! {padding_x:if mac {8}else{10}}, |ui| {
                let value = item.clone();
                let label = ui.text(move || value.with(|i| i.row.day.clone().unwrap_or_default()));
                label.style(|| style! {font_size:12,font_weight:600,secondary_text:true});
                if !mac {
                    label.accessibility_heading(2);
                }
            });
            ui.column(style! {height:if mac {12}else{4}}, |_| {});
        },
    );
}

pub(super) fn empty_state(ui: &mut Ui, header: Header, mac: bool) {
    let layout = if mac {
        RailLayout::Mac
    } else {
        RailLayout::Windows
    };
    LibraryMessage::Downloads.mount(ui, layout, move || {
        header.with(|grant| grant.as_ref().and_then(|g| g.empty))
    });
}
