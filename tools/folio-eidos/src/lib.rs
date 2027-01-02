//! The toolbar owns layout and action availability. Each native host supplies
//! the icon, focus ring and anchored menu for an individual tool.
mod choices;
mod color;
mod context;
mod image;
mod inspector;
mod lines;
mod link_form;
mod navigation;
mod sharing;
mod slider;

use eidos::{signal, style, Justify, NativeExtension, Ui, Wrap};

struct Tool;

impl NativeExtension for Tool {
    const NAME: &'static str = "dev.aven.folio.tool";
    const VERSION: u32 = 1;
    type Properties = [u8; 3];
    type Event = ();

    fn encode(props: &Self::Properties) -> Vec<u8> {
        props.to_vec()
    }

    fn decode_event(bytes: &[u8]) -> Result<(), String> {
        match bytes {
            [1] => Ok(()),
            _ => Err("Expected a tool press".into()),
        }
    }
}

// Stable identifiers map to FolioGroup in the host.
const TOOLS: [&str; 12] = [
    "Pointer",
    "Text",
    "Sticky note",
    "Shapes",
    "Draw",
    "Lines",
    "Grid",
    "Fit all",
    "Undo",
    "Redo",
    "Delete",
    "Media",
];

#[derive(Clone, Copy, PartialEq)]
struct State {
    active: u8,
    snap: bool,
    selected: bool,
    undo: bool,
    redo: bool,
}

impl State {
    fn read(bytes: &[u8]) -> Result<Self, String> {
        let [active @ 0..=5, snap @ 0..=1, selected @ 0..=1, undo @ 0..=1, redo @ 0..=1] = bytes
        else {
            return Err("Invalid Folio toolbar state".into());
        };
        Ok(Self {
            active: *active,
            snap: *snap != 0,
            selected: *selected != 0,
            undo: *undo != 0,
            redo: *redo != 0,
        })
    }

    fn properties(self, id: u8) -> [u8; 3] {
        let active = self.active == id || (id == 6 && self.snap);
        let enabled = match id {
            8 => self.undo,
            9 => self.redo,
            10 => self.selected,
            _ => true,
        };
        [id, active as u8, enabled as u8]
    }
}

fn toolbar() -> Ui {
    let mut ui = Ui::new("Folio", "dev.aven.folio.toolbar", 432., 36.);
    let state = signal(State::read(&[0; 5]).unwrap());
    let incoming = state.clone();
    ui.on_snapshot(move |bytes| {
        incoming.set(State::read(bytes)?);
        Ok(())
    });
    ui.row(style! { gap: 0, wrap: Wrap::Wrap, justify:Justify::Center }, |ui| {
        for id in [0u8, 1, 2, 11, 3, 4, 5, 6, 7, 8, 9, 10] {
            let label = TOOLS[id as usize];
            let read = state.clone();
            let available = state.clone();
            let enabled = state.clone();
            let intents = ui.host_intents();
            ui.native::<Tool>(
                label,
                move || read.get().properties(id),
                move |()| {
                    if available.get().properties(id)[2] == 1 {
                        intents.send([id]);
                    }
                },
            )
            .style(move || style! {width:36, height:36, shrink:0, enabled:enabled.get().properties(id)[2] != 0});
        }
    });
    ui
}

eidos::app!(toolbar);

const ARMOUR_TITLE: &str = "Aven Armour";

#[no_mangle]
pub extern "C" fn aven_lorica_privacy() -> *mut Ui {
    eidos::create_app(|| lorica_ui::privacy_with_title(ARMOUR_TITLE))
}

#[no_mangle]
pub extern "C" fn aven_lorica_page() -> *mut Ui {
    eidos::create_app(|| lorica_ui::page_panel_with_title(ARMOUR_TITLE))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn both_protection_surfaces_use_the_browser_title() {
        for create in [aven_lorica_privacy, aven_lorica_page] {
            let app = create();
            assert!(!app.is_null());
            // SAFETY: This test owns the app on this thread. Copy the title before destroying it.
            let title = unsafe {
                let bytes = eidos::eidos_ui_title(app);
                let title = std::slice::from_raw_parts(bytes.data, bytes.len).to_vec();
                eidos::eidos_ui_destroy(app);
                title
            };
            assert_eq!(title, b"Aven Armour");
        }
    }

    #[test]
    fn state_is_atomic_and_scoped_to_the_selected_group() {
        assert!(State::read(&[0; 4]).is_err());
        assert!(State::read(&[6, 0, 0, 0, 0]).is_err());
        assert!(Tool::decode_event(&[0]).is_err());
        let state = State::read(&[3, 1, 0, 1, 0]).unwrap();
        assert_eq!(state.properties(3), [3, 1, 1]);
        assert_eq!(state.properties(6), [6, 1, 1]);
        assert_eq!(state.properties(8), [8, 0, 1]);
        assert_eq!(state.properties(9), [9, 0, 0]);
        assert_eq!(state.properties(10), [10, 0, 0]);
    }
}
