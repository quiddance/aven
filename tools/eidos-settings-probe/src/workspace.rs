//! Disposable host for the real shared sidebar and Library controls. No browser effects.
use aven_download_view::{DownloadView, Host};
use aven_library_view::media::{
    Clipboard, Files, MediaAction, MediaFrame, MediaKind, MediaList, MediaRow,
};
use aven_library_view::{
    board::{BoardAction, BoardFrame, BoardRow, Card, CardContent, SpacesBoard},
    folios::{FolioAction, FolioFrame, FolioList, FolioRow},
    ArchiveSearch, LibraryDrawer, LibraryField, RailAction, RailFrame, RailLayout, RailSection,
    SearchFrame,
};
use aven_sidebar_view::{
    footer::{Action, Footer, FooterView, Platform, Space},
    heading::{Heading, HeadingView},
    SidebarView,
};
use eidos::{effect, on_cleanup, signal, style, Align, HostIntents, Signal, Ui};
use RailSection::{Archived, Downloads, Folios, Media, Spaces};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000000";
const SPACE: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const TAB: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const PRIVATE: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000010";
const ROWS: &[u8] =
    include_bytes!("../../../platforms/desktop/sidebar-ui/tests/fixtures/sidebar-v1.json");
const ARCHIVE: &str = include_str!("../tests/fixtures/archive-v1.jsonl");
const TRANSFERS: &str =
    include_str!("../../../platforms/desktop/download-view/tests/fixtures/download-v1.jsonl");

#[derive(Clone, Copy, PartialEq, Eq)]
enum Recent {
    Hover,
    Flyout,
}

#[derive(Clone, Copy, PartialEq, Eq)]
struct Route {
    revision: u64,
    section: Option<RailSection>,
    recent: Option<Recent>,
    preview_generation: u64,
    folio_grant: Option<u64>,
}

#[derive(Clone)]
struct Fixture {
    platform: Platform,
    route: Signal<Route>,
    sink: HostIntents,
}

impl Fixture {
    fn go(&self, marker: &str, section: Option<RailSection>) {
        let prior = self.route.get();
        let revision = prior.revision + 1;
        if self.sink.send(marker) {
            self.route.set(Route {
                revision,
                section,
                recent: None,
                preview_generation: 0,
                folio_grant: section.and(prior.folio_grant),
            });
        }
    }

    fn browser(&self, ui: &mut Ui, opening: &str, revision: u64) {
        ui.column(style! {width:300,height:670,align:Align::Stretch}, |ui| {
            let owner = self.clone();
            let presentation = opening.to_owned();
            let mount_heading = |ui: &mut Ui| {
                HeadingView::mount(ui, move |toggle| {
                    let route = owner.route.get();
                    if route.section.is_none()
                        && route.revision == revision
                        && toggle.window == WINDOW
                        && toggle.presentation == presentation
                        && toggle.space == SPACE
                        && !toggle.collapsed
                    {
                        owner.sink.send("collapse");
                    }
                })
            };
            let work = Space {
                id: SPACE.into(),
                label: "Work".into(),
                icon: "\u{F04D}".into(),
            };
            let header = Heading {
                window: WINDOW.into(),
                presentation: opening.into(),
                platform: self.platform,
                space: work.clone(),
                collapsed: false,
                enabled: true,
            };
            let mut sidebar = None;
            ui.column(style! {grow:1,min_height:0}, |ui| {
                sidebar = Some(SidebarView::mount_with_heading_slot(
                    ui,
                    |_| {},
                    None,
                    mount_heading,
                ));
            });
            let (sidebar, heading) = sidebar.unwrap();
            assert!(sidebar.apply_with_heading(&heading, WINDOW, SPACE, Some((header, ROWS))));
            let owner = self.clone();
            let route = self.route.clone();
            ui.for_each_keyed(
                move || {
                    let state = route.get();
                    state
                        .recent
                        .map(|_| state.preview_generation)
                        .into_iter()
                        .collect()
                },
                |generation| *generation,
                move |ui, generation| {
                    owner.transfers(ui, sample_id(revision, generation.get()), Sample::All, true);
                },
            );
            let owner = self.clone();
            let footer = FooterView::mount(ui, move |event| {
                let mut route = owner.route.get();
                if route.section.is_some()
                    || route.revision != revision
                    || route.recent == Some(Recent::Flyout)
                {
                    return;
                }
                match event.action {
                    Action::LibraryDownloads => owner.go("downloads", Some(Downloads)),
                    Action::Downloads if owner.sink.send("flyout") => {
                        route.recent = Some(Recent::Flyout);
                        route.preview_generation += 1;
                        owner.route.set(route);
                    }
                    _ => {}
                }
            });
            assert!(footer.apply(Some(Footer {
                window: WINDOW.into(),
                presentation: opening.into(),
                platform: self.platform,
                right: false,
                selected: SPACE.into(),
                downloads_label: "Downloads".into(),
                spaces: vec![Space {
                    label: "Space Work".into(),
                    ..work
                }],
                new_tab_only: false,
            })));
            on_cleanup(move || drop((heading, sidebar, footer)));
        });
    }

