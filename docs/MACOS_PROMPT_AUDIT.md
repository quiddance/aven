# macOS prompt routing audit — 7 December 2026

Scope: the user's report that a Figma website app-launch link silently does nothing, followed by the request to find other prompts with the same integration problem. This is an implementation audit of Aven and its pinned, licensed Chromium source, not an observation of Figma internals. No sign-in URL or token was collected.

## Confirmed routes and corrections

| Prompt | Owning path | Finding / correction |
|---|---|---|
| Website → installed application | `external_protocol_handler.cc::OnDefaultSchemeClientWorkerFinished` | The default prompt returns when Aven's WebContents has no Chromium modal manager. Aven now intercepts only presentation, after Chromium's scheme, gesture, origin, policy and OS-handler checks. Its custom permission card supports explicit origin/scheme allow decisions through Chromium's profile prefs. |
| HTTP server / proxy authentication | `LoginHandler::Create`, `LoginHandlerViews::BuildViewImpl` | The Views implementation returns false without a modal manager/delegate. An Aven LoginHandler subclass now supplies a custom username/password card while retaining Chromium's authentication coordinator, credential callback and HTTP-auth password-manager observer. Cancellation and changed ownership refuse credentials. |
| Remote debugging approval | `AvenRequestDebuggingConnection` | This still used NSAlert. It now uses the existing Aven permission card with Deny as the default and a delayed explicit Allow action. The regular-session, current-setting and window checks remain. |
| JavaScript alert/confirm/prompt; leave-page confirmation | `PageDialogs` | Already connected to AvenPrompt, including cancellation and the owning native window. Its legacy fallback remains for a UI library without the export. |
| Website camera, microphone, location and clipboard permissions | `AvenCreatePermissionPrompt`, `AVSitePermissionRequest`, `SitePermissionPopover` | Already connected to Aven's page-scoped permission surface and Chromium's permission delegate. This audit does not replace their grant/quiet/one-time policy. |
| Extension optional permissions | `AvenShowExtensionPermissionPrompt` | Already connected to AvenPrompt; extension removal/profile shutdown invalidate the answer. This is distinct from extension installation/re-enable warnings. |
| Password save/update | `AvenOfferPasswordSave` | Already connected to AvenPrompt, with current-origin, visibility, realm and profile checks. Credentials are not rendered in that card. |
| File open/save, print, Share, certificate *details* | AVPage/AppKit command owners | These are platform or specialized Chromium surfaces, not ordinary Aven confirmation cards. Keep system security/file-selection controls and accessibility behavior. Certificate details are distinct from selecting an authentication certificate. |

## Additional confirmed integration gaps

These require their own complete, tested adapters; adding a modal-manager object alone is insufficient because Aven's native NSWindow is not a Chromium Views browser host. Do not bypass their ownership checks, synthesize a Chrome browser window, automatically grant access, or call a selector with no valid owner.

