//! Selected-profile archive results for one window, presentation and search lifetime.
mod drawer;
pub use drawer::LibraryDrawer;
mod rail;
pub use rail::{LibraryRail, RailAction, RailFrame, RailLayout, RailSection};
pub mod board;
mod dynamic;
pub use dynamic::DynamicEssentialPreview;
mod field;
mod folder;
pub use folder::FolderPreview;
pub mod folios;
mod history;
#[path = "../../components/tab_icon.rs"]
mod icon_slot;
#[path = "../../find-ui/src/windows_ink.rs"]
mod windows_ink;
pub use field::LibraryField;
pub use history::HistoryView;
pub mod media;
mod message;
pub use message::{EmptyReason, LibraryMessage};
mod search;
use aven_desktop_identity::Id;
use eidos::{batch, signal, style, Signal, Ui};
pub use search::{ArchiveSearch, SearchFrame, SearchIssue};
use serde::Deserialize;
use std::{collections::HashSet, rc::Rc};

// A derived struct alone also accepts positional arrays.
#[derive(PartialEq)]
struct Object<T>(T);
impl<'de, T: Deserialize<'de>> Deserialize<'de> for Object<T> {
    fn deserialize<D: serde::Deserializer<'de>>(data: D) -> Result<Self, D::Error> {
        struct Named<T>(std::marker::PhantomData<T>);
        impl<'de, T: Deserialize<'de>> serde::de::Visitor<'de> for Named<T> {
            type Value = Object<T>;
            fn expecting(&self, out: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
                out.write_str("a named row object")
            }
            fn visit_map<M: serde::de::MapAccess<'de>>(
                self,
                map: M,
            ) -> Result<Self::Value, M::Error> {
                T::deserialize(serde::de::value::MapAccessDeserializer::new(map)).map(Object)
            }
        }
        data.deserialize_map(Named(std::marker::PhantomData))
    }
}