    fn library(&self, ui: &mut Ui, opening: String) {
        let owner = self.clone();
        let body = self.clone();
        let mut drawer = LibraryDrawer::mount(
            ui,
            &opening,
            move |revision, action| {
                if owner.route.get().revision != revision {
                    return;
                }
                match action {
                    RailAction::Back => owner.go("back", None),
                    RailAction::Select(Media) => owner.go("media", Some(Media)),
                    RailAction::Select(Spaces) => owner.go("spaces", Some(Spaces)),
                    RailAction::Select(Archived) => owner.go("archive", Some(Archived)),
                    RailAction::Select(Downloads) => owner.go("downloads", Some(Downloads)),
                    RailAction::Select(Folios) => {
                        if owner.route.get().folio_grant.is_some() {
                            owner.go("folios", Some(Folios));
                        }
                    }
                }
            },
            move |ui, section| body.content(ui, section),
        )
        .unwrap();
        let route = self.route.clone();
        let layout = match self.platform {
            Platform::Mac => RailLayout::Mac,
            Platform::Windows => RailLayout::Windows,
        };
        effect(move || {
            let state = route.get();
            if let Some(selected) = state.section {
                assert!(drawer.update(RailFrame {
                    opening: &opening,
                    revision: state.revision,
                    available: if state.folio_grant.is_some() {
                        &[Media, Downloads, Spaces, Folios, Archived]
                    } else {
                        &[Media, Downloads, Spaces, Archived]
                    },
                    selected,
                    back_help: "Back to Browser",
                    layout
                }));
            }
        });
    }

