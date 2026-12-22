//! Statically linked Aven modules. Reading a catalog never activates a module or constructs UI.
pub mod account;
pub use eidos;
use std::ffi::{c_char, CStr};

pub const OPEN_SHORTCUTS: u32 = 1;
pub const ACCOUNT_STATUS: u32 = 2;
pub const BILLING: u32 = 4;
/// Request account setup confirmation. Requires ACCOUNT_STATUS.
pub const SUBSCRIPTION: u32 = 8;
/// A service with no settings UI. Combine with ACCOUNT_STATUS for browser-wide subscription changes.
pub const BROWSER_SERVICE: u32 = 16;
pub const PREFERENCES: u32 = 32;

pub struct Module {
    pub id: &'static CStr,
    pub requires: &'static [&'static CStr],
    pub capabilities: u32,
    /// Return None on failure. Drop releases per-host resources after all surfaces close.
    pub start: fn() -> Option<Box<dyn Service>>,
    pub general: &'static [Section],
}

/// Services can live without a Settings surface. Teardown belongs in Drop.
pub trait Service {
    fn account_changed(&mut self, _status: AccountStatus) {}
}

impl Service for () {}

pub fn stateless() -> Option<Box<dyn Service>> {
    Some(Box::new(()))
}

pub struct Section<T = HostState> {
    pub id: &'static CStr,
    pub title: &'static CStr,
    pub build: fn(&mut eidos::Ui, T),
}

pub type GeneralSection = Section<eidos::Signal<Option<Appearance>>>;

#[derive(Clone, Debug, PartialEq, serde::Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SubscriptionOffer {
    pub months: u8,
    pub currency: String,
    pub amount: u32,
}

fn decode_offers(bytes: &[u8]) -> Option<Vec<SubscriptionOffer>> {
    if bytes.len() > 512 {
        return None;
    }
    let list: Vec<SubscriptionOffer> = serde_json::from_slice(bytes).ok()?;
    if !(1..=3).contains(&list.len()) {
        return None;
    }
    for (i, offer) in list.iter().enumerate() {
        if !matches!(offer.months, 1 | 3 | 12)
            || list[..i].iter().any(|p| p.months == offer.months)
            || !(1..=99_999_999).contains(&offer.amount)
            || offer.currency.len() != 3
            || !offer.currency.bytes().all(|c| c.is_ascii_lowercase())
        {
            return None;
        }
    }
    Some(list)
}

