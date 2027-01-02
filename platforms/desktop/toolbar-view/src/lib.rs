//! Inactive toolbar composition. Both areas belong to one window and selection.
use aven_address_view::AddressView;
pub use aven_address_view::Host;
use aven_desktop_identity::Id;
use aven_nav_view::NavigationView;
use eidos::{batch, Ui};
use serde::Deserialize;
use serde_json::value::RawValue;
use std::{cell::Cell, rc::Rc};

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame<'a> {
    version: u8,
    window: Id,
    revision: u64,
    page: u64,
    #[serde(borrow)]
    address: &'a RawValue,
    #[serde(borrow)]
    navigation: &'a RawValue,
}

#[derive(Deserialize)]
struct Token {
    token: Id,
}

fn token(raw: &RawValue) -> Option<Id> {
    serde_json::from_str::<Token>(raw.get())
        .ok()
        .map(|v| v.token)
}

type Emit = Rc<dyn Fn(&[u8])>;

/// Place each component once in the same synchronous Eidos root build.
pub struct Slots<'a> {
    host: Host,
    window: &'a str,
    emit: Emit,
    address: Option<AddressView>,
    navigation: Option<NavigationView>,
}

impl Slots<'_> {
    pub fn address(&mut self, ui: &mut Ui) {
        if self.address.is_none() {
            let emit = self.emit.clone();
            self.address = AddressView::mount(ui, self.host, self.window, move |bytes| emit(bytes));
        }
    }

    pub fn navigation(&mut self, ui: &mut Ui) {
        if self.navigation.is_none() {
            let emit = self.emit.clone();
            self.navigation = NavigationView::mount(ui, self.window, move |bytes| emit(bytes));
        }
    }
}

pub struct ToolbarView {
    window: Id,
    address: AddressView,
    navigation: NavigationView,
    active: Rc<Cell<bool>>,
    revision: u64,
    page: u64,
    accepted_mode: Option<(u64, bool)>,
    tokens: Vec<Id>,
}

impl ToolbarView {
    pub fn mount(
        ui: &mut Ui,
        host: Host,
        window: &str,
        emit: impl Fn(&[u8]) + 'static,
        place: impl FnOnce(&mut Ui, &mut Slots<'_>),
    ) -> Option<Self> {
        let owner = Id::try_from(window.to_owned()).ok()?;
        let active = Rc::new(Cell::new(false));
        let live = active.clone();
        let mut slots = Slots {
            host,
            window,
            emit: Rc::new(move |bytes| {
                if live.replace(false) {
                    emit(bytes);
                }
            }),
            address: None,
            navigation: None,
        };
        place(ui, &mut slots);
        Some(Self {
            window: owner,
            address: slots.address?,
            navigation: slots.navigation?,
            active,
            revision: 0,
            page: 0,
            accepted_mode: None,
            tokens: Vec::new(),
        })
    }

    /// Page identity and navigation availability, including address-only selections.
    pub fn last_selection(&self) -> Option<(u64, bool)> {
        self.accepted_mode
    }

    /// The last accepted navigation page, even after a click consumed its actions.
    /// Address-only presentations have no page to host Find.
    pub fn last_navigation_page(&self) -> Option<u64> {
        self.accepted_mode
            .and_then(|(page, navigation)| navigation.then_some(page))
    }

    /// Every failure revokes both slots. Explicit null navigation keeps the address available.
    pub fn apply(&mut self, bytes: Option<&[u8]>) -> bool {
        self.active.set(false);
        batch(|| {
            let accepted = bytes
                .filter(|b| b.len() <= 1 << 20 && b.trim_ascii_start().starts_with(b"{"))
                .and_then(|b| serde_json::from_slice::<Frame>(b).ok())
                .is_some_and(|frame| self.update(frame));
            if !accepted {
                self.address.apply(self.revision, self.page, None);
                self.navigation.apply(self.revision, self.page, None);
            }
            self.active.set(accepted);
            accepted
        })
    }

    fn update(&mut self, frame: Frame<'_>) -> bool {
        if frame.window != self.window || frame.revision <= self.revision {
            return false;
        }
        self.revision = frame.revision;
        let has_navigation = frame.navigation.get() != "null";
        if frame.version != 1
            || frame.page == 0
            || frame.page < self.page
            || self.accepted_mode == Some((frame.page, !has_navigation))
        {
            return false;
        }
        self.page = frame.page;
        // A failed new page raises the replay floor but cannot establish a mode.
        // Keep nested bytes intact for the component validators, including duplicate keys.
        let Some(address) = token(frame.address) else {
            return false;
        };
        let mut tokens = vec![address];
        if has_navigation {
            let Some(navigation) = token(frame.navigation) else {
                return false;
            };
            if tokens.contains(&navigation) {
                return false;
            }
            tokens.push(navigation);
        }
        if tokens.iter().any(|id| self.tokens.contains(id)) {
            return false;
        }
        if !self.address.apply(
            self.revision,
            self.page,
            Some(frame.address.get().as_bytes()),
        ) {
            return false;
        }
        let navigation = has_navigation.then(|| frame.navigation.get().as_bytes());
        if self.navigation.apply(self.revision, self.page, navigation) != has_navigation {
            return false;
        }
        self.accepted_mode = Some((frame.page, has_navigation));
        self.tokens = tokens;
        true
    }
}

impl Drop for ToolbarView {
    fn drop(&mut self) {
        self.active.set(false);
    }
}
