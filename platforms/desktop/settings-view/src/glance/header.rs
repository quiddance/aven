//! One delivery for the Glance profile badge, owner-authorized address and destinations.
use super::{Glance, Host};
use crate::{preferences::Object, profiles::valid_text};
use aven_address_view::AddressView;
use aven_desktop_identity::Id;
use eidos::{batch, signal, style, Align, Signal, Ui};
use serde::Deserialize;
use serde_json::value::RawValue;
use std::{cell::RefCell, rc::Rc};

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Header<'a> {
    version: u8,
    session: Id,
    revision: u64,
    profile: String,
    can_edit: bool,
    #[serde(borrow)]
    address: &'a RawValue,
    #[serde(borrow)]
    promotion: &'a RawValue,
}

struct Controls {
    address: AddressView,
    promotion: Glance,
    revision: u64,
    profile: Signal<String>,
    editable: Signal<bool>,
}

impl Controls {
    fn clear(&mut self) {
        self.profile.set(String::new());
        self.editable.set(false);
        self.address.apply(self.revision, self.revision, None);
        self.promotion.0.clear();
    }

    fn update(&mut self, frame: Header, mac: bool) -> bool {
        let rev = self.revision;
        // Change the address context on every delivery. Never retarget a queued
        // click to the next page, even with an identical displayed label.
        if !self
            .address
            .apply(rev, rev, Some(frame.address.get().as_bytes()))
        {
            return false;
        }
        if !self
            .promotion
            .apply_for(rev, Some(frame.promotion.get().as_bytes()), Some(mac))
        {
            return false;
        }
        self.profile.set(frame.profile);
        self.editable.set(frame.can_edit);
        true
    }
}

pub struct GlanceHeader {
    controls: Rc<RefCell<Option<Controls>>>,
    session: Id,
    mac: bool,
}

impl GlanceHeader {
    pub fn mount(
        ui: &mut Ui,
        host: Host,
        window: &str,
        session: &str,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        let id = Id::try_from(session.to_owned()).ok()?;
        Id::try_from(window.to_owned()).ok()?;
        let mac = matches!(host, Host::Mac);
        let controls = Rc::new(RefCell::new(None::<Controls>));
        let weak = Rc::downgrade(&controls);
        let send = Rc::new(move |edit: bool, bytes: &[u8]| {
            let Some(live) = weak.upgrade() else { return };
            let mut live = live.borrow_mut();
            let Some(view) = live.as_mut() else { return };
            if view.profile.with(String::is_empty) || (edit && !view.editable.get()) {
                return;
            }
            batch(|| view.clear());
            drop(live);
            emit(bytes);
        });
        let profile = signal(String::new());
        let editable = signal(false);
        let label = profile.clone();
        let visible = profile.clone();
        let enabled = editable.clone();
        let mut address = None;
        let mut promotion = None;
        ui.row(
            style! {gap:8,align:Align::Center,height:if mac{40}else{32},min_width:0},
            |ui| {
                ui.text(move || label.get()).style(move || style! {
                    max_width:if mac{70}else{96},font_size:if mac{11}else{13},character_ellipsis:true
            });
                let edit = send.clone();
                ui.column(style! {}, |ui| {
                    address = AddressView::mount(ui, host, window, move |bytes| edit(true, bytes));
                })
                .style(move || style! {grow:1,shrink:1,min_width:0,enabled:enabled.get()});
                promotion = Glance::mount(ui, session, move |bytes| send(false, bytes));
            },
        )
        .visible(move || !visible.with(String::is_empty));
        *controls.borrow_mut() = Some(Controls {
            address: address?,
            promotion: promotion?,
            revision: 0,
            profile,
            editable,
        });
        Some(Self {
            controls,
            session: id,
            mac,
        })
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        let mut controls = self.controls.borrow_mut();
        let view = controls.as_mut().expect("mounted controls");
        if revision <= view.revision {
            return false;
        }
        view.revision = revision;
        batch(|| {
            let accepted = bytes
                .filter(|data| data.len() <= 256 * 1024)
                .and_then(|data| serde_json::from_slice::<Object<Header>>(data).ok())
                .is_some_and(|Object(frame)| {
                    frame.version == 1
                        && frame.session == self.session
                        && frame.revision == revision
                        && valid_text(&frame.profile, 4096)
                        && view.update(frame, self.mac)
                });
            if !accepted {
                view.clear();
            }
            accepted
        })
    }
}

impl Drop for GlanceHeader {
    fn drop(&mut self) {
        batch(|| {
            if let Some(mut controls) = self.controls.borrow_mut().take() {
                controls.clear();
            }
        });
    }
}
