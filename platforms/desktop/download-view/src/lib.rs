//! Inactive download rows. Only the Swift owner can revalidate a transfer intent.
mod filter;
mod frame;
mod menu;
mod results;
use aven_desktop_identity::Id;
use eidos::{
    signal, style, Align, ButtonVariant, Justify, Layout, Progress, ProgressOptions, Signal, Ui,
};
use frame::{Action, Frame, Row};
use std::rc::Rc;

#[derive(Clone)]
pub enum Host {
    #[cfg(target_vendor = "apple")]
    Mac,
    Windows {
        animations_enabled: Signal<bool>,
    },
}

impl Host {
    fn mac(&self) -> bool {
        !matches!(self, Self::Windows { .. })
    }
    fn progress(&self, row: &Row) -> ProgressOptions {
        let animate_indeterminate = match self {
            #[cfg(target_vendor = "apple")]
            Self::Mac => true,
            Self::Windows { animations_enabled } => {
                animations_enabled.get() && row.actions.iter().any(|a| a.action == Action::Pause)
            }
        };
        ProgressOptions {
            progress: match row.progress {
                Some(fraction) => Progress::Fraction(fraction),
                None if animate_indeterminate => Progress::Indeterminate,
                // WinUI keeps a stationary, decorative segment when size is unknown.
                None => Progress::Fraction(0.28),
            },
            decorative: !self.mac() && row.progress.is_none(),
            animate_indeterminate,
        }
    }
    fn icon(&self, ui: &mut Ui, action: Action, library_menu: bool) {
        match self {
            #[cfg(target_vendor = "apple")]
            Self::Mac => {
                let key = match action {
                    Action::Pause => "pause.fill",
                    Action::Resume => "play.fill",
                    Action::Cancel => unreachable!(),
                    Action::Reveal => "magnifyingglass",
                };
                ui.required_template_icon(key, "");
            }
            Self::Windows { .. } => {
                let code = match action {
                    Action::Pause => '\u{E769}',
                    Action::Resume => '\u{E768}',
                    Action::Cancel => '\u{E711}',
                    Action::Reveal => '\u{E838}',
                };
                ui.decorative_text(move || code.to_string()).style(move || {
                    style! {
                        font_family: "ms-appx:///AvenIcons.ttf#Aven Interface Icons",
                        font_size: if library_menu { 15 } else { 12 },
                        secondary_text: library_menu
                    }
                });
            }
        }
    }
}

#[derive(Clone, PartialEq)]
struct Item {
    revision: u64,
    lifetime: u64,
    prefix: String,
    row: Rc<Row>,
    first: bool,
}

#[derive(Clone)]
struct Controls {
    host: Host,
    recent: bool,
    active: Signal<Option<u64>>,
    hover: Signal<Option<(u64, String)>>,
    emit: Emit,
}

impl Row {
    fn display_status(&self) -> String {
        match (&self.age, &self.site) {
            (Some(age), Some(site)) => format!("{age} · {site}"),
            (Some(age), None) => age.clone(),
            (None, _) => self.status.clone(),
        }
    }
}

impl Controls {
    fn visible(&self, item: &Item) -> bool {
        !self.host.mac()
            || self.hover.with(|v| {
                v.as_ref()
                    .is_some_and(|(life, id)| *life == item.lifetime && id == item.row.id.as_str())
            })
    }
    fn body(&self, ui: &mut Ui, item: &Signal<Item>) {
        let mac = self.host.mac();
        let recent = self.recent;
        let opening = item.with(|i| i.row.open_name.clone());
        let open = opening.is_some();
        let content = |ui: &mut Ui| {
            ui.column(style! {grow:1,min_width:0,shrink:1,gap:3}, |ui| {
                let title = item.clone();
                ui.text(move || title.with(|i| i.row.title.clone()))
                    .style(move || {
                        if mac {
                            style! {font_size:if recent {12}else{13},font_weight:500,character_ellipsis:true}
                        } else {
                            style! {font_size:12,character_ellipsis:true}
                        }
                    });
                let status = item.clone();
                ui.text(move || status.with(|i| i.row.display_status()))
                    .style(|| style! {font_size:11,secondary_text:true,character_ellipsis:true});
                if open {
                    return;
                }
                let read = item.clone();
                let progress = item.clone();
                let host = self.host.clone();
                ui.show_when(
                    move || read.with(|i| i.row.running),
                    move |ui| {
                        let row = progress.clone();
                        let platform = host.clone();
                        ui.progress_with_options(
                            progress.with(|i| i.row.title.clone()),
                            move || row.with(|i| platform.progress(&i.row)),
                        );
                    },
                );
            });
        };
        if let Some(name) = opening {
            let gate = self.clone();
            let request = item.get();
            let revision = request.revision;
            let enabled = self.active.clone();
            let button =
                ui.button_content(name.clone(), move || gate.send(&request, "open"), content);
            if !mac {
                button.tooltip(move || name.clone());
            }
            button.style(move || {
                style! {
                    grow:1,min_width:0,shrink:1,padding:0,align:Align::Center,
                    button_variant:ButtonVariant::Plain, enabled:enabled.get()==Some(revision)
                }
            });
        } else {
            content(ui);
        }
    }

