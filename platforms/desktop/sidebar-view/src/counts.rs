//! Optional, display-only Dynamic Essential counts. The owner decides which
//! services may expose cached results, including saved results after a failure.
use super::{footer::Platform, new_tab, tab_icon, Action, Control, Id, Item, SidebarView};
use aven_menu_view::Object;
use eidos::{signal, style, Align, ColorScheme, GridPlacement, GridTrack, Signal, TrackSize, Ui};
use serde::Deserialize;
use std::{
    cell::{Cell, RefCell},
    collections::HashSet,
};

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Count {
    tab: Id,
    count: u8,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    window: Id,
    space: Id,
    presentation: Id,
    revision: u64,
    style: String,
    counts: Vec<Object<Count>>,
}

#[derive(Clone, PartialEq)]
pub(super) struct Badge {
    tab: String,
    count: u8,
    mac: bool,
}

/// Sidebar decorations share presentation and platform checks, with independent revisions.
pub(super) struct Binding {
    pub new_tab: Signal<new_tab::Hint>,
    pub badges: Signal<Vec<Badge>>,
    pub faces: tab_icon::Faces,
    pub tints: eidos::Memo<tab_icon::Tints>,
    presentation: RefCell<String>,
    revision: Cell<u64>,
    pub platform: Cell<Option<Platform>>,
}

impl Binding {
    pub fn new(ui: &Ui) -> Self {
        Self {
            new_tab: signal(new_tab::Hint::plain(None, 0)),
            badges: signal(Vec::new()),
            faces: signal(Default::default()),
            tints: tab_icon::selection_tints(ui),
            presentation: RefCell::default(),
            revision: Cell::new(0),
            platform: Cell::new(None),
        }
    }

    pub fn withdraw(&self) {
        self.new_tab
            .update(|hint| *hint = new_tab::Hint::plain(self.platform.get(), hint.revision));
        self.badges.set(Vec::new());
        self.withdraw_artwork();
    }

    fn withdraw_artwork(&self) {
        self.faces.update(|map| {
            for slot in map.values_mut() {
                slot.face = None;
            }
        });
    }

    pub fn accepts(&self, token: &str, platform: Platform) -> bool {
        *self.presentation.borrow() != token || self.platform.get().is_none_or(|p| p == platform)
    }

    pub fn present(
        &self,
        same_scope: bool,
        token: &str,
        platform: Option<Platform>,
        rows: &[Item],
    ) {
        let fresh = *self.presentation.borrow() != token;
        if fresh {
            self.presentation.replace(token.to_owned());
            self.revision.set(0);
            self.new_tab.set(new_tab::Hint::plain(platform, 0));
            self.faces.set(Default::default());
        }
        let changed = platform.is_some() && platform != self.platform.get();
        if fresh || !same_scope || changed {
            self.platform.set(platform);
            self.withdraw();
        } else if self.badges.with(|badges| !badges.is_empty())
            || self.faces.with(|map| !map.is_empty())
        {
            // A moved or removed Essential cannot regain a previous count by
            // subsequently returning to the same presentation.
            let tabs = essential_ids(rows);
            tab_icon::retain_current(&self.faces, rows);
            self.badges
                .update(|badges| badges.retain(|b| tabs.contains(b.tab.as_str())));
        }
    }
}

fn essential_ids(rows: &[Item]) -> HashSet<&str> {
    rows.iter()
        .filter_map(Item::essential)
        .filter_map(|c| match &c.intent.action {
            Action::Activate(id) => Some(id.as_str()),
            _ => None,
        })
        .collect()
}

impl Frame {
    fn approved(self, rows: &[Item], revision: u64, mac: bool) -> Option<Vec<Badge>> {
        let style = if mac { "mac" } else { "windows" };
        if self.version != 1
            || self.style != style
            || self.revision != revision
            || self.counts.len() > 12
        {
            return None;
        }
        let mut tabs = essential_ids(rows);
        if tabs.len() > 12 {
            return None;
        }
        self.counts
            .into_iter()
            .map(|Object(entry)| {
                let tab = entry.tab.as_str();
                (tabs.remove(tab) && (1..=10).contains(&entry.count)).then(|| Badge {
                    tab: tab.into(),
                    count: entry.count,
                    mac,
                })
            })
            .collect()
    }
}

impl SidebarView {
    /// Remove every image and label override, keeping the per-tab revision
    /// barriers until the sidebar owner issues a new presentation token.
    pub fn withdraw_artwork(&self) {
        self.counts.withdraw_artwork();
    }

