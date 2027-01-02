use super::*;
use aven_desktop_view::page_loading::{LoadState::*, PageLoadingIndicator};
use eidos::{signal, Color};
use std::num::NonZeroU64;

const LABEL: &str = "Loading page";
const PAGE: NonZeroU64 = NonZeroU64::MIN;

fn mount(host: Host) -> (Ui, PageLoadingIndicator) {
    let mut ui = Ui::new("Pane", "space.aven.synthetic", 300., 200.);
    let mut badge = PageLoadingIndicator::mount(&mut ui, host, signal(Color::rgb(0xf8f8f8)));
    assert!(badge.bind(1, Some(PAGE)));
    (ui, badge)
}

fn environment(ui: &mut Ui, words: &[u32]) {
    let data: Vec<_> = words.iter().copied().flat_map(u32::to_le_bytes).collect();
    let bytes = Bytes {
        data: data.as_ptr(),
        len: data.len(),
    };
    // SAFETY: the synthetic environment is borrowed during this synchronous call only.
    assert_eq!(unsafe { eidos::eidos_ui_environment(ui, bytes) }, 1);
}

fn updates(ui: &mut Ui) -> Vec<(u32, u32, u32, f64)> {
    let mut commands = Commands::default();
    let mut result = Vec::new();
    // SAFETY: inspect borrowed native properties before another UI operation.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        assert!(commands.len == 0 || !commands.data.is_null());
        for i in 0..commands.len {
            let c = &*commands.data.add(i);
            assert!(!matches!(c.op, 13 | 30));
            if matches!(c.op, 0 | 8) && c.kind == 9 {
                let ext = c.native_extension;
                assert!(!ext.name.data.is_null() && !ext.properties.data.is_null());
                assert_eq!(ext.name.len, b"dev.eidos.progress-ring".len());
                assert_eq!(ext.properties.len, 12);
                assert_eq!(
                    std::slice::from_raw_parts(ext.name.data, ext.name.len),
                    b"dev.eidos.progress-ring"
                );
                assert_eq!(ext.version, 1);
                let data = std::slice::from_raw_parts(ext.properties.data, ext.properties.len);
                let mode = u32::from_le_bytes(data[..4].try_into().unwrap());
                let value = f64::from_le_bytes(data[4..].try_into().unwrap());
                result.push((c.id, c.op, mode, value));
            }
        }
    }
    result
}

fn hidden(ui: &Ui) {
    assert!(ui.inspect().iter().all(|n| n.label != LABEL && n.kind != 9));
}

#[test]
fn measured_and_unknown_progress_keep_one_accessible_native_ring() {
    for host in [Host::Mac, Host::Windows] {
        let (mut ui, mut badge) = mount(host);
        hidden(&ui);
        assert!(badge.update(1, PAGE, 1, Loading(0.25)));
        let id = node(&ui, LABEL).id;
        assert_eq!(updates(&mut ui), [(id, 0, 0, 0.25)]);
        environment(&mut ui, &[1, 1, 1]);
        for (i, estimate) in [1., f64::NAN, -1., f64::INFINITY, 0., 1.1]
            .into_iter()
            .enumerate()
        {
            assert!(badge.update(1, PAGE, 2 + i as u64, Loading(estimate)));
            assert_eq!(node(&ui, LABEL).id, id);
        }
        assert_eq!(updates(&mut ui), [(id, 8, 1, 0.)]);
        environment(&mut ui, &[1, 1, 2]);
        assert_eq!(updates(&mut ui), [(id, 8, 4, 0.)]);
        assert!(badge.update(1, PAGE, 8, Loading(0.75)));
        assert_eq!(updates(&mut ui), [(id, 8, 0, 0.75)]);
        assert!(badge.update(1, PAGE, 9, Loading(1.)));
        assert_eq!(updates(&mut ui), [(id, 8, 4, 0.)]);
        environment(&mut ui, &[1, 1, 1]);
        assert_eq!(updates(&mut ui), [(id, 8, 1, 0.)]);
    }
}

