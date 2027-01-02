//! Isolated pane preview only. The Eidos ring is passive, but the styled
//! container cannot yet pass pointer input through to a native page.
use aven_toolbar_view::Host;
use eidos::{signal, style, Align, Color, Position, Progress, ProgressOptions, Signal, Ui};
use std::num::NonZeroU64;

#[derive(Clone, Copy, PartialEq)]
struct Badge {
    generation: u64,
    first: u64,
    progress: Progress,
}

/// The owner supplies the current pane's approved state. Pending navigations
/// must not reuse the last document's estimate. Use zero for unknown progress.
pub enum LoadState {
    Hidden,
    Loading(f64),
    Stopped,
}

pub struct PageLoadingIndicator {
    generation: u64,
    page: Option<NonZeroU64>,
    latest: u64,
    badge: Signal<Option<Badge>>,
}

impl PageLoadingIndicator {
    /// One synthetic root represents one pane. Supply its native window
    /// background color, updated on appearance changes.
    pub fn mount(ui: &mut Ui, host: Host, background: Signal<Color>) -> Self {
        let badge = signal(None::<Badge>);
        let current = badge.clone();
        let viewport = ui.viewport();
        let palette = ui.windows_palette();
        let windows = matches!(host, Host::Windows);
        let holder = ui.for_each_keyed(
            move || {
                if windows {
                    let size = viewport.get();
                    if size.width < 56. || size.height < 56. {
                        return vec![];
                    }
                }
                current.get().into_iter().collect()
            },
            |state| (state.generation, state.first),
            move |ui, state| {
                let surface = ui.stack(style! {}, |ui| {
                    let environment = ui.environment();
                    ui.progress_ring_with_options("Loading page", move || ProgressOptions {
                        progress: state.get().progress,
                        decorative: false,
                        animate_indeterminate: environment.get().and_then(|e| e.reduced_motion)
                            == Some(false),
                    })
                    .style(|| style! {width:18, height:18});
                });
                let background = background.clone();
                let palette = palette.clone();
                surface.style(move || {
                    let fill = palette
                        .get()
                        .filter(|_| windows)
                        .map(|p| p.background)
                        .unwrap_or_else(|| background.get());
                    style! {
                        width:36, height:36, radius:18, background:fill,
                        align:Align::Center, justify_items:Align::Center
                    }
                });
            },
        );
        holder.style(|| style! {position:Position::Absolute,right:16,top:16});
        Self {
            generation: 0,
            page: None,
            latest: 0,
            badge,
        }
    }

    /// Use a strictly increasing generation even when reloading the same page.
    /// A conflicting page retires this generation until the next binding.
    pub fn bind(&mut self, generation: u64, page: Option<NonZeroU64>) -> bool {
        if generation == 0 || generation < self.generation {
            return false;
        }
        if generation == self.generation {
            if self.page != page {
                self.retire();
            }
            return false;
        }
        self.retire();
        self.generation = generation;
        self.page = page;
        self.latest = 0;
        true
    }

    /// Revisions order observations within a single page navigation.
    pub fn update(
        &mut self,
        generation: u64,
        page: NonZeroU64,
        revision: u64,
        state: LoadState,
    ) -> bool {
        if generation != self.generation || self.page.is_none() {
            return false;
        }
        if self.page != Some(page) {
            self.retire();
            return false;
        }
        if revision <= self.latest {
            return false;
        }
        self.latest = revision;
        match state {
            LoadState::Stopped => self.retire(),
            LoadState::Hidden => self.badge.set(None),
            LoadState::Loading(value) => {
                let progress = if value.is_finite() && value > 0. && value < 1. {
                    Progress::Fraction(value)
                } else {
                    Progress::Indeterminate
                };
                let first = self.badge.get().map_or(revision, |old| old.first);
                self.badge.set(Some(Badge {
                    generation,
                    first,
                    progress,
                }));
            }
        }
        true
    }

    fn retire(&mut self) {
        self.page = None;
        self.badge.set(None);
    }
}

impl Drop for PageLoadingIndicator {
    fn drop(&mut self) {
        self.retire();
    }
}
