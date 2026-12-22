# Embedding the account UI

Use this public bundle for identity without a commercial catalog. It links the same [Eidos account views](../kit/src/account/mod.rs) used by bundles that add their own services. The host selects the provider independently. A standalone browser has no account surface.

## macOS development

Place Eidos and Custos beside the browser checkout. Use an Eidos revision with compact switches, grouped code input, field submission and native extensions. Rebuild the host and headers together. From the browser checkout run the following with the SDK path set to a compatible local test SDK.

~~~sh
AVEN_TESSERA_PATH=/absolute/path/to/sdk python3 tools/build_modules.py --bundle modules/identity
~~~

Without a provider the same command builds the windowless fixture and the account pane stays hidden in the browser. The helper uses a temporary Eidos input directory and retains the test library under `.local/identity-managed`.

## Host contract

Generate a library for the target using Eidos external entry mode. Link the functions in [aven_modules.h](../../core/Sources/AvenModuleABI/aven_modules.h) and the matching Eidos runtime once. For WinUI with named factories, link the generated host object and Rust archive into the consumer, as described in the Eidos embedding guide. On Android, pass the factory handle through the native bridge to the application-handle constructor.

1. Read `aven_account_configuration_v1` for the primary module and fixed billing hosts. Empty strings select an independent account without billing. Determine access using current verified membership, provider permissions and `aven_account_devices_v1`. The gate may restrict access further. It cannot establish membership.
2. Give each call to `aven_account_create_v1` its own Eidos host. Send launch and forward native lifecycle, measure the view at the available width and close it on dismissal. The mark and checkout use fixed viewports. Use `aven_account_position_v1` to order eligible account catalog entries. A negative position hides only the surface.
3. For the account pane, mount the connection header when device access is available, then the catalog sections, then the account maintenance surface. Pending operations and pairing replace the relevant content. The parent owns the modal, scrolling, resizing and isolation of the background. See [macOS embedding](../../platforms/macos/Sources/AvenUI/ManagedServicesSettings.swift).
4. Keep ordinary module snapshots separate from the trusted account root. For that root send UTF-8 JSON with `version` equal to 1, `screen` and a localized `device` description. [Snapshot](../kit/src/account/mod.rs) defines the fields, [messages](../kit/src/account/messages.rs) defines notices and activity and [AccountDisplay](../../platforms/macos/Sources/AvenUI/AccountDisplay.swift) shows the mapping. A minimal setup snapshot is `{"version":1,"screen":"empty","device":"This device","recovery":true}`.
5. Mount a fresh surface when the screen, membership or operation changes. Within a pairing step, update only `seconds`. This preserves focus, partial input and selection. The QR payload is a byte array. Do not send provider credentials, membership checkpoints, kit files, invitation links for copying or checkout URLs. Never log snapshots, editor values or intents.
6. Decode account actions as `[1, [action, ...stringArguments]]`. Bind the callback to the presenting session and operation. Check the active screen, attempt, device ID, current access and arguments again before dispatch. The native provider handles identity and enrollment. Keep file choosers, transient clipboard operations and the system’s credential store in the host.
7. Register `aven.hosted-page` version 1 only on the trusted checkout root. Its properties are empty. The native adapter is initialized with an independently verified destination and emits a single byte for ready (1), disallowed navigation (2) or unavailable (3). Tear down the isolated browser and cancel loading on disposal. Recheck the subscription with the provider after dismissal.

The macOS integration exercises this contract in Settings. Other clients must supply their own window, provider and hosted-page adapters. A successful library build alone does not establish correct native interaction.

## Pairing codes

`ui.otp_input("Eight-digit pairing code", value, &[4, 4])` creates a single accessible input with eight visible cells. The sender uses `ui.otp_display` with the same group lengths and a read-only code. The group lengths set the total capacity. Use `&[3, 3]` for two groups of three or `&[6]` for six joined cells. Use `secure_otp_input` for masked digits. The Aven pairing protocol requires eight ASCII digits, including any leading zeros. Changing that total also requires a corresponding protocol change. Editing the last digit never submits a pairing attempt. Explicit submission sends the input to the provider, then the UI clears it.

When a provider reports an incorrect code during verification, return to `enterCode` with `codeRejected` set. Keep the same job and countdown. Clear the error on the next submission. The sender keeps displaying the original digits until verification succeeds or pairing ends.