#[test]
fn placement_follows_pane_geometry_and_windows_minimum() {
    for host in [Host::Mac, Host::Windows] {
        let (mut ui, mut badge) = mount(host);
        assert!(badge.update(1, PAGE, 1, Loading(0.5)));
        let ring = node(&ui, LABEL);
        updates(&mut ui);
        let frames = layout(&mut ui, 300., 200.);
        let bounds = |id| {
            let f = frames.iter().find(|f| f.id == id).unwrap();
            (f.x, f.y, f.width, f.height)
        };
        assert_eq!(bounds(ring.parent.unwrap()), (248., 16., 36., 36.));
        assert_eq!(bounds(ring.id), (257., 25., 18., 18.));
        for (width, height) in [(55., 100.), (100., 55.)] {
            layout(&mut ui, width, height);
            match host {
                Host::Mac => assert_eq!(node(&ui, LABEL).id, ring.id),
                Host::Windows => hidden(&ui),
            }
            layout(&mut ui, 56., 56.);
            assert_eq!(node(&ui, LABEL).kind, 9);
        }
    }
}

#[test]
fn stale_loads_and_conflicting_bindings_cannot_repopulate_a_pane() {
    let other = NonZeroU64::new(2).unwrap();
    for host in [Host::Mac, Host::Windows] {
        let (ui, mut badge) = mount(host);
        assert!(badge.update(1, PAGE, 1, Loading(0.5)));
        let first = node(&ui, LABEL).id;
        eidos::batch(|| {
            assert!(badge.bind(2, Some(PAGE)));
            assert!(badge.update(2, PAGE, 1, Loading(0.5)));
        });
        assert_ne!(node(&ui, LABEL).id, first);
        assert!(!badge.bind(1, None));
        assert!(!badge.update(1, PAGE, 9, Stopped));
        assert!(!badge.update(2, PAGE, 1, Hidden));
        let next = node(&ui, LABEL).id;
        assert!(badge.update(2, PAGE, 2, Hidden));
        hidden(&ui);
        assert!(badge.update(2, PAGE, 3, Loading(0.5)));
        assert_ne!(node(&ui, LABEL).id, next);
        assert!(!badge.bind(2, Some(other)));
        hidden(&ui);
        assert!(!badge.update(2, PAGE, 4, Loading(0.5)));
        assert!(badge.bind(3, Some(other)));
        assert!(badge.update(3, other, 1, Loading(0.5)));
        assert!(!badge.update(3, PAGE, 2, Loading(0.5)));
        hidden(&ui);
        assert!(badge.bind(4, Some(PAGE)));
        assert!(badge.update(4, PAGE, 1, Loading(0.1)));
        assert!(badge.update(4, PAGE, 2, Stopped));
        hidden(&ui);
        assert!(!badge.update(4, PAGE, 3, Loading(0.9)));
        assert!(badge.bind(5, Some(PAGE)));
        assert!(badge.update(5, PAGE, 1, Loading(0.3)));
        assert!(badge.bind(6, None));
        hidden(&ui);
        assert!(badge.bind(7, Some(PAGE)));
        assert!(badge.update(7, PAGE, 1, Loading(0.1)));
        drop(badge);
        hidden(&ui);
    }
}

#[test]
fn adaptive_surface_tracks_owner_color_and_native_windows_palette() {
    for host in [Host::Mac, Host::Windows] {
        let mut ui = Ui::new("Pane", "space.aven.synthetic", 300., 200.);
        let background = signal(Color::rgb(0xffffff));
        let mut badge = PageLoadingIndicator::mount(&mut ui, host, background.clone());
        assert!(badge.bind(1, Some(PAGE)));
        assert!(badge.update(1, PAGE, 1, Loading(0.)));
        let ring = node(&ui, LABEL);
        assert_eq!(updates(&mut ui), [(ring.id, 0, 4, 0.)]);
        background.set(Color::rgb(0x202020));
        environment(&mut ui, &[2, 2, 2, 1, 0xffffffff, 0x112233ff]);
        let mut commands = Commands::default();
        let mut surface = None;
        // SAFETY: copy only scalar colors and geometry from this owned UI.
        unsafe {
            assert_eq!(eidos_ui_updates(&mut ui, &mut commands), 1);
            assert!(commands.len == 0 || !commands.data.is_null());
            for i in 0..commands.len {
                let c = &*commands.data.add(i);
                if c.op == 5 && Some(c.id) == ring.parent {
                    surface = Some((c.appearance.background_rgba, c.appearance.corner_radius));
                }
            }
        }
        let expected = match host {
            Host::Mac => 0x202020ff,
            Host::Windows => 0x112233ff,
        };
        assert_eq!(surface, Some((expected, 18.)));
        assert_eq!(node(&ui, LABEL).id, ring.id);
    }
}
