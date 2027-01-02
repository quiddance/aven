//! A single owner supplies both a scrollable body and stationary actions.
use super::{composition::panel, navigation::Navigation};
use crate::preferences::{Binding, Group};
use aven_desktop_identity::Id;
use eidos::{batch, signal, style, Signal, Ui};

pub(super) trait Content: Clone + PartialEq + 'static {
    const MAC_PADDING: f32 = 32.;
    fn body(&self, ui: &mut Ui, binding: &Binding);
    fn navigation(&self) -> Navigation;
    fn mac(&self) -> bool;
    fn replay(&self) -> bool {
        false
    }
}

pub(super) struct Stage<T: Content> {
    group: Group<T>,
    mode: Option<(bool, bool)>,
    platform: Signal<Option<bool>>,
}

impl<T: Content> Stage<T> {
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        footer_width: Signal<f32>,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        for id in [window, session] {
            Id::try_from(id.to_owned()).ok()?;
        }
        let platform = signal(None);
        let visible = platform.clone();
        let mut group = None;
        ui.column(style! {grow:1,shrink:1,min_height:0,min_width:0}, |ui| {
            panel(ui, platform.clone(), T::MAC_PADDING, |ui| {
                group = Group::<T>::mount_with_target(
                    ui,
                    window,
                    session,
                    signal(None),
                    emit,
                    |ui, stage, binding| {
                        let body = ui.column(style! {gap:16}, |ui| stage.body(ui, &binding));
                        (body, || true)
                    },
                );
            });
            if let Some(view) = &group {
                view.region(ui, move |ui, stage, binding| {
                    stage
                        .navigation()
                        .footer(ui, &binding, footer_width.clone());
                });
            }
        })
        .visible(move || visible.get().is_some());
        Some(Self {
            group: group?,
            mode: None,
            platform,
        })
    }

    pub fn apply(
        &mut self,
        revision: u64,
        bytes: Option<&[u8]>,
        decode: impl FnOnce(&Group<T>, &[u8]) -> Option<T>,
    ) -> bool {
        batch(|| {
            let accepted = self.group.apply(revision, bytes, |owner, bytes| {
                let stage = decode(owner, bytes)?;
                let mode = (stage.mac(), stage.replay());
                if self.mode.is_some_and(|previous| previous != mode) {
                    return None;
                }
                self.mode = Some(mode);
                Some(stage)
            });
            self.platform.set(self.group.presented(Content::mac));
            accepted
        })
    }
}

impl<T: Content> Drop for Stage<T> {
    fn drop(&mut self) {
        self.platform.set(None);
    }
}

pub(super) fn mac_heading(ui: &mut Ui, title: &'static str, detail: &'static str) {
    ui.column(style! {gap:8}, |ui| {
        let heading = ui.text(move || title.into());
        heading.accessibility_heading(1);
        heading.style(|| style! {font_family:"Georgia",font_size:32,foreground:0x242629ff});
        ui.text(move || detail.into())
            .style(|| style! {font_size:13,foreground:0x635e57ff});
    });
}
