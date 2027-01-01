//! A retained native container. The host alone resolves the page key.
use aven_sidebar_view::footer::Platform;
use eidos::{
    signal, style, Align, Element, GridPlacement, GridTrack, Justify, Layout, NativeExtension,
    Signal, Style, TrackSize, Ui,
};
use std::rc::Rc;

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
    pub empty: Signal<Option<Empty>>,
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

pub(super) fn page_area() -> Style {
    style! {grid_column: GridPlacement::at(1,2), grid_row: GridPlacement::at(1,1), min_width:0, min_height:0}
}

pub(super) fn mount(
    ui: &mut Ui,
    commands: impl FnOnce(&mut Ui),
    find: impl FnOnce(&mut Ui),
    shield: Option<impl FnOnce(&mut Ui)>,
    send: impl Fn(String) -> bool + 'static,
) -> Slot {
    let mut page = None;
    // Only the actual Find panel should hit-test above the page. An empty
    // full-width alignment row would swallow clicks beside it on AppKit.
    let trailing = GridTrack::minmax(TrackSize::Points(0.), TrackSize::Points(360.));
    let grid = style! {
        grow:1, shrink:1, min_width:0, min_height:0,
        grid_columns:vec![GridTrack::fraction(1.), trailing],
        grid_rows:vec![GridTrack::fraction(1.)]
    };
    ui.grid(grid, |ui| {
        page = Some(native_page(ui, send));
        let mount_commands = |ui: &mut Ui| {
            let mut centered = page_area();
            centered.justify_self = Some(Align::Center);
            centered.align_self = Some(Align::Center);
            ui.column(centered, commands);
        };
        let mount_find = |ui: &mut Ui| {
            let panel = style! {
                grid_column:GridPlacement::at(2,1), grid_row:GridPlacement::at(1,1),
                align_self:Align::Start, min_width:0, min_height:0
            };
            ui.column(panel, find);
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

fn native_page(ui: &mut Ui, send: impl Fn(String) -> bool + 'static) -> Slot {
    let key = signal(0);
    let visible = key.clone();
    let properties = key.clone();
    let slot = ui.native::<Page>("", move || properties.get(), |_| {});
    slot.style(page_area);
    slot.visible(move || visible.get() != 0);
    Slot {
        key,
        element: slot,
        empty: mount_empty(ui, send),
    }
}

#[derive(Clone, PartialEq)]
pub(super) struct Empty {
    pub revision: u64,
    pub token: String,
    pub platform: Platform,
    pub title: String,
    pub width: u16,
}

fn mount_empty(ui: &mut Ui, send: impl Fn(String) -> bool + 'static) -> Signal<Option<Empty>> {
    let current = signal(None::<Empty>);
    let rows = current.clone();
    let active = current.clone();
    let visible = current.clone();
    let send = Rc::new(send);
    let mut area = page_area();
    area.justify_self = Some(Align::Center);
    area.align_self = Some(Align::Center);
    let holder = ui.for_each_keyed_layout(
        Layout::Column,
        area,
        move || rows.get().into_iter().collect(),
        |item| item.revision,
        move |ui, item| {
            let active = active.clone();
            let send = send.clone();
            let data = item.get();
            let revision = data.revision;
            let token = data.token.clone();
            let mut used = false;
            search(ui, data, move || {
                if !used && active.with(|v| v.as_ref().is_some_and(|e| e.revision == revision)) {
                    used = true;
                    send(token.clone());
                }
            });
        },
    );
    holder.visible(move || visible.with(Option::is_some));
    current
}

fn search(ui: &mut Ui, data: Empty, click: impl FnMut() + 'static) {
    const SEARCH: &str = "Search or enter a URL";
    let windows = data.platform == Platform::Windows;
    let width = (data.width - 32).min(520);
    let label = if windows { SEARCH } else { &data.title };
    let text = match (windows, width) {
        (true, 0..=119) => "",
        (true, 120..=239) => "Search",
        _ => label,
    }
    .to_owned();
    let inset = windows && !text.is_empty();
    ui.column(style! {align:Align::Center,gap:8}, |ui| {
        if !windows {
            ui.text(|| "A little room to explore.".into())
                .style(|| style! {font_size:17,font_weight:500});
        }
        let button = ui.button_content(label, click, |ui| {
            if windows {
                #[cfg(target_os = "windows")]
                const FAMILY: &str = "ms-appx:///AvenIcons.ttf#Aven Interface Icons";
                #[cfg(not(target_os = "windows"))]
                const FAMILY: &str = "Aven Interface Icons";
                // Regular magnifyingglass from desktop/icons/aven_font_icons.h.
                ui.decorative_text(|| "\u{F132}".into())
                    .style(|| style! {font_family:FAMILY,font_size:17});
            }
            if !text.is_empty() {
                ui.decorative_text(move || text.clone())
                    .style(|| style! {min_width:0,shrink:1,character_ellipsis:true});
            }
        });
        if windows {
            button.style(move || {
                style! {
                    width:f32::from(width),height:52,min_width:0,padding_x:if inset{16.}else{0.},
                    align:Align::Center,gap:10,justify:if inset{Justify::Start}else{Justify::Center}
                }
            });
        }
    });
}