    fn content(&self, ui: &mut Ui, section: RailSection) {
        let session = format!("BBBBBBBB-BBBB-CCCC-DDDD-{:012X}", self.route.get().revision);
        if section == Spaces {
            let owner = self.clone();
            let expected = session.clone();
            let mut view = SpacesBoard::mount(ui, &session, move |intent| {
                if owner.route.get().section == Some(Spaces)
                    && intent.session == expected
                    && intent.revision == 1
                    && intent.space.as_deref() == Some(SPACE)
                    && matches!(intent.action, BoardAction::Tab(ref id) if id == TAB)
                {
                    owner.go("tab", None);
                }
            })
            .unwrap();
            assert!(view.apply(board(session)));
            on_cleanup(move || drop(view));
            return;
        }
        let label = match section {
            Media => "Search Media & Clipboard",
            Downloads => "Search Downloads",
            Folios => "Search Folios",
            Archived => "Search Archived Tabs",
            _ => unreachable!(),
        };
        let suffix = if self.platform == Platform::Mac {
            "…"
        } else {
            ""
        };
        let projection = signal((0u64, Sample::All));
        let input = projection.clone();
        let owner = self.clone();
        let edit = move |generation, text: String, clear| {
            if owner.route.get().section != Some(section)
                || !owner.sink.send(if clear { "clear" } else { "edit" })
            {
                return false;
            }
            // Only fixed synthetic responses. Query text never crosses the host interface.
            let sample = match (section, text.as_str()) {
                (_, "") => Sample::All,
                (Media, "Studio")
                | (Downloads, "Interrupted")
                | (Archived, "東京")
                | (Folios, "Orbit") => Sample::Match,
                _ => Sample::Empty,
            };
            input.set((generation, sample));
            true
        };
        let opening = self.route.get().revision;
        let prompt = format!("{label}{suffix}");
        if section == Archived {
            let windows = self.platform == Platform::Windows;
            let mut view =
                ArchiveSearch::mount_header(ui, &session, &prompt, false, edit, |_, _| {}).unwrap();
            effect(move || {
                let (generation, sample) = projection.get();
                let token = sample_id(opening, generation);
                let mut data: serde_json::Value =
                    serde_json::from_str(ARCHIVE.lines().next().unwrap()).unwrap();
                data["session"] = token.as_str().into();
                data["rows"].as_array_mut().unwrap().truncate(match sample {
                    Sample::All => 3,
                    Sample::Match => 1,
                    Sample::Empty => 0,
                });
                eidos::untrack(|| {
                    assert!(view.apply(
                        SearchFrame {
                            opening: &session,
                            generation,
                            session: &token,
                            revision: 1,
                            body: Some(&serde_json::to_vec(&data).unwrap())
                        },
                        if windows && sample == Sample::Empty {
                            "No Matches"
                        } else {
                            "No Archived Tabs"
                        },
                        |_| "recent".into()
                    ))
                });
            });
            return;
        }
        let field = LibraryField::mount(ui, &session, &prompt, "", false, edit).unwrap();
        on_cleanup(move || drop(field));
        if section == Folios {
            self.folios(ui, session, projection);
            return;
        }
        let body = self.clone();
        let active = projection.clone();
        ui.for_each_keyed_layout(
            eidos::Layout::Column,
            style! {grow:1,shrink:1,min_height:0,align:Align::Stretch},
            move || vec![projection.get()],
            |p| p.0,
            move |ui, row| {
                ui.style(|| style! {grow:1,min_height:0,align:Align::Stretch});
                let (revision, sample) = row.get();
                let token = sample_id(opening, revision);
                let current = active.clone();
                let route = body.route.clone();
                body.results(ui, section, token, sample, move || {
                    route.get().section == Some(section) && current.get().0 == revision
                });
            },
        );
    }

    // Only the synthetic owner can admit a choice. Recheck access and the live edit
    // before the next reactive update, when old buttons might still be mounted.
    fn folios(&self, ui: &mut Ui, session: String, projection: Signal<(u64, Sample)>) {
        // Deliberately reuse synthetic IDs to exercise stale input after reopening.
        fn entries(sample: Sample) -> impl Iterator<Item = (String, String)> {
            let count = match sample {
                Sample::All => 32,
                Sample::Match => 1,
                Sample::Empty => 0,
            };
            (3..3 + count).map(|i| {
                let title = match i {
                    3 => "Orbit notes".into(),
                    4 => "Board draft".into(),
                    _ => format!("Sketch {i}"),
                };
                (format!("AAAAAAAA-BBBB-CCCC-DDDD-{i:012X}"), title)
            })
        }
        let choices = signal((1u64, None::<String>));
        let current = choices.clone();
        let input = projection.clone();
        let owner = self.clone();
        let mut list = FolioList::mount(ui, &session, move |revision, action| {
            let route = owner.route.get();
            let (generation, sample) = input.get();
            let (version, _) = current.get();
            if route.folio_grant.is_none()
                || route.section != Some(Folios)
                || revision != version + generation
            {
                return;
            }
            let (marker, choice) = match action {
                FolioAction::New => ("folio-new", None),
                FolioAction::Select(id) if entries(sample).any(|(key, _)| key == id) => {
                    ("folio-choice", Some(id))
                }
                _ => return,
            };
            if owner.sink.send(marker) {
                current.set((version + 1, choice));
            }
        })
        .unwrap();
        effect(move || {
            let (generation, sample) = projection.get();
            let (version, choice) = choices.get();
            let rows = entries(sample)
                .map(|(id, title)| FolioRow {
                    selected: choice.as_ref() == Some(&id),
                    id,
                    title,
                    enabled: true,
                })
                .collect();
            eidos::untrack(|| {
                assert!(list.apply(FolioFrame {
                    opening: &session,
                    revision: version + generation,
                    filtered: sample != Sample::All,
                    can_create: true,
                    rows,
                }))
            });
        });
    }

