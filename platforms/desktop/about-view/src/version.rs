use super::{About, Controls, CopyOutcome, CopyRequest, Host, Presentation, COPYRIGHT};
use eidos::{signal, style, Align, Element, Signal, SystemRequest, Ui};
use std::cell::{Cell, OnceCell, RefCell};
use std::rc::Rc;

#[derive(Default)]
struct Owner {
    model: RefCell<About>,
    pending: Cell<Option<SystemRequest>>,
}

impl Owner {
    fn cancel(&self) {
        // Revoke immediately, even when a batch defers keyed scope disposal.
        if let Some(request) = self.pending.take() {
            request.cancel();
        }
    }
}

struct Target {
    owner: Rc<Owner>,
    button: OnceCell<Element>,
    status: Signal<&'static str>,
}

impl Target {
    fn complete(&self, request: &CopyRequest, outcome: CopyOutcome) {
        if !self
            .owner
            .model
            .borrow_mut()
            .complete_copy(request, outcome)
        {
            return;
        }
        self.owner.pending.take();
        let message = outcome.status();
        self.status.set(message);
        // Equal status strings may coalesce. Each accepted result still announces.
        self.button
            .get()
            .expect("mounted copy button")
            .windows_announce_polite(message);
    }
}

fn windows(ui: &mut Ui, shown: Presentation, owner: Rc<Owner>) {
    let versions = shown.details().versions.clone();
    let info = ui.selectable_text(move || versions.clone());
    info.style(|| style! {font_size:15});
    info.center_text();
    let system = ui.system();
    let status = signal("");
    let target = Rc::new(Target {
        owner,
        status: status.clone(),
        button: OnceCell::new(),
    });
    let live = target.clone();
    let label = shown.details().copy_label().expect("Windows copy label");
    let button = ui.button(label, move || {
        let Some(request) = live.owner.model.borrow_mut().begin_copy(&shown) else {
            return;
        };
        let recipient = Rc::downgrade(&live);
        let reply = request.clone();
        match system.windows_select_all_and_copy(&info, move |result| {
            if let Some(target) = recipient.upgrade() {
                target.complete(
                    &reply,
                    if result.is_ok() {
                        CopyOutcome::Copied
                    } else {
                        CopyOutcome::Failed
                    },
                );
            }
        }) {
            Ok(service) => live.owner.pending.set(Some(service)),
            Err(_) => live.complete(&request, CopyOutcome::Failed),
        }
    });
    target.button.set(button).unwrap_or_else(|_| unreachable!());
    ui.selectable_text(move || status.get().into())
        .style(|| style! {font_size:15});
}

fn mac(ui: &mut Ui, shown: &Presentation) {
    let (app, engine) = shown
        .details()
        .versions
        .split_once('\n')
        .expect("two Mac version lines");
    let (app, engine) = (app.to_owned(), engine.to_owned());
    ui.column(style! {align:Align::Center,gap:4}, |ui| {
        let app = ui.selectable_text(move || app.clone());
        app.center_text();
        app.style(|| style! {font_size:13});
        let engine = ui.selectable_text(move || engine.clone());
        engine.center_text();
        engine.style(|| style! {font_size:13, secondary_text:true});
    });
}

#[derive(Clone)]
struct Block {
    generation: u64,
    shown: Presentation,
}

impl PartialEq for Block {
    fn eq(&self, other: &Self) -> bool {
        self.generation == other.generation
    }
}

/// Inactive version and copyright slot. The surrounding native About window
/// owns its artwork, title, navigation and auxiliary actions.
pub struct VersionView {
    generation: u64,
    owner: Rc<Owner>,
    blocks: Signal<Vec<Block>>,
}

impl VersionView {
    pub fn mount(ui: &mut Ui) -> Self {
        let owner = Rc::new(Owner::default());
        let current = owner.clone();
        let blocks = signal(Vec::<Block>::new());
        let rows = blocks.clone();
        ui.for_each_keyed(
            move || rows.get(),
            |block| block.generation,
            move |ui, row| {
                let shown = row.get().shown;
                let windows_host = matches!(shown.details().controls, Controls::Windows);
                let gap = if windows_host { 12. } else { 20. };
                ui.column(style! {align:Align::Center,gap:gap}, |ui| {
                    if windows_host {
                        windows(ui, shown, current.clone());
                    } else {
                        mac(ui, &shown);
                    }
                    let copyright = ui.selectable_text(|| COPYRIGHT.into());
                    if !windows_host {
                        copyright.center_text();
                    }
                    copyright.style(move || {
                        if windows_host {
                            style! {font_size:15,align_self:Align::Stretch}
                        } else {
                            style! {font_size:13}
                        }
                    });
                });
            },
        );
        Self {
            generation: 0,
            owner,
            blocks,
        }
    }

    /// Only replace the block for a new presentation, never just to raise an existing window.
    pub fn present(&mut self, host: Host<'_>) -> Option<Presentation> {
        let Some(generation) = self.generation.checked_add(1) else {
            self.clear();
            return None;
        };
        self.generation = generation;
        self.owner.cancel();
        let shown = self.owner.model.borrow_mut().present(host);
        self.blocks.set(
            shown
                .iter()
                .cloned()
                .map(|shown| Block { generation, shown })
                .collect(),
        );
        shown
    }

    pub fn clear(&mut self) {
        self.owner.cancel();
        self.owner.model.borrow_mut().clear();
        self.blocks.set(Vec::new());
    }
}

impl Drop for VersionView {
    fn drop(&mut self) {
        self.clear();
    }
}