| Flow | Evidence in pinned Chromium | State |
|---|---|---|
| WebUSB/WebHID/Web Serial/Bluetooth selection | `chooser_bubble_ui.cc::DropFullscreenForChooserDialog` requires a BrowserWindowInterface and its active tab. | Needs a device chooser adapter, including discovery updates, removal/selection identity, adapter permission/off states, rescan, cancellation and fullscreen security handling. |
| Passkey/security-key dialog steps | `authenticator_request_dialog_view_controller_views.cc::Create` returns null without a modal manager. | Addressed in the [passkey follow-up](#passkey-follow-up). Interactive verification is outstanding. |
| TLS client-certificate selection | `certificate_selector.cc` / `ssl_client_certificate_selector.cc` require the constrained dialog owner. | Needs a qualified selector preserving certificate/private-key lifetime and cancellation. Aven's existing certificate-details panel does not supply this. |

Device choosers and client certificates remain unresolved. The present correction does not claim that every Chromium browser-dialog capability is integrated.

## Provenance and verification

- Requirements: Nick's macOS chat, 7 December 2026; Figma “Open desktop app” has no effect or permission prompt; request to identify/fix related prompts.
- Implementation sources: Aven's `aven_engine.mm`, `AvenPrompt.swift`, and `WebAuthenticationPrompt.swift`; public Apple AppKit/SwiftUI/Objective-C runtime interfaces in the installed SDK.
- Licensed upstream: Chromium 158.0.8127.18, commit `6449d9f9a6a906edff724b7b220199b3fde4615c`, [external protocol handler](https://chromium.googlesource.com/chromium/src/+/6449d9f9a6a906edff724b7b220199b3fde4615c/chrome/browser/external_protocol/external_protocol_handler.cc), [login handler](https://chromium.googlesource.com/chromium/src/+/6449d9f9a6a906edff724b7b220199b3fde4615c/chrome/browser/ui/login/login_handler.cc), and the UI files named above.
- Regression sources: `platforms/macos/Tests/external_protocol_test.py` executes the actual native prompt/lifetime implementations against isolated peers under ASan/UBSan; `WebAuthenticationInputTests` covers saved filling versus user typing and clearing. These are not evidence of actual app activation, authentication against Figma, hardware pairing, or credential presentation.
- Verification: native and Swift release builds pass; 40 actual-source native consent/auth/routing cases, 18 selected Swift tests and 9 local headless startup/history checks pass. The signed candidate is staged separately and all owned test processes retired. Results and source/runtime seals are in `.local/macos-external-links/verification.json`. The real prompt/Dock suite refused to launch because Tart and the macOS guest are unavailable; no visible host fallback or personal-browser relaunch occurred. Preserve the personal browser until applicable verification is complete; a missing isolated UI environment does not authorize personal-profile tests.

## Passkey follow-up

**Report and investigation, 21 December 2026.** Nick reported an inert cross-device passkey action next to a sign-in field. The supplied screenshot identifies the menu item. It does not establish which transports the site or device supports. In official Chromium 159.0.8154.113, [the credentials delegate](https://chromium.googlesource.com/chromium/src/+/d5259508ce2741a8a95a777bc5322901f84ffbf2/chrome/browser/password_manager/chrome_webauthn_credentials_delegate.cc) requests the modal flow. [The dialog factory](https://chromium.googlesource.com/chromium/src/+/d5259508ce2741a8a95a777bc5322901f84ffbf2/chrome/browser/ui/views/webauthn/authenticator_request_dialog_view_controller_views.cc) returns null without the Chromium modal manager. Aven hosts these pages directly in AppKit.

**Implementation.** The [macOS patch](../platforms/macos/chromium/patches/native-ui.patch) keeps Chromium’s existing request model, sheet factory, security dialog tracker and step controls. It creates a client-owned window-modal Views widget for Aven pages. [Aven’s native presenter](../platforms/macos/chromium/embedder/aven_engine.mm) attaches its NSWindow to the original page window after the first step is ready. It uses the existing document prompt lifetime, rechecks the owner and drops stale callbacks before widget teardown. Other WebContents retain the Chromium manager requirement. The bridge receives no credential data. Other implementation references include the pinned [dialog view](https://chromium.googlesource.com/chromium/src/+/d5259508ce2741a8a95a777bc5322901f84ffbf2/chrome/browser/ui/views/webauthn/authenticator_request_dialog_view.cc), [request controller](https://chromium.googlesource.com/chromium/src/+/d5259508ce2741a8a95a777bc5322901f84ffbf2/chrome/browser/webauthn/authenticator_request_dialog_controller.cc) and Apple AppKit NSWindow sheet APIs.

**Verification.** Run `python3 platforms/macos/Tests/webauthn_sheet_test.py` for the factory gate, queued presentation, owner checks, document changes, external cancellation and model teardown under ASan and UBSan. The fixture uses window and task doubles. In a signed test build on an isolated Mac, select the suggestion, verify that the device steps belong to the correct window, cancel and retry, then verify successful phone pairing, return to the site and cancellation during navigation. These interactive checks remain pending.