    fn transfers(&self, ui: &mut Ui, session: String, sample: Sample, recent: bool) {
        let (host, index) = match self.platform {
            #[cfg(target_vendor = "apple")]
            Platform::Mac => (Host::Mac, 1),
            #[cfg(not(target_vendor = "apple"))]
            Platform::Mac => unreachable!("Apple transfer templates require AppKit"),
            Platform::Windows => (
                Host::Windows {
                    animations_enabled: signal(false),
                },
                0,
            ),
        };
        let mut view = if recent {
            DownloadView::mount_recent(ui, host, WINDOW, |_| true, |_, _, _| {})
        } else {
            DownloadView::mount(ui, host, WINDOW, |_| true, |_, _, _| {})
        }
        .unwrap();
        let mut data: serde_json::Value =
            serde_json::from_str(TRANSFERS.lines().nth(index).unwrap()).unwrap();
        data["window"] = WINDOW.into();
        data["rows"].as_array_mut().unwrap().retain(|row| {
            sample == Sample::All || (sample == Sample::Match && row["title"] == "Interrupted.zip")
        });
        data["token"] = session.into();
        assert!(view.apply(1, 1, &serde_json::to_vec(&data).unwrap()));
        on_cleanup(move || drop(view));
    }

    fn results(
        &self,
        ui: &mut Ui,
        section: RailSection,
        session: String,
        sample: Sample,
        current: impl Fn() -> bool + 'static,
    ) {
        match section {
            Downloads => {
                self.transfers(ui, session, sample, false);
            }
            Media => {
                let selected = signal((1u64, None::<u64>));
                let selection = selected.clone();
                let sink = self.sink.clone();
                let mut view = MediaList::mount(ui, &session, move |revision, action| {
                    let token = match action {
                        MediaAction::Clipboard(1) => 1,
                        MediaAction::File(2) => 2,
                        _ => return,
                    };
                    if current() && selection.get().0 == revision && sink.send("selection") {
                        selection.set((revision + 1, Some(token)));
                    }
                })
                .unwrap();
                effect(move || {
                    let (revision, choice) = selected.get();
                    let row = |token, title: &str, kind| MediaRow {
                        token,
                        title: title.into(),
                        detail: "Today".into(),
                        kind,
                        temporary: false,
                        selected: choice == Some(token),
                        enabled: true,
                    };
                    assert!(view.apply(MediaFrame {
                        opening: &session,
                        revision,
                        filtered: sample != Sample::All,
                        clipboard: Clipboard::History {
                            paused: false,
                            options: false,
                            rows: if sample == Sample::All {
                                vec![row(1, "Board notes", MediaKind::Text)]
                            } else {
                                vec![]
                            }
                        },
                        files: Files::Recent {
                            loading: false,
                            refresh: false,
                            notice: None,
                            rows: if sample != Sample::Empty {
                                vec![row(2, "Studio.png", MediaKind::Image)]
                            } else {
                                vec![]
                            }
                        },
                    }));
                });
            }
            _ => unreachable!("unavailable destination"),
        }
    }
}