fn text(value: &str, max: usize) -> bool {
    value.len() <= max && !value.trim().is_empty() && !value.contains(char::is_control)
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct Row {
    id: Id,
    title: String,
    host: String,
    closed_at: f64,
    enabled: bool,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    session: Id,
    revision: u64,
    restoring: bool,
    rows: Vec<Object<Row>>,
}

impl Frame {
    fn decode(data: &[u8], issue: Option<SearchIssue>) -> Option<Self> {
        let Object(frame) = serde_json::from_slice::<Object<Self>>(data).ok()?;
        frame.valid(issue).then_some(frame)
    }

    fn valid(&self, issue: Option<SearchIssue>) -> bool {
        let mut seen = HashSet::new();
        self.version == 1
            && self.revision != 0
            && (issue.is_none() || (self.rows.is_empty() && !self.restoring))
            && self.rows.iter().all(|Object(row)| {
                seen.insert(&row.id)
                    && !row.title.contains('\0')
                    && !row.title.contains("://")
                    && !row.host.contains(['\0', '/', '?', '#', '@'])
                    && row.closed_at.is_finite()
            })
    }
}

#[derive(Clone, PartialEq)]
pub struct RestoreIntent {
    session: Rc<str>,
    revision: u64,
    record: Rc<str>,
}

impl RestoreIntent {
    pub fn wire(&self) -> Vec<u8> {
        format!("1|{}|{}|{}", self.session, self.revision, self.record).into_bytes()
    }
}

#[derive(Clone, PartialEq)]
struct Item {
    lifetime: u64,
    title: String,
    host: String,
    age: String,
    unavailable: bool,
    enabled: bool,
    intent: Option<RestoreIntent>,
}

impl Item {
    fn detail(&self, separator: &str) -> String {
        let status = if self.unavailable { "Unavailable" } else { "" };
        [self.host.as_str(), self.age.as_str(), status]
            .into_iter()
            .filter(|part| !part.is_empty())
            .collect::<Vec<_>>()
            .join(separator)
    }

    fn label(&self) -> String {
        let mut label = format!("Restore {}", self.title);
        let detail = self.detail(" · ");
        if !detail.is_empty() {
            label.push_str(", ");
            label.push_str(&detail);
        }
        label
    }
}

#[derive(Clone, Copy, Default, PartialEq)]
struct LibraryColors {
    primary: Option<eidos::Color>,
    secondary: Option<eidos::Color>,
}

impl LibraryColors {
    fn muted(self, mut style: eidos::Style) -> eidos::Style {
        style.foreground = self.secondary;
        style.secondary_text = self.secondary.is_none();
        style
    }
}

// Wait for the WinUI host's palette. Other hosts keep their native label styles.
fn windows_colors(ui: &Ui) -> eidos::Memo<LibraryColors> {
    let scheme = ui.color_scheme();
    let palette = ui.windows_palette();
    eidos::memo(move || {
        let Some(system) = palette.get() else {
            return LibraryColors::default();
        };
        let contrast = system.high_contrast.then_some(system.foreground.0);
        let (primary, secondary) = windows_ink::ink(scheme.get(), contrast);
        LibraryColors {
            primary: Some(eidos::Color(primary)),
            secondary: Some(eidos::Color(secondary)),
        }
    })
}

fn row_content(ui: &mut Ui, item: &Signal<Item>, mac: bool) {
    icon_slot::slot(ui, 16., |ui| {
        let scheme = ui.color_scheme();
        let palette = ui.windows_palette();
        icon_slot::globe(ui, 16., mac, move || {
            if mac {
                return None;
            }
            let contrast = palette
                .get()
                .filter(|p| p.high_contrast)
                .map(|p| p.foreground.0);
            Some(eidos::Color(windows_ink::ink(scheme.get(), contrast).1))
        });
    });
    let title = item.clone();
    let detail = item.clone();
    ui.column(style! {grow:1,shrink:1,min_width:0,gap:3}, |ui| {
        ui.decorative_text(move || title.with(|i| i.title.clone()))
            .style(move || style! {font_size:13,font_weight:if mac {500} else {400},character_ellipsis:true});
        ui.decorative_text(move || detail.with(|i| if mac {i.host.clone()} else {i.detail("  ·  ")}))
            .style(|| style! {font_size:11,secondary_text:true,character_ellipsis:true});
    });
    if mac {
        let age = item.clone();
        ui.decorative_text(move || age.with(|i| i.age.clone()))
            .style(|| style! {font_size:11,secondary_text:true,shrink:1,min_width:0,character_ellipsis:true});
        #[cfg(target_vendor = "apple")]
        ui.required_template_icon("arrow.uturn.backward", "")
            .style(|| style! {width:16,height:16,font_size:16,secondary_text:true,shrink:0});
    } else {
        ui.decorative_text(|| "\u{E777}".into()).style(|| style! {
            font_family:"ms-appx:///AvenIcons.ttf#Aven Interface Icons",font_size:14,secondary_text:true,shrink:0
        });
    }
}

fn dispatch(active: &Signal<Option<u64>>, intent: RestoreIntent, emit: &impl Fn(RestoreIntent)) {
    if active.get() == Some(intent.revision) {
        // The Swift snapshot is single use across all rows, even on rejection.
        active.set(None);
        emit(intent);
    }
}

pub struct ArchiveView {
    session: Id,
    latest: u64,
    lifetime: u64,
    active: Signal<Option<u64>>,
    items: Signal<Vec<Item>>,
}

impl ArchiveView {
    /// Validate a pending projection before the containing drawer mounts its section.
    pub fn validate_frame(data: &[u8], issue: Option<SearchIssue>) -> Option<(String, u64)> {
        let frame = Frame::decode(data, issue)?;
        Some((frame.session.as_str().into(), frame.revision))
    }

    pub fn mount(
        ui: &mut Ui,
        session: &str,
        emit: impl Fn(RestoreIntent) + 'static,
    ) -> Option<Self> {
        let view = Self::prepare(session)?;
        view.attach(ui, None, emit);
        Some(view)
    }

    fn prepare(session: &str) -> Option<Self> {
        Some(Self {
            session: Id::try_from(session.to_owned()).ok()?,
            latest: 0,
            lifetime: 0,
            active: signal(None),
            items: signal(Vec::new()),
        })
    }

    fn attach(
        &self,
        ui: &mut Ui,
        header: Option<(RailLayout, EmptyReason)>,
        emit: impl Fn(RestoreIntent) + 'static,
    ) {
        let active = self.active.clone();
        let rows = self.items.clone();
        let emit = Rc::new(emit);
        ui.scroll(style! {grow:1,min_height:0}, |ui| {
            let list = ui.for_each_keyed(
                move || rows.get(),
                |row| (row.lifetime, row.intent.as_ref().map(|i| i.record.clone())),
                move |ui, item| {
                    if item.with(|i| i.intent.is_none()) {
                        // The v1 owner can also supply a plain status in this slot.
                        // Only the two empty-results labels opt into the Library message.
                        if let Some((layout, reason)) = header.filter(|_| {
                            item.with(|i| {
                                matches!(i.title.as_str(), "No Archived Tabs" | "No Matches")
                            })
                        }) {
                            LibraryMessage::ArchivedTabs.mount(ui, layout, move || Some(reason));
                        } else {
                            ui.text(move || item.with(|i| i.title.clone()));
                        }
                        return;
                    }
                    let click = item.clone();
                    let emit = emit.clone();
                    let gate = active.clone();
                    let mac = header.map(|(layout, _)| layout != RailLayout::Windows);
                    let button = ui.button_content(
                        item.with(Item::label),
                        move || {
                            let action =
                                click.with(|i| if i.enabled { i.intent.clone() } else { None });
                            if let Some(action) = action {
                                dispatch(&gate, action, emit.as_ref());
                            }
                        },
                        |ui| {
                            if let Some(mac) = mac {
                                return row_content(ui, &item, mac);
                            }
                            let title = item.clone();
                            let detail = item.clone();
                            ui.column(style! {grow:1,shrink:1,min_width:0}, |ui| {
                                ui.text(move || title.with(|i| i.title.clone()));
                                ui.text(move || detail.with(|i| i.detail(" · ")));
                            });
                        },
                    );
                    if let Some(mac) = mac {
                        let tip = item.clone();
                        button.tooltip(move || {
                            if mac {
                                "Restore Tab".into()
                            } else {
                                tip.with(|i| i.title.clone())
                            }
                        });
                        if !mac {
                            let hint = item.clone();
                            button.button_accessible_hint(move || {
                                if hint.with(|i| i.unavailable) {
                                    "This address or profile is unavailable.".into()
                                } else {
                                    String::new()
                                }
                            });
                        }
                    }
                    let tokens = ui.tokens();
                    let enabled = item.clone();
                    let current = active.clone();
                    button.style(move || {
                        let mut style = tokens.list_item_style();
                        if let Some(mac) = mac {
                            style.gap = if mac { 12. } else { 9. };
                            style.padding_x = Some(if mac { 12. } else { 10. });
                            style.padding_y = Some(if mac { 12. } else { 0. });
                            if !mac {
                                style.min_height = Some(52.);
                            }
                        }
                        style.enabled = Some(enabled.with(|i| {
                            i.enabled
                                && i.intent
                                    .as_ref()
                                    .is_some_and(|intent| current.get() == Some(intent.revision))
                        }));
                        style
                    });
                    button.button_accessible_label(move || item.with(Item::label));
                },
            );
            if header.is_some() {
                let items = self.items.clone();
                list.style(move || {
                    if items.with(|rows| rows.first().is_some_and(|i| i.intent.is_some())) {
                        style! {padding_x:12,gap:4}
                    } else {
                        Default::default()
                    }
                });
            }
        });
    }

    /// Empty copy and relative times are presentation inputs. The time argument is Unix seconds.
    pub fn apply(
        &mut self,
        revision: u64,
        bytes: Option<&[u8]>,
        empty: &str,
        age: impl Fn(f64) -> String,
    ) -> bool {
        self.apply_results(revision, bytes, empty, age, None)
    }

    fn apply_results(
        &mut self,
        revision: u64,
        bytes: Option<&[u8]>,
        empty: &str,
        age: impl Fn(f64) -> String,
        issue: Option<SearchIssue>,
    ) -> bool {
        batch(|| {
            self.active.set(None);
            let items = if revision > self.latest {
                self.latest = revision;
                // A consumed revision does not end a continuous run of keyed rows.
                if self.lifetime == 0 {
                    self.lifetime = revision;
                }
                bytes
                    .and_then(|data| Frame::decode(data, issue))
                    .filter(|f| f.session == self.session && f.revision == revision)
                    .and_then(|frame| match issue {
                        Some(SearchIssue::QueryTooLong) => Some(Vec::new()),
                        None => self.render(frame, empty, age),
                    })
            } else {
                None
            };
            let Some(items) = items else {
                self.lifetime = 0;
                self.items.set(Vec::new());
                return false;
            };
            if items.first().is_some_and(|i| i.intent.is_some()) {
                self.active.set(Some(revision));
            } else {
                self.lifetime = 0;
            }
            self.items.set(items);
            true
        })
    }

    fn render(&self, frame: Frame, empty: &str, age: impl Fn(f64) -> String) -> Option<Vec<Item>> {
        if frame.rows.is_empty() {
            if frame.restoring {
                return Some(Vec::new());
            }
            if empty.trim().is_empty() || empty.contains('\0') {
                return None;
            }
            return Some(vec![Item {
                lifetime: self.lifetime,
                title: empty.into(),
                host: String::new(),
                age: String::new(),
                unavailable: false,
                enabled: false,
                intent: None,
            }]);
        }
        let session: Rc<str> = self.session.as_str().into();
        frame
            .rows
            .into_iter()
            .map(|Object(row)| {
                let age = age(row.closed_at);
                if age.contains('\0') {
                    return None;
                }
                let title = if row.title.trim().is_empty() {
                    "Archived Tab".into()
                } else {
                    row.title
                };
                Some(Item {
                    lifetime: self.lifetime,
                    title,
                    host: row.host,
                    age,
                    unavailable: !row.enabled,
                    enabled: row.enabled && !frame.restoring,
                    intent: Some(RestoreIntent {
                        session: session.clone(),
                        revision: frame.revision,
                        record: row.id.as_str().into(),
                    }),
                })
            })
            .collect()
    }
}

impl Drop for ArchiveView {
    fn drop(&mut self) {
        self.active.set(None);
        self.items.set(Vec::new());
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reentrant_delivery_cannot_use_a_second_record_or_consume_a_newer_revision() {
        let active = signal(Some(1));
        let intent = |revision, record: &str| RestoreIntent {
            session: "session".into(),
            revision,
            record: record.into(),
        };
        let reject = |_| panic!("unexpected restore");
        dispatch(&active, intent(1, "first"), &|_| {
            dispatch(&active, intent(1, "second"), &reject);
            active.set(Some(2));
            dispatch(&active, intent(1, "first"), &reject);
        });
        assert_eq!(active.get(), Some(2));
        dispatch(&active, intent(2, "second"), &|_| {});
        assert_eq!(active.get(), None);
    }
}
