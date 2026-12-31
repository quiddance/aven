use super::{About, Controls, CopyOutcome, CopyRequest, Host, Presentation, COPYRIGHT};
use eidos::{signal, style, Align, Element, Signal, Ui};
use std::cell::{OnceCell, RefCell};
use std::rc::{Rc, Weak};

type Deliver = Rc<dyn Fn(CopyDelivery)>;

// The mounted button owns this target. A host callback cannot keep it alive.
struct Target {
    model: Rc<RefCell<About>>,
    button: OnceCell<Element>,
    status: Signal<&'static str>,
}

/// Native owner request. Resolve immediately before acting, then report the
/// actual outcome on the same UI thread. Never infer success from a click.
#[derive(Clone)]
pub struct CopyDelivery {
    target: Weak<Target>,
    request: CopyRequest,
}

impl CopyDelivery {
    pub fn text(&self) -> Option<String> {
        let target = self.target.upgrade()?;
        let model = target.model.borrow();
        model.copy_text(&self.request).map(str::to_owned)
    }

    pub fn complete(&self, outcome: CopyOutcome) -> bool {
        let Some(target) = self.target.upgrade() else {
            return false;
        };
        if !target
            .model
            .borrow_mut()
            .complete_copy(&self.request, outcome)
        {
            return false;
        }
        let message = outcome.status();
        target.status.set(message);
        // Equal status strings may coalesce. Each accepted result still announces.
        target
            .button
            .get()
            .expect("mounted copy button")
            .windows_announce_polite(message);
        true
    }
}

fn windows(ui: &mut Ui, shown: Presentation, model: Rc<RefCell<About>>, deliver: Deliver) {
    let versions = shown.details().versions.clone();
    ui.selectable_text(move || versions.clone())
        .style(|| style! {font_size:15});
    let status = signal("");
    let target = Rc::new(Target {
        model,
        status: status.clone(),
        button: OnceCell::new(),
    });
    let live = target.clone();
    let label = shown.details().copy_label().expect("Windows copy label");
    let button = ui.button(label, move || {
        let request = live.model.borrow_mut().begin_copy(&shown);
        if let Some(request) = request {
            deliver(CopyDelivery {
                target: Rc::downgrade(&live),
                request,
            });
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
        ui.selectable_text(move || app.clone())
            .style(|| style! {font_size:13});
        ui.selectable_text(move || engine.clone())
            .style(|| style! {font_size:13, secondary_text:true});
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
    model: Rc<RefCell<About>>,
    blocks: Signal<Vec<Block>>,
}

impl VersionView {
    pub fn mount(ui: &mut Ui, deliver: impl Fn(CopyDelivery) + 'static) -> Self {
        let model = Rc::new(RefCell::new(About::default()));
        let owner = model.clone();
        let blocks = signal(Vec::<Block>::new());
        let rows = blocks.clone();
        let send = Rc::new(deliver);
        ui.for_each_keyed(
            move || rows.get(),
            |block| block.generation,
            move |ui, row| {
                let shown = row.get().shown;
                let windows_host = matches!(shown.details().controls, Controls::Windows);
                let gap = if windows_host { 12. } else { 20. };
                ui.column(style! {align:Align::Center,gap:gap}, |ui| {
                    if windows_host {
                        windows(ui, shown, owner.clone(), send.clone());
                    } else {
                        mac(ui, &shown);
                    }
                    ui.selectable_text(|| COPYRIGHT.into()).style(move || {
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
            model,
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
        let shown = self.model.borrow_mut().present(host);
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
        self.model.borrow_mut().clear();
        self.blocks.set(Vec::new());
    }
}

impl Drop for VersionView {
    fn drop(&mut self) {
        self.clear();
    }
}
