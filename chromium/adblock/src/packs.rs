//! Runtime selection is one atomic snapshot. A cached filter is never an opt-in.
use lorica::{
    Categories, Filter, Snapshot,
    packs::{Pack, Supplements},
};
use std::sync::{
    Arc, LazyLock, OnceLock,
    atomic::{AtomicU8, Ordering},
};

// 4 is reserved for custom builds with Fanboy's Annoyance.
pub const CHANNELS: [(Pack, u8); 3] = [(Pack::Germany, 1), (Pack::Italy, 8), (Pack::Cookie, 2)];
const NO_BASE_ADS: u8 = 16;
static SELECTION: AtomicU8 = AtomicU8::new(0);
static NOTIFY: OnceLock<extern "C" fn()> = OnceLock::new();
static FILTERS: [LazyLock<Filter>; 3] = [const { LazyLock::new(Filter::empty) }; 3];

pub fn supported() -> bool {
    cfg!(feature = "list-updates")
        && option_env!("AVEN_LORICA_FEED").is_none()
        && option_env!("AVEN_LORICA_PUBLIC_KEY").is_none()
        && matches!(option_env!("AVEN_LORICA_EXTRA_LISTS"), None | Some(""))
}

#[unsafe(no_mangle)]
pub extern "C" fn aven_adblock_select_packs(
    mask: u8,
    block_ads: bool,
    notify: Option<extern "C" fn()>,
) {
    if !supported() {
        return;
    }
    if let Some(notify) = notify {
        let _ = NOTIFY.set(notify);
    }
    let next = (mask & 11) | if block_ads { 0 } else { NO_BASE_ADS };
    let before = SELECTION.swap(next, Ordering::AcqRel);
    #[cfg(feature = "list-updates")]
    if (before ^ next) & 11 != 0 {
        crate::updates::selection_changed();
    }
    #[cfg(not(feature = "list-updates"))]
    let _ = before;
}

#[cfg(feature = "list-updates")]
pub fn changed() {
    if let Some(notify) = NOTIFY.get() {
        notify();
    }
}

#[cfg(feature = "list-updates")]
pub fn filter(index: usize) -> &'static Filter {
    &FILTERS[index]
}

#[cfg(feature = "list-updates")]
pub fn selected() -> u8 {
    SELECTION.load(Ordering::Acquire) & 11
}

#[unsafe(no_mangle)]
pub extern "C" fn aven_adblock_pack_revision(bit: u8) -> u64 {
    if !supported() {
        return 0;
    }
    CHANNELS
        .iter()
        .position(|&(_, id)| id == bit)
        .filter(|_| SELECTION.load(Ordering::Acquire) & bit != 0)
        .map_or(0, |index| FILTERS[index].current().revision())
}

/// The native ads gate includes banners. A site exemption or a one-load
/// repair turns off the whole gate. Global switches stay independent.
pub fn with_selection<T>(
    ads: bool,
    trackers: bool,
    act: impl FnOnce(Supplements<'_>, Categories) -> T,
) -> T {
    let mask = SELECTION.load(Ordering::Acquire);
    let enabled = Categories {
        ads: ads && mask & NO_BASE_ADS == 0,
        trackers,
    };
    if !ads || mask & 11 == 0 {
        return act(Supplements::default(), enabled);
    }
    let layers: [Option<Arc<Snapshot>>; 3] = std::array::from_fn(|i| {
        let (pack, bit) = CHANNELS[i];
        (mask & bit != 0 && (enabled.ads || pack == Pack::Cookie)).then(|| FILTERS[i].current())
    });
    let [germany, italy, cookie] = layers.each_ref().map(Option::as_deref);
    act(
        Supplements {
            germany,
            italy,
            cookie,
        },
        enabled,
    )
}

#[unsafe(no_mangle)]
pub extern "C" fn aven_adblock_packs_supported() -> bool {
    supported()
}

/// # Safety
/// The host passes a valid, NUL-terminated preferred language identifier.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn aven_adblock_suggest_pack(locale: *const std::ffi::c_char) -> u8 {
    if locale.is_null() {
        return 0;
    }
    let Ok(value) = unsafe { std::ffi::CStr::from_ptr(locale) }.to_str() else {
        return 0;
    };
    match Pack::suggested(value) {
        Some(Pack::Germany) => 1,
        Some(Pack::Italy) => 8,
        _ => 0,
    }
}