pub struct HostState {
    pub offers: eidos::Signal<Vec<SubscriptionOffer>>,
    pub preferences: eidos::Signal<Vec<String>>,
    pub appearance: eidos::Signal<Option<Appearance>>,
    pub account: eidos::Signal<Option<AccountStatus>>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Appearance {
    Light,
    Dark,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum AccountStatus {
    Unverified,
    Connected,
    NeedsSubscription,
    Entitled,
    Closed,
}

fn status_from_byte(byte: u8) -> Option<AccountStatus> {
    match byte {
        1 => Some(AccountStatus::Unverified),
        2 => Some(AccountStatus::Connected),
        3 => Some(AccountStatus::NeedsSubscription),
        4 => Some(AccountStatus::Entitled),
        5 => Some(AccountStatus::Closed),
        _ => None,
    }
}

fn decode(bytes: &[u8], wants_account: bool) -> Option<(Appearance, Option<AccountStatus>)> {
    let (theme, account) = match bytes {
        [1, theme] if !wants_account => (theme, None),
        [2, theme, status] if wants_account => (theme, Some(status_from_byte(*status)?)),
        _ => return None,
    };
    Some((
        match theme {
            0 => Appearance::Light,
            1 => Appearance::Dark,
            _ => return None,
        },
        account,
    ))
}

impl HostState {
    fn new(
        ui: &eidos::Ui,
        wants_account: bool,
        wants_preferences: bool,
        wants_prices: bool,
    ) -> Self {
        let offers = eidos::signal(Vec::<SubscriptionOffer>::new());
        let prices = offers.clone();
        let appearance = eidos::signal(None);
        let account = eidos::signal(None);
        let preferences = eidos::signal(Vec::<String>::new());
        let settings = preferences.clone();
        let theme = appearance.clone();
        let status = account.clone();
        ui.on_snapshot(move |bytes| {
            let mut catalog = vec![];
            let (mode, state, enabled) = match bytes {
                [4, theme, status @ (1 | 3), rows @ ..] if wants_account && wants_prices => {
                    let (mode, state) =
                        decode(&[2, *theme, *status], true).ok_or("Invalid theme")?;
                    catalog = decode_offers(rows).ok_or("Invalid subscription offers")?;
                    (mode, state, vec![])
                }
                [3, theme, 4, keys @ ..] if wants_account && wants_preferences => {
                    let (mode, state) = decode(&[2, *theme, 4], true).ok_or("Invalid theme")?;
                    let keys: Vec<String> =
                        serde_json::from_slice(keys).map_err(|_| "Invalid preference list")?;
                    (mode, state, keys)
                }
                _ => {
                    let (mode, state) =
                        decode(bytes, wants_account).ok_or("Unsupported Aven snapshot")?;
                    (mode, state, vec![])
                }
            };
            prices.set(catalog);
            settings.set(enabled);
            theme.set(Some(mode));
            status.set(state);
            Ok(())
        });
        Self {
            appearance,
            account,
            offers,
            preferences,
        }
    }
}

#[test]
fn offer_projection_rejects_unknown_or_repeated_intervals() {
    assert!(decode_offers(br#"[{"months":3,"amount":2510,"currency":"usd"}]"#).is_some());
    assert!(decode_offers(br#"[{"months":2,"amount":2510,"currency":"usd"}]"#).is_none());
    assert!(decode_offers(br#"[{"months":1,"amount":2510,"currency":"usd"},{"months":1,"amount":2510,"currency":"usd"}]"#).is_none());
}

pub fn open_keyboard_shortcuts(ui: &eidos::Ui) -> impl FnMut() + 'static {
    let intents = ui.host_intents();
    move || {
        intents.send([1, 1]);
    }
}

#[doc(hidden)]
#[repr(C)]
pub struct Metadata {
    pub id: *const c_char,
    pub title: *const c_char,
}

#[doc(hidden)]
#[repr(C)]
pub struct ModuleInfo {
    pub id: *const c_char,
    pub capabilities: u32,
    pub dependency_count: usize,
    pub first_section: usize,
    pub section_count: usize,
}

#[doc(hidden)]
pub struct Instance {
    state: Box<dyn Service>,
    wants_account: bool,
}

impl Instance {
    pub fn update(&mut self, byte: u8) {
        if self.wants_account {
            if let Some(status) = status_from_byte(byte) {
                self.state.account_changed(status);
            }
        }
    }
}

#[doc(hidden)]
pub fn start(module: &Module) -> *mut Instance {
    (module.start)().map_or(std::ptr::null_mut(), |state| {
        Box::into_raw(Box::new(Instance {
            state,
            wants_account: module.capabilities & ACCOUNT_STATUS != 0,
        }))
    })
}

#[doc(hidden)]
pub fn section(modules: &[Module], index: usize) -> Option<(&Module, &Section)> {
    modules
        .iter()
        .flat_map(|m| m.general.iter().map(move |s| (m, s)))
        .nth(index)
}

#[doc(hidden)]
pub fn mount(module: &Module, section: &Section) -> *mut eidos::Ui {
    eidos::create_app(|| {
        let mut ui = eidos::Ui::new(
            section.title.to_str().expect("valid section title"),
            section.id.to_str().expect("valid section identifier"),
            480.,
            80.,
        );
        let state = HostState::new(
            &ui,
            module.capabilities & ACCOUNT_STATUS != 0,
            module.capabilities & PREFERENCES != 0,
            module.capabilities & (SUBSCRIPTION | BILLING) != 0,
        );
        (section.build)(&mut ui, state);
        ui
    })
}

const fn valid(id: &CStr) {
    let bytes = id.to_bytes();
    assert!(!bytes.is_empty(), "empty Aven ID");
    let mut n = 0;
    while n < bytes.len() {
        let c = bytes[n];
        assert!(
            c.is_ascii_lowercase() || c.is_ascii_digit() || c == b'.' || c == b'-',
            "invalid Aven ID"
        );
        n += 1;
    }
}

const fn same(a: &CStr, b: &CStr) -> bool {
    let (a, b) = (a.to_bytes(), b.to_bytes());
    if a.len() != b.len() {
        return false;
    }
    let mut k = 0;
    while k < a.len() {
        if a[k] != b[k] {
            return false;
        }
        k += 1;
    }
    true
}

#[doc(hidden)]
pub const fn validate(modules: &[Module]) {
    assert!(!modules.is_empty(), "empty Aven bundle");
    let mut i = 0;
    while i < modules.len() {
        let m = &modules[i];
        valid(m.id);
        let mut j = 0;
        while j < i {
            assert!(!same(m.id, modules[j].id), "duplicate Aven module ID");
            j += 1;
        }
        j = 0;
        while j < m.requires.len() {
            valid(m.requires[j]);
            j += 1;
        }
        j = 0;
        while j < m.general.len() {
            let s = &m.general[j];
            valid(s.id);
            assert!(
                !s.title.to_bytes().is_empty() && std::str::from_utf8(s.title.to_bytes()).is_ok(),
                "invalid section title"
            );
            let mut k = 0;
            while k <= i {
                let mut n = 0;
                while n < modules[k].general.len() && (k < i || n < j) {
                    assert!(
                        !same(s.id, modules[k].general[n].id),
                        "duplicate Aven section ID"
                    );
                    n += 1;
                }
                k += 1;
            }
            j += 1;
        }
        i += 1;
    }
}

#[macro_export]
macro_rules! aven_modules {
    ($($module:expr),+ $(,)?) => {
        $crate::aven_modules![@brand $crate::account::INDEPENDENT; $($module),+];
    };
    (@identity) => {
        $crate::aven_modules![@export $crate::account::INDEPENDENT; ];
    };
    (@brand $brand:expr; $($module:expr),+ $(,)?) => {
        $crate::aven_modules![@export $brand; $($module),+];
        const _: () = $crate::validate(MODULES);
    };
    (@export $brand:expr; $($module:expr),* $(,)?) => {
        const MODULES: &[$crate::Module] = &[$($module),*];
        const ACCOUNT_BRAND: $crate::account::Brand = $brand;
        #[no_mangle]
        pub extern "C" fn aven_account_create_v1() -> *mut $crate::eidos::Ui {
            $crate::account::create(ACCOUNT_BRAND)
        }
        #[no_mangle]
        pub extern "C" fn aven_account_configuration_v1() -> $crate::account::Configuration {
            ACCOUNT_BRAND.configuration()
        }
        #[no_mangle]
        pub extern "C" fn aven_account_devices_v1(active:u8)->u8{
            u8::from((ACCOUNT_BRAND.allows_devices)(active==1))
        }
        #[no_mangle]
        pub extern "C" fn aven_account_position_v1(index:usize,active:u8)->i32{
            MODULES.get(index).map_or(-1,|module|(ACCOUNT_BRAND.position)(module.id,active==1))
        }

        #[no_mangle]
        pub extern "C" fn aven_module_count_v1() -> usize { MODULES.len() }

        #[no_mangle]
        pub extern "C" fn aven_module_info_v1(index: usize) -> $crate::ModuleInfo {
            match MODULES.get(index) {
                Some(m) => $crate::ModuleInfo {
                    id: m.id.as_ptr(), capabilities: m.capabilities, dependency_count: m.requires.len(),
                    first_section: MODULES[..index].iter().map(|v| v.general.len()).sum(),
                    section_count: m.general.len(),
                },
                None => $crate::ModuleInfo {id: std::ptr::null(), capabilities: 0, dependency_count: 0, first_section: 0, section_count: 0},
            }
        }

        #[no_mangle]
        pub extern "C" fn aven_module_dependency_v1(index: usize, dependency: usize) -> *const std::ffi::c_char {
            MODULES.get(index).and_then(|m| m.requires.get(dependency)).map_or(std::ptr::null(), |id| id.as_ptr())
        }

        #[no_mangle]
        pub extern "C" fn aven_module_start_v1(index: usize) -> *mut $crate::Instance {
            MODULES.get(index).map_or(std::ptr::null_mut(), $crate::start)
        }

        /// # Safety
        /// Pass only an exclusively held live handle on its creating thread.
        #[no_mangle]
        pub unsafe extern "C" fn aven_module_account_v1(instance: *mut $crate::Instance, status: u8) {
            if let Some(instance) = unsafe { instance.as_mut() } { instance.update(status); }
        }

        /// # Safety
        /// Pass only a live handle from this bundle once, on its creating thread.
        #[no_mangle]
        pub unsafe extern "C" fn aven_module_stop_v1(instance: *mut $crate::Instance) {
            if !instance.is_null() { drop(unsafe { Box::from_raw(instance) }); }
        }

        #[no_mangle]
        pub extern "C" fn aven_general_count_v1() -> usize { MODULES.iter().map(|m| m.general.len()).sum() }

        #[no_mangle]
        pub extern "C" fn aven_general_info_v1(index: usize) -> $crate::Metadata {
            match $crate::section(MODULES, index) {
                Some((_, s)) => $crate::Metadata { id: s.id.as_ptr(), title: s.title.as_ptr() },
                None => $crate::Metadata { id: std::ptr::null(), title: std::ptr::null() },
            }
        }

        #[no_mangle]
        pub extern "C" fn aven_general_create_v1(index: usize) -> *mut $crate::eidos::Ui {
            $crate::section(MODULES, index).map_or(std::ptr::null_mut(), |(m, s)| $crate::mount(m, s))
        }

        #[no_mangle]
        pub extern "C" fn eidos_app_create() -> *mut $crate::eidos::Ui {
            if MODULES.is_empty(){aven_account_create_v1()}else{aven_general_create_v1(0)}
        }
    };
}

/// Compatibility for the original appearance-only example API.
#[macro_export]
macro_rules! general_sections {
    ($($section:expr),+ $(,)?) => {
        $crate::aven_modules![$crate::Module {
            id: c"aven.general", requires: &[], capabilities: $crate::OPEN_SHORTCUTS,
            start: $crate::stateless,
            general: &[$($crate::Section {
                id: ($section).id, title: ($section).title,
                build: |ui, state| (($section).build)(ui, state.appearance)
            }),+],
        }];
    };
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicUsize, Ordering};

    static STOPPED: AtomicUsize = AtomicUsize::new(0);
    static UPDATES: AtomicUsize = AtomicUsize::new(0);
    struct Resource;
    impl Service for Resource {
        fn account_changed(&mut self, status: AccountStatus) {
            if status == AccountStatus::Entitled {
                UPDATES.fetch_add(1, Ordering::SeqCst);
            }
        }
    }
    impl Drop for Resource {
        fn drop(&mut self) {
            STOPPED.fetch_add(1, Ordering::SeqCst);
        }
    }

    const SERVICE: Module = Module {
        id: c"service",
        requires: &[],
        capabilities: 0,
        general: &[],
        start: || Some(Box::new(Resource)),
    };
    const PANEL: Module = Module {
        id: c"panel",
        requires: &[c"service"],
        capabilities: ACCOUNT_STATUS,
        start: || None,
        general: &[Section {
            id: c"panel.account",
            title: c"Account",
            build: |_, _| panic!("mounted during registration"),
        }],
    };
    aven_modules![
        SERVICE,
        PANEL,
        Module {
            id: c"observer",
            capabilities: ACCOUNT_STATUS,
            ..SERVICE
        }
    ];

    #[test]
    fn registration_does_not_create_a_view() {
        assert_eq!(aven_module_count_v1(), 3);
        assert_eq!(aven_general_count_v1(), 1);
        let panel = aven_module_info_v1(1);
        assert_eq!(
            (
                panel.first_section,
                panel.section_count,
                panel.dependency_count
            ),
            (0, 1, 1)
        );
        assert_eq!(panel.capabilities, ACCOUNT_STATUS);
        assert_eq!(
            unsafe { CStr::from_ptr(aven_module_dependency_v1(1, 0)) },
            c"service"
        );
        assert!(aven_module_info_v1(3).id.is_null());
        assert!(aven_module_dependency_v1(0, 0).is_null());
        assert!(aven_general_info_v1(1).title.is_null());
        assert!(aven_general_create_v1(1).is_null());
    }

    #[test]
    fn resources_belong_to_one_activation() {
        assert!(aven_module_start_v1(1).is_null());
        assert!(aven_module_start_v1(3).is_null());
        let first = aven_module_start_v1(0);
        let second = aven_module_start_v1(2);
        assert!(!first.is_null() && !second.is_null() && first != second);
        unsafe {
            aven_module_account_v1(first, 4);
            aven_module_account_v1(second, 0);
            aven_module_account_v1(second, 4);
            aven_module_stop_v1(second);
        }
        assert_eq!(UPDATES.load(Ordering::SeqCst), 1);
        assert_eq!(STOPPED.load(Ordering::SeqCst), 1);
        unsafe { aven_module_stop_v1(first) };
        assert_eq!(STOPPED.load(Ordering::SeqCst), 2);
    }

    #[test]
    #[should_panic(expected = "duplicate Aven module ID")]
    fn rejects_duplicate_modules() {
        validate(&[PANEL, PANEL]);
    }

    #[test]
    #[should_panic(expected = "duplicate Aven section ID")]
    fn rejects_duplicate_ids() {
        validate(&[
            PANEL,
            Module {
                id: c"other",
                ..PANEL
            },
        ]);
    }

    #[test]
    #[should_panic(expected = "invalid Aven ID")]
    fn rejects_invalid_ids() {
        validate(&[Module {
            id: c"bad id",
            ..PANEL
        }]);
    }

    #[test]
    fn only_accepts_negotiated_snapshot_shape() {
        assert_eq!(decode(&[1, 0], false), Some((Appearance::Light, None)));
        assert_eq!(
            decode(&[2, 1, 4], true),
            Some((Appearance::Dark, Some(AccountStatus::Entitled)))
        );
        assert!(decode(&[1, 0], true).is_none());
        assert!(decode(&[2, 1, 4], false).is_none());
        for bytes in [
            &[2, 0, 0][..],
            &[2, 0, 6],
            &[2, 2, 1],
            &[2, 0, 1, 0],
            &[],
            &[3, 0, 2],
        ] {
            assert!(decode(bytes, true).is_none());
        }
    }
}
