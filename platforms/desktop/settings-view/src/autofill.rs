//! Owner-projected switches and manager actions. The view never receives saved details or profile identities.
use crate::preferences::{present, Binding, Group, PageStyle};
use aven_desktop_identity::Id;
use eidos::{style, Ui};
use serde::{Deserialize, Deserializer};

#[derive(Clone, Copy, Deserialize, PartialEq)]
#[serde(deny_unknown_fields)]
struct Switch {
    checked: bool,
    enabled: bool,
}

// Omission hides a switch. Require a named object so a positional array
// cannot accidentally exchange a saved value and the owner's permission.
fn switch<'de, D: Deserializer<'de>>(data: D) -> Result<Option<Switch>, D::Error> {
    struct Named;
    impl<'de> serde::de::Visitor<'de> for Named {
        type Value = Switch;
        fn expecting(&self, out: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
            out.write_str("a switch object")
        }
        fn visit_map<M: serde::de::MapAccess<'de>>(self, map: M) -> Result<Switch, M::Error> {
            Switch::deserialize(serde::de::value::MapAccessDeserializer::new(map))
        }
    }
    data.deserialize_map(Named).map(Some)
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct Frame {
    version: u8,
    window: Id,
    session: Id,
    revision: u64,
    style: String,
    #[serde(default, deserialize_with = "switch")]
    password_suggestions: Option<Switch>,
    #[serde(default, deserialize_with = "switch")]
    offer_to_save_passwords: Option<Switch>,
    #[serde(default, deserialize_with = "switch")]
    automatic_sign_in: Option<Switch>,
    #[serde(default, deserialize_with = "switch")]
    fill_addresses: Option<Switch>,
    #[serde(default, deserialize_with = "switch")]
    fill_payment_methods: Option<Switch>,
    #[serde(default, deserialize_with = "present")]
    managers: Option<bool>,
}

#[derive(Clone, PartialEq)]
struct Controls {
    mac: bool,
    password_suggestions: Option<Switch>,
    offer_to_save_passwords: Option<Switch>,
    automatic_sign_in: Option<Switch>,
    fill_addresses: Option<Switch>,
    fill_payment_methods: Option<Switch>,
    managers: Option<bool>,
}

impl Controls {
    fn passwords(&self) -> bool {
        self.managers.is_some()
            || self.password_suggestions.is_some()
            || self.offer_to_save_passwords.is_some()
            || self.automatic_sign_in.is_some()
    }

    fn forms(&self) -> bool {
        self.managers.is_some()
            || self.fill_addresses.is_some()
            || self.fill_payment_methods.is_some()
    }
}

const SECURE: &str =
    "Password saving and filling are available on secure sites in regular windows.";
const SUGGESTIONS: &str =
    "Use Autofill in Page Actions for saved logins. Some logins also appear in sign-in forms.";

fn caption(ui: &mut Ui, text: &'static str) {
    ui.text(move || text.into())
        .style(|| style! {secondary_text: true});
}

fn render(ui: &mut Ui, controls: Controls, binding: Binding) -> impl Fn() -> bool {
    let toggle = |ui: &mut Ui, field, title: &'static str, state: Option<Switch>| {
        if let Some(state) = state {
            binding.toggle(ui, title, field, state.checked, state.enabled);
        }
    };
    let manager = |ui: &mut Ui, key, mac_title, windows_title| {
        if let Some(enabled) = controls.managers {
            let (title, style) = if controls.mac {
                (mac_title, PageStyle::Plain)
            } else {
                (windows_title, PageStyle::Open)
            };
            binding.page(ui, key, title, style, enabled);
        }
    };
    toggle(
        ui,
        "passwordSuggestions",
        "Show built-in password suggestions",
        controls.password_suggestions,
    );
    if controls.mac && controls.password_suggestions.is_some() {
        caption(ui, SUGGESTIONS);
    }
    toggle(
        ui,
        "offerToSavePasswords",
        "Offer to save passwords",
        controls.offer_to_save_passwords,
    );
    let sign_in = if controls.mac {
        "Allow automatic sign-in on websites"
    } else {
        "Sign in automatically"
    };
    toggle(ui, "automaticSignIn", sign_in, controls.automatic_sign_in);
    manager(
        ui,
        "passwords",
        "Open Password Manager…",
        "Manage Saved Passwords",
    );
    if controls.mac && controls.passwords() {
        caption(ui, SECURE);
    }
    if controls.passwords() && controls.forms() {
        ui.text(|| "Form autofill".into()).accessibility_heading(2);
    }
    toggle(
        ui,
        "fillAddresses",
        "Fill addresses and contact details",
        controls.fill_addresses,
    );
    manager(ui, "addresses", "More Addresses…", "Manage Addresses");
    toggle(
        ui,
        "fillPaymentMethods",
        "Fill payment methods",
        controls.fill_payment_methods,
    );
    manager(
        ui,
        "payments",
        "More Payment Methods…",
        "Manage Payment Methods",
    );
    if !controls.mac && controls.passwords() {
        caption(ui, SECURE);
    }
    || true
}

pub struct AutofillControls(Group<Controls>);

impl AutofillControls {
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Group::<Controls>::mount(
            ui,
            window,
            session,
            emit,
            |controls| {
                if controls.passwords() {
                    "Passwords"
                } else {
                    "Form autofill"
                }
            },
            render,
        )
        .map(Self)
    }

    pub fn reveal(&self, revision: u64) -> bool {
        self.0.reveal(revision)
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.0.apply(revision, bytes, |owner, data| {
            let f: Frame = serde_json::from_slice(data).ok()?;
            if !owner.matches(f.version, f.window, f.session, f.revision) {
                return None;
            }
            let mac = match f.style.as_str() {
                "mac" => true,
                "windows" => false,
                _ => return None,
            };
            let controls = Controls {
                mac,
                password_suggestions: f.password_suggestions,
                offer_to_save_passwords: f.offer_to_save_passwords,
                automatic_sign_in: f.automatic_sign_in,
                fill_addresses: f.fill_addresses,
                fill_payment_methods: f.fill_payment_methods,
                managers: f.managers,
            };
            (controls.passwords() || controls.forms()).then_some(controls)
        })
    }
}
