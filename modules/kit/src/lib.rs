//! A single statically linked bundle supplies the ordered General settings sections.
//! Factories must return a new surface per mount. Registration never invokes them.
pub use eidos;
use std::ffi::{c_char, CStr};

pub struct GeneralSection {
    pub id: &'static CStr,
    pub title: &'static CStr,
    pub build: fn(&mut eidos::Ui, eidos::Signal<Option<Appearance>>),
}

// Keep the ABI independent of Rust's string representation and Eidos's private types.
#[doc(hidden)]
#[repr(C)]
pub struct Metadata {
    pub id: *const c_char,
    pub title: *const c_char,
}

impl GeneralSection {
    #[doc(hidden)]
    pub fn mount(&self) -> *mut eidos::Ui {
        eidos::create_app(|| {
            let mut ui = eidos::Ui::new(
                self.title.to_str().expect("valid section title"),
                self.id.to_str().expect("valid section identifier"),
                480.,
                80.,
            );
            let theme = appearance(&ui);
            (self.build)(&mut ui, theme);
            ui
        })
    }

    #[doc(hidden)]
    pub fn metadata(&self) -> Metadata {
        Metadata {
            id: self.id.as_ptr(),
            title: self.title.as_ptr(),
        }
    }
}

#[doc(hidden)]
pub const fn validate(sections: &[GeneralSection]) {
    assert!(!sections.is_empty(), "an enabled bundle needs a section");
    let mut i = 0;
    while i < sections.len() {
        let id = sections[i].id.to_bytes();
        assert!(
            !id.is_empty() && !sections[i].title.to_bytes().is_empty(),
            "empty section metadata"
        );
        assert!(
            std::str::from_utf8(sections[i].title.to_bytes()).is_ok(),
            "invalid UTF-8 title"
        );
        let mut n = 0;
        while n < id.len() {
            let c = id[n];
            assert!(
                c.is_ascii_lowercase() || c.is_ascii_digit() || c == b'.' || c == b'-',
                "invalid section ID"
            );
            n += 1;
        }
        let mut j = 0;
        while j < i {
            let other = sections[j].id.to_bytes();
            if id.len() == other.len() {
                let mut k = 0;
                while k < id.len() && id[k] == other[k] {
                    k += 1;
                }
                assert!(k != id.len(), "duplicate Aven section ID");
            }
            j += 1;
        }
        i += 1;
    }
}

/// Export the v1 catalog once in the bundle crate. All sections share one Eidos runtime.
#[macro_export]
macro_rules! general_sections {
    ($($section:expr),+ $(,)?) => {
        const SECTIONS: &[$crate::GeneralSection] = &[$($section),+];
        const _: () = $crate::validate(SECTIONS);

        #[no_mangle]
        pub extern "C" fn aven_general_count_v1() -> usize { SECTIONS.len() }

        #[no_mangle]
        pub extern "C" fn aven_general_info_v1(index: usize) -> $crate::Metadata {
            match SECTIONS.get(index) {
                Some(section) => section.metadata(),
                None => $crate::Metadata { id: std::ptr::null(), title: std::ptr::null() },
            }
        }

        #[no_mangle]
        pub extern "C" fn aven_general_create_v1(index: usize) -> *mut $crate::eidos::Ui {
            SECTIONS.get(index).map_or(std::ptr::null_mut(), $crate::GeneralSection::mount)
        }

        // Eidos external hosts also link the conventional default factory.
        #[no_mangle]
        pub extern "C" fn eidos_app_create() -> *mut $crate::eidos::Ui {
            aven_general_create_v1(0)
        }
    };
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Appearance {
    Light,
    Dark,
}

/// This slot receives only the host appearance. No profile or device data crosses the boundary.
fn appearance(ui: &eidos::Ui) -> eidos::Signal<Option<Appearance>> {
    let value = eidos::signal(None);
    let incoming = value.clone();
    ui.on_snapshot(move |bytes| {
        let appearance = match bytes {
            [1, 0] => Appearance::Light,
            [1, 1] => Appearance::Dark,
            _ => return Err("Unsupported General settings snapshot".into()),
        };
        incoming.set(Some(appearance));
        Ok(())
    });
    value
}

pub fn open_keyboard_shortcuts(ui: &eidos::Ui) -> impl FnMut() + 'static {
    let intents = ui.host_intents();
    move || {
        intents.send([1, 1]);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const SECTION: GeneralSection = GeneralSection {
        id: c"example.valid",
        title: c"Valid",
        build: |_, _| panic!("validation mounted a view"),
    };

    #[test]
    fn registration_does_not_create_a_view() {
        validate(&[SECTION]);
    }

    #[test]
    #[should_panic(expected = "duplicate Aven section ID")]
    fn rejects_duplicate_ids() {
        validate(&[SECTION, SECTION]);
    }

    #[test]
    #[should_panic(expected = "invalid section ID")]
    fn rejects_invalid_ids() {
        validate(&[GeneralSection {
            id: c"bad id",
            ..SECTION
        }]);
    }
}
