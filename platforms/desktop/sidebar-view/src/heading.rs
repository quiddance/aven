//! Current Space disclosure. The owner supplies the visible name and icon and
//! revalidates the presentation before changing the pinned rows.
use crate::footer::{catalog_icon, valid, Platform, Space};
use aven_sidebar_ui::Id;
use eidos::{effect, signal, style, Align, ButtonVariant, Signal, Ui};
use std::{
    cell::Cell,
    rc::{Rc, Weak},
};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Heading {
    pub window: String,
    pub presentation: String,
    pub platform: Platform,
    pub space: Space,
    pub collapsed: bool,
    pub enabled: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Toggle {
    pub window: String,
    pub presentation: String,
    pub space: String,
    /// State observed when the owner issued this presentation.
    pub collapsed: bool,
}

impl Toggle {
    /// Same scoped envelope as the sidebar rows. The owner checks the observed state.
    pub fn wire(&self) -> Vec<u8> {
        super::wire(
            &self.window,
            &self.space,
            &self.presentation,
            if self.collapsed { "pins|1" } else { "pins|0" },
        )
    }
}

impl Heading {
    fn valid(&self) -> bool {
        [&self.window, &self.presentation, &self.space.id]
            .into_iter()
            .all(|id| Id::try_from(id.clone()).is_ok())
            && valid(&self.space.label)
            && valid(&self.space.icon)
    }

    fn help(&self) -> &'static str {
        match (self.platform, self.collapsed) {
            (Platform::Mac, true) => "Expand Pinned Tabs",
            (Platform::Mac, false) => "Collapse Pinned Tabs",
            (Platform::Windows, true) => "Show pinned tabs",
            (Platform::Windows, false) => "Hide pinned tabs",
        }
    }
}

#[derive(Clone, PartialEq)]
struct Mount {
    generation: u64,
    heading: Heading,
    used: bool,
}

fn render(
    ui: &mut Ui,
    mount: Signal<Mount>,
    current: Signal<Option<Mount>>,
    emit: Weak<dyn Fn(Toggle)>,
) {
    let show = signal(false);
    let click = mount.clone();
    let title = mount.clone();
    let symbol = mount.clone();
    let reveal = show.clone();
    let label = mount.with(|m| m.heading.space.label.clone());
    let gap = mount.with(|m| match m.heading.platform {
        Platform::Mac => 8.,
        Platform::Windows => 11.,
    });
    let toggle = move || {
        let mut active = click.get();
        if active.used || !active.heading.enabled || !current.with(|m| m.as_ref() == Some(&active))
        {
            return;
        }
        let Some(emit) = emit.upgrade() else { return };
        active.used = true;
        current.set(Some(active.clone()));
        let h = active.heading;
        emit(Toggle {
            window: h.window,
            presentation: h.presentation,
            space: h.space.id,
            collapsed: h.collapsed,
        });
    };
    let button = ui.button_content(label, toggle, |ui| {
        ui.column(style! {width:16,shrink:0,align:Align::Center}, |ui| {
            // Regular chevron.right and chevron.down in desktop/icons/aven_font_icons.h.
            catalog_icon(ui, move || symbol.with(|m| {
                if !reveal.get() {
                    m.heading.space.icon.clone()
                } else if m.heading.collapsed {
                    "\u{F063}".into()
                } else {
                    "\u{F05D}".into()
                }
            }), 15.);
        });
        ui.decorative_text(move || title.with(|m| m.heading.space.label.clone()))
            .style(|| style! {font_weight:600,font_size:12,grow:1,shrink:1,min_width:0,character_ellipsis:true});
    });
    let state = button.button_state();
    effect(move || {
        let input = state.get();
        show.set(input.focused || input.hovered);
    });
    button.automation_id("space-pins-disclosure");
    let name = mount.clone();
    button.button_accessible_label(move || name.with(|m| m.heading.space.label.clone()));
    let details = mount.clone();
    button.accessible_details(move || {
        details.with(|m| {
            let value = if m.heading.collapsed {
                "Collapsed"
            } else {
                "Expanded"
            };
            (value.into(), m.heading.help().into())
        })
    });
    let help = mount.clone();
    button.tooltip(move || help.with(|m| m.heading.help().into()));
    button.style(move || {
        let enabled = mount.with(|m| m.heading.enabled && !m.used);
        style! {
            height:28, shrink:0, min_width:0, gap:gap, padding_x:10, padding_y:0,
            align:Align::Center, button_variant:ButtonVariant::Plain, enabled:enabled
        }
    });
}

pub struct HeadingView {
    current: Signal<Option<Mount>>,
    generation: Cell<u64>,
    _emit: Rc<dyn Fn(Toggle)>,
}

impl HeadingView {
    pub fn mount(ui: &mut Ui, emit: impl Fn(Toggle) + 'static) -> Self {
        let current = signal(None::<Mount>);
        let source = current.clone();
        let active = current.clone();
        let emit: Rc<dyn Fn(Toggle)> = Rc::new(emit);
        let send = Rc::downgrade(&emit);
        ui.for_each_keyed(
            move || source.get().into_iter().collect(),
            |m| m.generation,
            move |ui, mount| render(ui, mount, active.clone(), send.clone()),
        );
        Self {
            current,
            generation: Cell::new(0),
            _emit: emit,
        }
    }

    pub(super) fn matches(&self, heading: &Heading) -> bool {
        self.current.with(|m| {
            m.as_ref()
                .is_some_and(|active| !active.used && &active.heading == heading)
        })
    }

    /// A new grant or a new toggle requires a fresh presentation from the owner.
    pub fn apply(&self, heading: Option<Heading>) -> bool {
        let Some(heading) = heading.filter(Heading::valid) else {
            self.current.set(None);
            return false;
        };
        let used = self.current.with(|active| {
            active.as_ref().and_then(|m| {
                let h = &m.heading;
                (h.window == heading.window
                    && h.space.id == heading.space.id
                    && h.platform == heading.platform
                    && h.presentation == heading.presentation)
                    .then_some(m.used)
            })
        });
        if used.is_none() {
            self.generation.set(
                self.generation
                    .get()
                    .checked_add(1)
                    .expect("heading generation exhausted"),
            );
        }
        self.current.set(Some(Mount {
            generation: self.generation.get(),
            heading,
            used: used.unwrap_or(false),
        }));
        true
    }
}

impl Drop for HeadingView {
    fn drop(&mut self) {
        self.current.set(None);
    }
}
