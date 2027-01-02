//! A single native menu per Library row, opened by secondary activation or the trailing button.
use super::{Controls, Item};
use eidos::{style, Align, ButtonVariant, Element, Justify, Menu, MenuItem, Signal, Ui};
use std::{cell::OnceCell, rc::Rc};

type Opening = OnceCell<(Menu<(u64, String)>, Element)>;

// Both SDK handles are weak. The context target exists only after building its children.
pub(super) struct Actions {
    opening: Rc<Opening>,
    button: Element,
}

impl Controls {
    pub(super) fn actions_button(&self, ui: &mut Ui, item: Signal<Item>) -> Actions {
        let mac = self.host.mac();
        let name = item.with(|i| format!("Actions for {}", i.row.title));
        let tooltip = if mac {
            "Download Actions".into()
        } else {
            name.clone()
        };
        let opening = Rc::new(Opening::new());
        let show = opening.clone();
        let button = ui.button_content(
            name,
            move || {
                if let Some((menu, anchor)) = show.get() {
                    let _ = menu.show(anchor);
                }
            },
            |ui| {
                #[cfg(target_vendor = "apple")]
                if mac {
                    ui.required_template_icon("ellipsis", "");
                    return;
                }
                ui.decorative_text(|| "\u{E712}".into()).style(|| {
                    style! {
                        font_family:"ms-appx:///AvenIcons.ttf#Aven Interface Icons",
                        font_size:14, secondary_text:true
                    }
                });
            },
        );
        button.tooltip(move || tooltip.clone());
        let active = self.active.clone();
        button.style(move || {
            style! {
                width:28,height:28,align:Align::Center,justify:Justify::Center,
                padding:0,button_variant:ButtonVariant::Plain,
                enabled:active.get()==Some(item.with(|i| i.revision))
            }
        });
        Actions { opening, button }
    }
}

impl Actions {
    pub(super) fn attach(self, ui: &mut Ui, row: &Element, item: Signal<Item>, controls: Controls) {
        let read = item.clone();
        let active = controls.active.clone();
        let menu = ui.context_menu(
            row,
            move || {
                read.with(|i| {
                    let mut items = Vec::new();
                    for choice in &i.row.menu {
                        if choice.action == "remove" && !items.is_empty() {
                            items.push(MenuItem::Separator);
                        }
                        items.push(MenuItem::Action {
                            // A fresh token must invalidate even an identical open native menu.
                            key: (i.revision, choice.action.clone()),
                            label: choice.label.clone(),
                            enabled: choice.enabled && active.get() == Some(i.revision),
                            checked: None,
                        });
                    }
                    items
                })
            },
            move |(revision, action)| {
                let i = item.get();
                if i.revision == revision {
                    controls.send(&i, &format!("menu.{action}"));
                }
            },
        );
        let _ = self.opening.set((menu, self.button));
    }
}
