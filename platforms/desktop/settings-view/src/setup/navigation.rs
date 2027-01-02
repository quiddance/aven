//! Only the full Getting Started owner can advance, skip or save setup.
use super::Page;
use crate::preferences::{Binding, Group};
use aven_desktop_identity::Id;
use eidos::{
    signal, style, Align, ButtonFeedback, ButtonVariant, Color, Element, GridTrack, Justify,
    Orientation, Signal, Ui,
};
use serde::Deserialize;

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct Frame {
    version: u8,
    window: Id,
    session: Id,
    revision: u64,
    style: String,
    page: String,
    is_default: bool,
}

#[derive(Clone, PartialEq)]
struct Navigation {
    mac: bool,
    page: Page,
    is_default: bool,
}

pub struct SetupNavigation(Group<Navigation>);

impl SetupNavigation {
    /// Supply the actual footer width before the action panel's own margins.
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        footer_width: Signal<f32>,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Self::mount_active(
            ui,
            window,
            session,
            footer_width,
            signal(None),
            || true,
            emit,
        )
    }

    pub(crate) fn mount_active(
        ui: &mut Ui,
        window: &str,
        session: &str,
        footer_width: Signal<f32>,
        active: eidos::Signal<Option<u64>>,
        ready: impl Fn() -> bool + 'static,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        let ready = std::rc::Rc::new(ready);
        Group::<Navigation>::mount_with_target(
            ui,
            window,
            session,
            active,
            emit,
            move |ui, navigation, binding| {
                let ready = ready.clone();
                let binding = binding.when(eidos::memo(move || ready()));
                (
                    navigation.footer(ui, &binding, footer_width.clone()),
                    || true,
                )
            },
        )
        .map(Self)
    }

    pub(super) fn matches(&self, page: Page, mac: bool, is_default: bool) -> bool {
        self.0.presented(|nav| (nav.page, nav.mac, nav.is_default)) == Some((page, mac, is_default))
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.0.apply(revision, bytes, |owner, bytes| {
            let frame: Frame = serde_json::from_slice(bytes).ok()?;
            if !owner.matches(frame.version, frame.window, frame.session, frame.revision) {
                return None;
            }
            let page = match frame.page.as_str() {
                "blocking" if !frame.is_default => Page::Blocking,
                "defaultBrowser" => Page::DefaultBrowser,
                "search" if !frame.is_default => Page::Search,
                _ => return None,
            };
            let mac = match frame.style.as_str() {
                "mac" => true,
                "windows" => false,
                _ => return None,
            };
            Some(Navigation {
                mac,
                page,
                is_default: frame.is_default,
            })
        })
    }
}

impl Navigation {
    fn footer(&self, ui: &mut Ui, binding: &Binding, width: Signal<f32>) -> Element {
        let mac = self.mac;
        let (primary, verb) = match self.page {
            Page::Search => ("Save and Continue", "save"),
            Page::DefaultBrowser if !self.is_default => ("Not Now", "next"),
            _ => ("Continue", "next"),
        };
        if mac {
            ui.separator(Orientation::Horizontal);
        }
        let mut keys = None;
        let grid = ui.grid(style! {}, |ui| {
            let back = self.button(ui, binding, "Back", "back", false);
            if mac {
                ui.column(style! {}, |_| {});
            }
            self.button(ui, binding, "Skip Setup", "skip", false);
            let next = self.button(ui, binding, primary, verb, true);
            if mac {
                keys = Some((next, back));
            } else {
                let hint = self.page.windows_title();
                next.button_accessible_hint(move || hint.into());
            }
        });
        if let Some((next, back)) = keys {
            grid.dialog_keys(&next, &back);
            grid.style(|| {
                let auto = GridTrack::default();
                style! {padding_x:26,padding_y:16,gap:12,align:Align::Center,
                grid_columns:vec![auto,GridTrack::fraction(1.),auto,auto]}
            });
        } else {
            grid.style(move || {
                // Onboarding.h measures the outer Grid, not the window or its body.
                let count = if width.get() < 480. { 1 } else { 3 };
                style! {padding_x:16,padding_y:12,gap:10,justify:Justify::Center,
                grid_columns:vec![GridTrack::default();count]}
            });
            // WinUI uses 12 above and 20 below the centered panel.
            ui.column(style! {height:8}, |_| {});
        }
        grid
    }

    fn button(
        &self,
        ui: &mut Ui,
        binding: &Binding,
        title: &'static str,
        verb: &'static str,
        primary: bool,
    ) -> Element {
        let action = binding.clone();
        let live = binding.clone();
        let mac = self.mac;
        let button = ui.button_content(
            title,
            move || action.send("setupNavigation", verb),
            |ui| {
                let label = ui.decorative_text(move || title.into());
                if mac {
                    // OnboardingStyle.paper and graphite on its fixed light surface.
                    label.style(move || {
                        style! {font_size:13,font_weight:600,inset_free_text:true,
                        foreground:if primary {0xfffcf5ffu32}else{0x242629ff}}
                    });
                }
            },
        );
        if mac {
            // OnboardingButtonStyle changes the secondary fill on hover and
            // fades the entire control (including its label) while pressed.
            let hover = Color(if primary { 0x242629ff } else { 0x2426291a });
            button.button_feedback(move || {
                Some(ButtonFeedback {
                    hover,
                    pressed: hover,
                    ..Default::default()
                })
            });
            let state = button.button_state();
            button.style(move || {
                let enabled = live.enabled();
                let input = state.get();
                // OnboardingStyle dims the whole button once, including its content.
                style! {enabled:enabled,button_variant:ButtonVariant::Plain,min_height:36,
                apple_preserve_disabled_content:true,
                padding_x:16,padding_y:0,radius:10,align:Align::Center,justify:Justify::Center,
                background:if primary {0x242629ff}else{0x2426290e},
                border_width:2,border_color:if input.focused {0x1a4ae6ff}else{0},
                opacity:if !enabled {0.36}else if input.pressed {0.75}else{1.}}
            });
        } else {
            button.style(move || {
                style! {enabled:live.enabled(),button_variant:if primary {ButtonVariant::Prominent}else{ButtonVariant::Automatic}}
            });
        }
        button
    }
}
