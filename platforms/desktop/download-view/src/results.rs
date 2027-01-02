//! The owner determines day boundaries and the reason for empty results.
use super::{filter::Header, frame::Empty, Item};
use eidos::{style, Align, Signal, Ui};

pub(super) const ICON: &str = "arrow.down.circle";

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
    let reason = move || header.with(|grant| grant.as_ref().and_then(|g| g.empty));
    let visible = reason.clone();
    ui.show_when(
        move || visible().is_some(),
        move |ui| {
            ui.column(style! {height:80}, |_| {});
            ui.column(style! {align:Align::Center,gap:8}, |ui| {
                #[cfg(target_vendor = "apple")]
                if mac {
                    ui.required_template_icon(ICON, "").style(|| {
                        style! {
                            width:48,height:48,font_size:48,font_weight:700,secondary_text:true
                        }
                    });
                }
                if !mac {
                    ui.decorative_text(|| "\u{F009}".into()).style(|| {
                        style! {
                            font_family:"ms-appx:///AvenIcons.ttf#Aven Interface Icons",
                            font_size:30,secondary_text:true
                        }
                    });
                }
                let title = reason.clone();
                let heading = ui.text(move || match title() {
                    Some(Empty::Downloads) => "No Downloads Yet".into(),
                    Some(Empty::Matches) => "No Matches".into(),
                    None => String::new(),
                });
                heading.style(|| style! {font_size:16,font_weight:600});
                heading.center_text();
                if !mac {
                    heading.windows_live_polite();
                }
                let text = reason.clone();
                let detail = ui.text(move || match text() {
                    Some(Empty::Downloads) => "Your downloaded files will appear here.".into(),
                    Some(Empty::Matches) => "Try another name, source, or filter.".into(),
                    None => String::new(),
                });
                detail.style(|| style! {font_size:12,secondary_text:true});
                detail.center_text();
            });
        },
    );
}
