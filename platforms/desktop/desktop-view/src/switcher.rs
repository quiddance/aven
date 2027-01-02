//! Inactive list for one independently identified Recent Tabs hold.
use crate::host::object;
use aven_sidebar_ui::Id;
use eidos::{signal, style, Justify, Signal, Ui};
use serde::Deserialize;
use serde_json::value::RawValue;
use std::rc::Rc;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame<'a> {
    version: u8,
    window: Id,
    session: Id,
    revision: u64,
    layout: String,
    selected: usize,
    #[serde(borrow)]
    rows: Vec<&'a RawValue>,
}

#[derive(Deserialize, PartialEq)]
#[serde(deny_unknown_fields)]
struct Row {
    title: String,
    space: String,
}

#[derive(PartialEq)]
struct List {
    revision: u64,
    selected: usize,
    rows: Vec<Row>,
}

type Emit = Rc<dyn Fn(&[u8])>;

pub struct RecentTabs {
    window: Id,
    session: Id,
    latest: u64,
    list: Signal<Vec<Rc<List>>>,
    active: Signal<Option<u64>>,
    emit: Emit,
}

impl RecentTabs {
    /// Use a fresh session for each hold. The owner retains all real tab identities.
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        let view = Self {
            window: Id::try_from(window.to_owned()).ok()?,
            session: Id::try_from(session.to_owned()).ok()?,
            latest: 0,
            list: signal(Vec::new()),
            active: signal(None),
            emit: Rc::new(emit),
        };
        let list = view.list.clone();
        let active = view.active.clone();
        let sink = Rc::downgrade(&view.emit);
        let prefix = format!("1|{window}|{session}");
        // A row index only has meaning within this exact owner revision.
        ui.for_each_keyed(
            move || list.get(),
            |l| l.revision,
            move |ui, item| {
                let list = item.get();
                let revision = list.revision;
                let count = list.rows.len();
                let position = format!("{} of {count}", list.selected + 1);
                ui.row(style! {justify:Justify::SpaceBetween}, |ui| {
                    ui.text(|| "Recent Tabs".into()).accessibility_heading(2);
                    ui.text(move || position.clone());
                });
                for (index, row) in list.rows.iter().enumerate() {
                    let selected = list.selected == index;
                    let label = format!("{}, {}, {} of {count}", row.title, row.space, index + 1);
                    let sink = sink.clone();
                    let click = active.clone();
                    let wire = format!("{prefix}|{revision}|pick|{index}");
                    let title = row.title.clone();
                    let space = row.space.clone();
                    let button = ui.selectable_row(
                        label,
                        move || selected,
                        move || {
                            if click.get() == Some(revision) {
                                click.set(None);
                                if let Some(emit) = sink.upgrade() {
                                    emit(wire.as_bytes());
                                }
                            }
                        },
                        |ui| {
                            ui.column(style! {grow:1,shrink:1,min_width:0}, |ui| {
                                ui.text(move || title.clone());
                                ui.text(move || space.clone());
                            });
                        },
                    );
                    let tokens = ui.tokens();
                    let live = active.clone();
                    button.style(move || {
                        let mut style = tokens.list_item_style();
                        style.enabled = Some(live.get() == Some(revision));
                        style
                    });
                }
            },
        );
        Some(view)
    }

    fn decode(&self, data: &[u8]) -> Option<List> {
        if data.len() > 1024 * 1024 {
            return None;
        }
        let frame: Frame = object(data)?;
        if frame.version != 1
            || frame.window != self.window
            || frame.session != self.session
            || frame.revision != self.latest
            || frame.layout != "list"
            || frame.selected >= frame.rows.len()
        {
            return None;
        }
        let valid = |s: &str| !s.trim().is_empty() && !s.chars().any(char::is_control);
        let rows = frame
            .rows
            .into_iter()
            .map(|raw| {
                let row: Row = object(raw.get().as_bytes())?;
                (valid(&row.title) && valid(&row.space)).then_some(row)
            })
            .collect::<Option<_>>()?;
        Some(List {
            revision: frame.revision,
            selected: frame.selected,
            rows,
        })
    }

    /// Absent, invalid and replayed snapshots revoke the current list.
    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        let next = if revision > self.latest {
            self.latest = revision;
            bytes.and_then(|b| self.decode(b))
        } else {
            None
        };
        let accepted = next.is_some();
        eidos::batch(|| {
            self.active.set(accepted.then_some(revision));
            self.list.set(next.into_iter().map(Rc::new).collect());
        });
        accepted
    }
}

impl Drop for RecentTabs {
    fn drop(&mut self) {
        self.active.set(None);
        self.list.set(Vec::new());
    }
}