// The synthetic section and edit counters occupy disjoint halves of the ID.
fn sample_id(opening: u64, revision: u64) -> String {
    let raw = format!("{opening:016X}{revision:016X}");
    format!(
        "{}-{}-{}-{}-{}",
        &raw[..8],
        &raw[8..12],
        &raw[12..16],
        &raw[16..20],
        &raw[20..]
    )
}

#[derive(Clone, Copy, PartialEq)]
enum Sample {
    All,
    Match,
    Empty,
}

fn board(session: String) -> BoardFrame {
    BoardFrame {
        session,
        revision: 1,
        can_create: false,
        cards: vec![
            Card {
                id: SPACE.into(),
                active: true,
                left: false,
                right: false,
                edit: false,
                menu: false,
                content: CardContent::Open {
                    name: "Work".into(),
                    symbol: "💼".into(),
                    profile: "Default".into(),
                    tint: None,
                    rows: vec![BoardRow::Tab {
                        id: TAB.into(),
                        title: "Draft".into(),
                        selected: false,
                        enabled: true,
                    }],
                },
            },
            Card {
                id: PRIVATE.into(),
                active: false,
                left: false,
                right: false,
                edit: false,
                menu: false,
                content: CardContent::Locked {
                    name: "Vault".into(),
                    unlock: false,
                },
            },
        ],
    }
}

/// Fixed synthetic window. Transfer or destroy the returned root once on this thread.
#[no_mangle]
pub extern "C" fn aven_workspace_probe_create(platform: u32) -> *mut Ui {
    let platform = match platform {
        #[cfg(target_vendor = "apple")]
        1 => Platform::Mac,
        2 => Platform::Windows,
        _ => return std::ptr::null_mut(),
    };
    eidos::create_app(move || {
        let mut ui = Ui::new("Workspace", "space.aven.workspaceprobe", 1080., 670.);
        let owner = Fixture {
            platform,
            route: signal(Route {
                revision: 1,
                section: None,
                recent: None,
                preview_generation: 0,
                folio_grant: None,
            }),
            sink: ui.host_intents(),
        };
        let route = owner.route.clone();
        let content = owner.clone();
        ui.for_each_keyed(
            move || vec![route.get()],
            // A revoke and a new grant in the same batch still retire the old drawer.
            |r| (r.section.is_some(), r.folio_grant),
            move |ui, item| {
                let state = item.get();
                let opening = format!("AAAAAAAA-BBBB-CCCC-DDDD-{:012X}", state.revision);
                ui.column(style! {width:1080,height:670,align:Align::Stretch}, |ui| {
                    if state.section.is_some() {
                        content.library(ui, opening);
                    } else {
                        content.browser(ui, &opening, state.revision);
                    }
                });
            },
        );
        ui.on_snapshot(move |input| {
            let mut route = owner.route.get();
            match input {
                // Synthetic owner delivery after hover dwell or leave, without a timer.
                b"show-recent" if route.section.is_none() && route.recent.is_none() => {
                    route.preview_generation += 1;
                    route.recent = Some(Recent::Hover);
                    owner.route.set(route);
                }
                b"hide-recent" if route.recent == Some(Recent::Hover) => {
                    route.recent = None;
                    owner.route.set(route);
                }
                b"open-downloads-library" if route.recent == Some(Recent::Flyout) => {
                    owner.go("downloads", Some(Downloads))
                }
                b"allow-sample-folios"
                    if route.section == Some(Downloads) && route.folio_grant.is_none() =>
                {
                    route.revision += 1;
                    route.folio_grant = Some(route.revision);
                    owner.route.set(route);
                }
                b"revoke-sample-folios" if route.folio_grant.is_some() => {
                    route.revision += 1;
                    route.folio_grant = None;
                    if route.section == Some(Folios) {
                        route.section = Some(Downloads);
                    }
                    owner.route.set(route);
                }
                _ => return Err("Unexpected workspace fixture transition".into()),
            }
            Ok(())
        });
        ui
    })
}
