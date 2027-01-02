//! One scrollable choice panel and its stationary full-setup footer.
use super::{Page, SetupBlocking, SetupNavigation, SetupSearch};
use crate::default_browser::SetupDefaultBrowser;
use aven_desktop_identity::Id;
use eidos::{batch, signal, style, Justify, Signal, Ui};
use std::rc::Rc;

enum Body {
    Blocking(SetupBlocking),
    DefaultBrowser(SetupDefaultBrowser),
    Search(SetupSearch),
}

impl Body {
    fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        match self {
            Self::Blocking(view) => view.apply(revision, bytes),
            Self::DefaultBrowser(view) => view.apply(revision, bytes),
            Self::Search(view) => view.apply(revision, bytes),
        }
    }

    // Read the child decoders' accepted values, without re-parsing their frames.
    fn presentation(&self) -> Option<(Page, bool, bool)> {
        Some(match self {
            Self::Blocking(view) => (Page::Blocking, view.group.presented(|v| v.mac)?, false),
            Self::DefaultBrowser(view) => {
                let (mac, current) = view.presentation()?;
                (Page::DefaultBrowser, mac, current)
            }
            Self::Search(view) => (Page::Search, view.mac()?, false),
        })
    }
}

pub struct SetupPage {
    body: Body,
    navigation: SetupNavigation,
    mac: Signal<Option<bool>>,
    style: Option<bool>,
}

impl SetupPage {
    /// Mount a single step with two distinct sessions. The host measures the
    /// blocking row inside the scroll body and the footer before its margins.
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        body_session: &str,
        navigation_session: &str,
        page: Page,
        row_width: Signal<f32>,
        footer_width: Signal<f32>,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        if body_session == navigation_session {
            return None;
        }
        for id in [window, body_session, navigation_session] {
            Id::try_from(id.to_owned()).ok()?;
        }
        let active = signal(None);
        let mac = signal(None);
        let visible = mac.clone();
        let platform = mac.clone();
        let top = mac.clone();
        let max = mac.clone();
        let emit = Rc::new(emit);
        let output = emit.clone();
        let send = move |bytes: &[u8]| output(bytes);
        let mut body = None;
        let mut navigation = None;
        ui.column(style! {grow:1,shrink:1,min_height:0,min_width:0}, |ui| {
            ui.scroll(style! {grow:1,shrink:1,min_height:0,min_width:0}, |ui| {
                // Onboarding.h uses 28 above and 16 below its centered panel.
                ui.column(style! {height:12}, |_| {})
                    .visible(move || top.get() == Some(false));
                ui.row(style! {}, |ui| {
                    ui.column(style! {}, |ui| {
                        body = match page {
                            Page::Blocking => SetupBlocking::mount_active(
                                ui,
                                window,
                                body_session,
                                row_width,
                                active.clone(),
                                send,
                            )
                            .map(Body::Blocking),
                            Page::DefaultBrowser => SetupDefaultBrowser::mount_active(
                                ui,
                                window,
                                body_session,
                                active.clone(),
                                send,
                            )
                            .map(Body::DefaultBrowser),
                            Page::Search => SetupSearch::mount_active(
                                ui,
                                window,
                                body_session,
                                active.clone(),
                                send,
                            )
                            .map(Body::Search),
                        };
                    })
                    .style(move || {
                        if max.get() == Some(false) {
                            style! {min_width:0,grow:1,shrink:1,max_width:590}
                        } else {
                            style! {min_width:0,grow:1,shrink:1}
                        }
                    });
                })
                .style(move || {
                    if platform.get() == Some(false) {
                        style! {padding_x:28,padding_y:16,justify:Justify::Center}
                    } else {
                        style! {padding:32}
                    }
                });
            });
            // A radio activation changes its signal immediately. Don't save or
            // leave the page before its observer runs at the end of a batch.
            let ready = match &body {
                Some(Body::Search(view)) => Some(view.ready()),
                _ => None,
            };
            navigation = SetupNavigation::mount_active(
                ui,
                window,
                navigation_session,
                footer_width,
                active,
                move || ready.as_ref().is_none_or(|check| check()),
                move |bytes| emit(bytes),
            );
        })
        .visible(move || visible.get().is_some());
        Some(Self {
            body: body?,
            navigation: navigation?,
            mac,
            style: None,
        })
    }

    pub fn apply(&mut self, revision: u64, body: Option<&[u8]>, navigation: Option<&[u8]>) -> bool {
        batch(|| {
            // Always advance both high-water marks. No partial render may
            // escape even when one transfer is valid and its sibling isn't.
            let body_ok = self.body.apply(revision, body);
            let nav_ok = self.navigation.apply(revision, navigation);
            if body_ok && nav_ok {
                if let Some((page, mac, current)) = self.body.presentation() {
                    if self.style.is_none_or(|previous| previous == mac)
                        && self.navigation.matches(page, mac, current)
                    {
                        self.style = Some(mac);
                        self.mac.set(Some(mac));
                        return true;
                    }
                }
            }
            self.body.apply(0, None);
            self.navigation.apply(0, None);
            self.mac.set(None);
            false
        })
    }
}

impl Drop for SetupPage {
    fn drop(&mut self) {
        self.mac.set(None);
    }
}
