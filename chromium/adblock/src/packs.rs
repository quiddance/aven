//! Runtime selection is one atomic snapshot. A cached filter is never an opt-in.
use lorica::{
    Categories, Filter, Snapshot,
    packs::{Pack, Selection},
};
use std::sync::{
    Arc, LazyLock, OnceLock,
    atomic::{AtomicU8, Ordering},
};

// The legacy Fanboy bit is unavailable in production subscriptions.
// Strip it from host input before using it as an internal flag.
const NO_BASE_ADS: u8 = 4;
const PACK_MASK: u8 = !NO_BASE_ADS;
pub const CHANNELS: [(Pack, u8); 7] = [
    (Pack::Germany, 1),
    (Pack::Italy, 8),
    (Pack::China, 16),
    (Pack::Dutch, 32),
    (Pack::Portuguese, 64),
    (Pack::Spanish, 128),
    (Pack::Cookie, 2),
];
static SELECTION: AtomicU8 = AtomicU8::new(0);
static NOTIFY: OnceLock<extern "C" fn()> = OnceLock::new();
static FILTERS: [LazyLock<Filter>; CHANNELS.len()] =
    [const { LazyLock::new(Filter::empty) }; CHANNELS.len()];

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
    let next = (mask & PACK_MASK) | if block_ads { 0 } else { NO_BASE_ADS };
    let before = SELECTION.swap(next, Ordering::AcqRel);
    #[cfg(feature = "list-updates")]
    if (before ^ next) & PACK_MASK != 0 {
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
    SELECTION.load(Ordering::Acquire) & PACK_MASK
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
    act: impl FnOnce(Selection<'_>, Categories) -> T,
) -> T {
    let mask = SELECTION.load(Ordering::Acquire);
    let enabled = Categories {
        ads: ads && mask & NO_BASE_ADS == 0,
        trackers,
    };
    if !ads || mask & PACK_MASK == 0 {
        return act(Selection::default(), enabled);
    }
    let layers: [Option<Arc<Snapshot>>; CHANNELS.len()] = std::array::from_fn(|i| {
        let (pack, bit) = CHANNELS[i];
        (mask & bit != 0 && (enabled.ads || pack == Pack::Cookie)).then(|| FILTERS[i].current())
    });
    let [de, it, zh, nl, pt, es, cookie] = layers.each_ref().map(Option::as_deref);
    act(
        Selection {
            regions: [de, it, zh, nl, pt, es],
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
    let suggested = Pack::suggested(value);
    CHANNELS
        .iter()
        .find(|(pack, _)| Some(*pack) == suggested)
        .map_or(0, |(_, bit)| *bit)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_production_pack_has_a_distinct_bit() {
        let mut mask = 0;
        for (pack, bit) in CHANNELS {
            assert!(bit.is_power_of_two() && mask & bit == 0);
            assert!(Pack::ALL.contains(&pack));
            mask |= bit;
        }
        assert_eq!(mask, PACK_MASK);
        assert_eq!(CHANNELS.last(), Some(&(Pack::Cookie, 2)));
        for (locale, expected) in [
            (c"es-MX", 128),
            (c"pt-BR", 64),
            (c"nl-BE", 32),
            (c"zh-Hans", 16),
            (c"en-GB", 0),
        ] {
            assert_eq!(
                unsafe { aven_adblock_suggest_pack(locale.as_ptr()) },
                expected
            );
        }
    }
}