    fn build(&self, ui: &mut Ui, item: Signal<Item>) {
        let mac = self.host.mac();
        let recent = self.recent;
        let size = item.clone();
        let mut menu = None;
        let playback = item.clone();
        let row = ui.row(style! {align:Align::Center,gap:if mac {11}else{8}}, |ui| {
            self.body(ui, &item);
            let controls = self.clone();
            let gate = self.clone();
            // Button identities expire on every token change, even on a retained row.
            ui.for_each_keyed_layout(
                Layout::Row,
                style! {shrink:0},
                move || {
                    playback.with(|i| {
                        if controls.visible(i) {
                            (0..i.row.actions.len())
                                .map(|index| (i.clone(), index))
                                .collect()
                        } else {
                            Vec::new()
                        }
                    })
                },
                |(i, index)| (i.revision, *index),
                move |ui, slot| {
                    let (i, index) = slot.get();
                    gate.button(ui, i, index);
                },
            );
            if item.with(|i| !i.row.menu.is_empty()) {
                menu = Some(self.actions_button(ui, item.clone()));
            }
        });
        if let Some(actions) = menu {
            actions.attach(ui, &row, item, self.clone());
        }
        if recent {
            row.style(move || {
                if mac {
                    let running = size.with(|i| i.row.running);
                    style! {align:Align::Center,gap:11,padding_x:9,height:if running {65}else{55}}
                } else {
                    style! {align:Align::Center,gap:8,padding_x:9,padding_y:6,min_height:55}
                }
            });
        }
    }

    fn send(&self, item: &Item, verb: &str) {
        self.dispatch(item.revision, item.lifetime, &item.prefix, verb)
    }

    fn dispatch(&self, revision: u64, lifetime: u64, prefix: &str, verb: &str) {
        if self.active.get() == Some(revision) {
            self.active.set(None);
            let event = format!("{prefix}|{verb}");
            (self.emit)(revision, lifetime, event.as_bytes());
        }
    }

    fn button(&self, ui: &mut Ui, item: Item, index: usize) {
        let choice = &item.row.actions[index];
        let action = choice.action;
        let verb = action.verb();
        let library_menu = !item.row.menu.is_empty();
        let tooltip = if self.host.mac() {
            choice.label.clone()
        } else {
            choice.name.clone()
        };
        let enabled = self.active.clone();
        let gate = self.clone();
        let revision = item.revision;

        let button = ui.button_content(
            choice.name.clone(),
            move || {
                if gate.visible(&item) {
                    gate.send(&item, verb);
                }
            },
            |ui| self.host.icon(ui, action, library_menu),
        );
        button.tooltip(move || tooltip.clone());
        button.style(move || style! {
            width: 28, height: 28, align: Align::Center, justify: Justify::Center,
            padding: 0, button_variant: ButtonVariant::Plain, enabled: enabled.get() == Some(revision)
        });
    }
}

type Emit = Rc<dyn Fn(u64, u64, &[u8])>;
pub struct DownloadView {
    window: Id,
    revision: u64,
    lifetime: u64,
    retired: u64,
    // The owner sends fresh tokens with monotonic revisions. Avoid retaining
    // an entire history for a progress stream that can update every 100 ms.
    latest: Option<Id>,
    controls: Controls,
    filter: Option<filter::Header>,
    menu_available: bool,
    reveal_available: bool,
    // None revokes the surface. Only a validated empty list has an empty state.
    rows: Signal<Option<Vec<Item>>>,
}

/// Regular Library mounted beside a page. The host supplies immutable
/// resource availability for the lifetime of this window and reserves the
/// same menu slots as DownloadView::mount_with_filter.
#[derive(Clone)]
pub struct DownloadDrawer {
    window: String,
    host: Host,
    narrow: Signal<bool>,
    available: Rc<dyn Fn(&str) -> bool>,
}

impl DownloadDrawer {
    pub fn new(
        window: &str,
        host: Host,
        narrow: Signal<bool>,
        available: impl Fn(&str) -> bool + 'static,
    ) -> Option<Self> {
        Id::try_from(window.to_owned()).ok()?;
        if !filtered_resources(&available) || !row_resources(&host, &available) {
            return None;
        }
        Some(Self {
            window: window.into(),
            host,
            narrow,
            available: Rc::new(available),
        })
    }