    /// Replace the entire decoration set without renewing any sidebar actions.
    /// Only a current delivery may withdraw counts, including on access loss.
    pub fn apply_counts(
        &self,
        platform: Platform,
        presentation: &str,
        revision: u64,
        bytes: Option<&[u8]>,
    ) -> bool {
        let binding = &self.counts;
        if revision <= binding.revision.get()
            || binding.platform.get().is_some_and(|p| p != platform)
        {
            return false;
        }
        let frame = bytes
            .filter(|b| b.len() <= 4096)
            .and_then(|b| serde_json::from_slice::<Object<Frame>>(b).ok())
            .map(|f| f.0);
        let current = self.items.with(|rows| {
            rows.iter()
                .flat_map(|row| &row.controls)
                .next()
                .is_some_and(|c| {
                    c.intent.presentation == presentation
                        && frame.as_ref().is_none_or(|frame| {
                            frame.window.as_str() == c.intent.window
                                && frame.space.as_str() == c.intent.space
                                && frame.presentation.as_str() == presentation
                        })
                })
        });
        if !current {
            return false;
        }
        let next = frame.and_then(|frame| {
            self.items
                .with(|rows| frame.approved(rows, revision, platform == Platform::Mac))
        });
        binding.platform.set(Some(platform));
        binding.revision.set(revision);
        let valid = next.is_some();
        binding.badges.set(next.unwrap_or_default());
        valid
    }
}

pub(super) struct Tile {
    count: eidos::Memo<Option<Badge>>,
    pub face: tab_icon::Current,
}

impl Tile {
    pub fn new(control: &Signal<Control>, binding: &Binding, face: tab_icon::Current) -> Self {
        let Action::Activate(tab) = control.with(|c| c.intent.action.clone()) else {
            unreachable!()
        };
        let badges = binding.badges.clone();
        Self {
            count: eidos::memo(move || {
                badges.with(|values| values.iter().find(|b| b.tab == tab).cloned())
            }),
            face,
        }
    }
}

pub(super) fn content(ui: &mut Ui, control: Signal<Control>, tile: Tile) {
    let count = tile.count;
    let face = tile.face.clone();
    let art = eidos::memo(move || face.with(Option::is_some));
    let center = art.clone();
    let front = art.clone();
    let layout = count.clone();
    let position = count.clone();
    let tokens = ui.tokens();
    // Artwork and badge share one cell. The text fallback reserves a badge column.
    let grid = ui.grid(style! {}, |ui| {
        let body = tab_icon::content(ui, control, tile.face);
        body.style(move || {
            if center.get() {
                style! {
                    grid_column:GridPlacement::at(1,1),grid_row:GridPlacement::at(1,1),
                    align_self:Align::Center,justify_self:Align::Center
                }
            } else {
                style! {min_width:0,align_self:Align::Center}
            }
        });
        let holder = ui.for_each_keyed(
            move || count.get().into_iter().collect(),
            |badge| badge.mac,
            pill,
        );
        holder.style(move || {
            let left = position.get().is_some_and(|b| !b.mac);
            let corner = if left { Align::Start } else { Align::End };
            style! {
                justify_self:corner,
                grid_column:GridPlacement::at(if left || front.get() {1} else {2}, 1),
                grid_row:GridPlacement::at(1,1),
                align_self:corner
            }
        });
    });
    grid.style(move || {
        let label = GridTrack::fraction(1.);
        let badge = GridTrack::minmax(TrackSize::MaxContent, TrackSize::MaxContent);
        let mut style = style! {grow:1,shrink:1,min_width:0,align_self:Align::Stretch};
        if art.get() {
            style.grid_columns = vec![label];
            style.grid_rows = vec![label];
            style.padding = if layout.get().is_some_and(|b| !b.mac) {
                3.
            } else {
                5.
            };
        } else if let Some(count) = layout.get() {
            style.grid_columns = if count.mac {
                vec![label, badge]
            } else {
                vec![badge, label]
            };
            style.padding = if count.mac { 5. } else { 3. };
            style.gap = 3.;
        } else {
            let normal = tokens.list_item_style();
            style.grid_columns = vec![label, GridTrack::points(0.)];
            style.padding_x = normal.padding_x;
            style.padding_y = normal.padding_y;
        }
        style
    });
}

fn pill(ui: &mut Ui, badge: Signal<Badge>) {
    let mac = badge.with(|b| b.mac);
    let scheme = ui.color_scheme();
    let pill = ui.column(style! {}, |ui| {
        ui.decorative_text(move || badge.with(|b| b.count.to_string()))
            .style(move || {
                if mac {
                    style! {font_size:10,font_weight:600,inset_free_text:true}
                } else {
                    style! {font_size:11,foreground:0xffffffff,inset_free_text:true}
                }
            });
        if !mac {
            ui.column(style! {height:1}, |_| {});
        }
    });
    pill.style(move || {
        if mac {
            let fill = if scheme.get() == Some(ColorScheme::Dark) {
                0xffffff24u32
            } else {
                0x00000024
            };
            style! {padding_x:5,padding_y:2,radius:99,background:fill}
        } else {
            style! {padding_x:5,radius:8,background:0x2065b1ff}
        }
    });
}
