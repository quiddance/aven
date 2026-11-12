# Passwords and Autofill

The owner requested native Passwords and Autofill settings and secure login handling on 10 November 2026. The Autofill pane controls password-save offers, automatic sign-in, address filling, and payment filling for one selected Chromium profile. Chromium-owned management pages remain responsible for editing, revealing, and deleting saved items and for device authentication where supported.

## Credential boundaries

- Chromium creates, matches, fills, and stores credentials. The Swift settings bridge carries only Boolean preferences and which of them are managed. The save/update prompt receives the committed origin and its button result. Passwords stay inside Chromium and outside the Aven workspace export.
- Password use in Aven tabs requires a regular profile, a secure HTTPS page, and a form origin matching the top-level origin. The save prompt additionally requires a visible page in the key window, an exact credential realm, and the local profile store. Aven rechecks these conditions and Chromium's save policy before accepting. Tab navigation, hiding, closing, or renderer failure cancels a pending prompt.
- Chromium receives the same preference writes as its own settings UI. Aven validates the value type and user-modifiability before applying changes. Automatic sign-in and automatic password leak checks default to off in Aven profiles. The browser disables Chromium Sync and the form-classification, AI, and Gmail OTP features listed in the Chromium patch.

## Sources and verification

Implementation uses Aven's `AVPageImpl`, `AvenPrompt`, and profile settings bridge plus official Chromium source at `6449d9f9a6a906edff724b7b220199b3fde4615c` (158.0.8127.18). In that revision, Chromium's usual password-save UI depends on a Chromium-managed tab and window. Aven uses its own sheet while retaining Chromium's pending form manager and profile store. The engine bridge is ABI 25. [Chromium password client](https://chromium.googlesource.com/chromium/src/+/6449d9f9a6a906edff724b7b220199b3fde4615c/chrome/browser/password_manager/chrome_password_manager_client.cc) · [Chromium save UI controller](https://chromium.googlesource.com/chromium/src/+/6449d9f9a6a906edff724b7b220199b3fde4615c/chrome/browser/ui/passwords/manage_passwords_ui_controller.cc)

The native syntax checks passed for the embedder, password client patch, and startup patch against the pinned compiler configuration. Chromium linked offline, and the separate development candidate passed strict signature checks. On 10 November 2026, the signed browser passed the `native-autofill-settings` smoke check for the automatic sign-in default, password-save and address-fill preference writes, and preference isolation between disposable profiles.

Before release, verify a dummy login over trusted local HTTPS with an isolated profile: save, update, fill after restart, cancel, and turn the save offer off. Verify that the saved login is absent in a second profile and that an insecure, cross-origin, or private page gets no password fill or save prompt. Exercise saved-password management and device authentication separately. Address and payment controls use Chromium's preferences. Their save prompts and payment authentication need independent runtime verification.