    /// Check the entire filtered frame before replacing the window's sidebar.
    pub fn validate_frame(&self, bytes: &[u8]) -> Option<String> {
        let frame = Frame::decode(
            bytes,
            &self.host,
            !self.host.mac() && (self.available)("magnifyingglass"),
            false,
        )?;
        (frame.window.as_str() == self.window
            && frame.filter.is_some()
            && frame.rows.is_empty() == frame.empty.is_some()
            && frame.menus_fit((self.available)("ellipsis")))
        .then(|| frame.token.as_str().into())
    }

    pub fn mount(
        &self,
        ui: &mut Ui,
        field: impl FnOnce(&mut Ui),
        emit: impl Fn(u64, u64, &[u8]) + 'static,
    ) -> Option<DownloadView> {
        DownloadView::mount_rows(
            ui,
            self.host.clone(),
            &self.window,
            self.available.as_ref(),
            Rc::new(emit),
            Surface::Drawer,
            |ui, controls| Some(filter::mount(ui, controls, self.narrow.clone(), field)),
        )
    }
}

enum Surface {
    Regular,
    Recent,
    Drawer,
}

fn filtered_resources(available: &dyn Fn(&str) -> bool) -> bool {
    available(filter::ICON) && available(results::ICON)
}

fn row_resources(host: &Host, available: &dyn Fn(&str) -> bool) -> bool {
    available("play.fill") && available("pause.fill") && (host.mac() || available("xmark"))
}

impl Frame {
    fn menus_fit(&self, available: bool) -> bool {
        let count = self.rows.iter().filter(|r| !r.menu.is_empty()).count();
        count == 0 || (available && count <= 16)
    }
}

impl DownloadView {
    /// Verify registered Mac templates or packaged Windows glyphs before mounting.
    /// Hosts using Library menus must reserve 16 Eidos menu slots and allow
    /// another 16 during full row replacement. Legacy rows use no menu slots.
    pub fn mount(
        ui: &mut Ui,
        host: Host,
        window: &str,
        available: impl Fn(&str) -> bool,
        emit: impl Fn(u64, u64, &[u8]) + 'static,
    ) -> Option<Self> {
        Self::mount_rows(
            ui,
            host,
            window,
            available,
            Rc::new(emit),
            Surface::Regular,
            |_, _| None,
        )
    }

    /// Mount the compact popup body. The host owns placement, scrolling and dismissal.
    pub fn mount_recent(
        ui: &mut Ui,
        host: Host,
        window: &str,
        available: impl Fn(&str) -> bool,
        emit: impl Fn(u64, u64, &[u8]) + 'static,
    ) -> Option<Self> {
        Self::mount_rows(
            ui,
            host,
            window,
            available,
            Rc::new(emit),
            Surface::Recent,
            |_, _| None,
        )
    }

    /// Mount the regular Library header and rows. The host supplies its
    /// retained LibraryField and narrow layout state. Reserve one additional
    /// native menu slot beyond the row budget documented on Self::mount.
    pub fn mount_with_filter(
        ui: &mut Ui,
        host: Host,
        window: &str,
        available: impl Fn(&str) -> bool,
        narrow: Signal<bool>,
        field: impl FnOnce(&mut Ui),
        emit: impl Fn(u64, u64, &[u8]) + 'static,
    ) -> Option<Self> {
        if !filtered_resources(&available) {
            return None;
        }
        Self::mount_rows(
            ui,
            host,
            window,
            available,
            Rc::new(emit),
            Surface::Regular,
            |ui, controls| Some(filter::mount(ui, controls, narrow, field)),
        )
    }

    fn mount_rows(
        ui: &mut Ui,
        host: Host,
        window: &str,
        available: impl Fn(&str) -> bool,
        emit: Emit,
        surface: Surface,
        header: impl FnOnce(&mut Ui, Controls) -> Option<filter::Header>,
    ) -> Option<Self> {
        let window = Id::try_from(window.to_owned()).ok()?;
        let recent = matches!(surface, Surface::Recent);
        if !row_resources(&host, &available) {
            return None;
        }
        // Reveal is compact-only on Mac and Library-menu-only on Windows.
        // Hosts without the glyph can still display legacy playback frames.
        let reveal_available = recent == host.mac() && available("magnifyingglass");
        let controls = Controls {
            host,
            recent,
            hover: signal(None),
            active: signal(None),
            emit,
        };
        let filter = header(ui, controls.clone());
        let rows = signal(None::<Vec<Item>>);
        if recent {
            let empty = rows.clone();
            ui.show_when(
                move || empty.with(|rows| rows.as_ref().is_some_and(Vec::is_empty)),
                |ui| {
                    ui.column(style! {align: Align::Center,padding:18}, |ui| {
                        ui.text(|| "No recent downloads".into())
                            .style(|| style! {secondary_text:true});
                    });
                },
            );
        }
        if let Some(header) = &filter {
            results::empty_state(ui, header.clone(), controls.host.mac());
        }
        let filtered = filter.is_some();
        let mac_library = filtered && controls.host.mac();
        let read = rows.clone();
        let build = controls.clone();
        let list = |ui: &mut Ui| {
            ui.for_each_keyed_layout(
                Layout::Column,
                style! {gap:if recent || mac_library {4}else{0},padding_x:if mac_library {12}else{0}},
                move || read.get().unwrap_or_default(),
                |i| {
                    (
                        i.lifetime,
                        i.row.id.as_str().to_owned(),
                        i.row.title.clone(),
                        !i.row.menu.is_empty(),
                        // A queued Open must never be retargeted to a newer grant.
                        i.row.open_name.as_ref().map(|_| i.revision),
                    )
                },
                move |ui, item| {
                    if filtered {
                        results::day(ui, item.clone(), build.host.mac());
                    }
                    build.build(ui, item);
                },
            );
        };
        if matches!(surface, Surface::Drawer) {
            let shown = rows.clone();
            ui.scroll(style! {grow:1,shrink:1,min_height:0}, list)
                .visible(move || shown.with(|v| v.as_ref().is_some_and(|rows| !rows.is_empty())));
        } else {
            list(ui);
        }
        Some(Self {
            window,
            revision: 0,
            lifetime: 0,
            retired: 0,
            latest: None,
            controls,
            filter,
            reveal_available,
            menu_available: !recent && available("ellipsis"),
            rows,
        })
    }

    /// Report native hover only for a row in the current selection.
    pub fn hover(&self, lifetime: u64, row: Option<&str>) {
        if lifetime == self.lifetime && self.controls.host.mac() {
            self.controls.hover.set(
                row.filter(|id| {
                    self.rows
                        .with(|rows| rows.iter().flatten().any(|i| i.row.id.as_str() == *id))
                })
                .map(|id| (lifetime, id.to_owned())),
            );
        }
    }

    /// Revisions increase globally. A clear retires the supplied selection lifetime.
    pub fn apply(&mut self, revision: u64, lifetime: u64, bytes: &[u8]) -> bool {
        self.controls.active.set(None);
        let fresh = revision > self.revision && lifetime > 0 && lifetime >= self.lifetime;
        if revision > self.revision {
            self.revision = revision;
            self.lifetime = self.lifetime.max(lifetime);
        }
        let clear = fresh && bytes.is_empty();
        if clear {
            self.retired = lifetime;
        }
        let host = &self.controls.host;
        let frame = (fresh && lifetime > self.retired)
            .then(|| Frame::decode(bytes, host, self.reveal_available, self.controls.recent))
            .flatten()
            // AvenKit DownloadIndex.recent and pinned_downloads.h kRecentCount.
            .filter(|f| !self.controls.recent || f.rows.len() <= if host.mac() { 5 } else { 12 })
            .filter(|f| f.menus_fit(self.menu_available))
            .filter(|f| self.filter.is_some() || f.filter.is_none())
            .filter(|f| f.window == self.window && self.latest.as_ref() != Some(&f.token));
        let Some(frame) = frame else {
            self.withdraw();
            return clear;
        };
        let prefix = format!("1|{}|{}", self.window.as_str(), frame.token.as_str());
        self.latest = Some(frame.token);
        let rows: Vec<_> = frame
            .rows
            .into_iter()
            .enumerate()
            .map(|(index, row)| Item {
                first: index == 0,
                revision,
                lifetime,
                prefix: format!("{prefix}|{}", row.id.as_str()),
                row: Rc::new(row),
            })
            .collect();
        if !rows.iter().any(|i| self.controls.visible(i)) {
            self.controls.hover.set(None);
        }
        if let Some(header) = &self.filter {
            header.set(frame.filter.map(|filter| {
                filter::Grant::new(
                    filter,
                    frame.empty,
                    revision,
                    lifetime,
                    &prefix,
                    self.controls.host.mac(),
                )
            }));
        }
        self.controls.active.set(Some(revision));
        self.rows.set(Some(rows));
        true
    }

    /// Retire the displayed projection while the retained field awaits a new query result.
    pub fn withdraw(&self) {
        self.controls.hover.set(None);
        self.controls.active.set(None);
        if let Some(header) = &self.filter {
            header.set(None);
        }
        self.rows.set(None);
    }
}

impl Drop for DownloadView {
    fn drop(&mut self) {
        self.withdraw();
    }
}
