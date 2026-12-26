# Optional managed services

AvenCore defines ManagedProvider, ManagedServiceStatus, ManagedOperation and ManagedSnapshot. The standalone implementation always reports excluded, performs no discovery, and refuses every operation. A third-party provider can implement the same contract with its own explicit manifest selection and one platform composition point in ManagedProvider.swift. Require independent key namespaces, a pinned origin, cancellable operations, reviewed file custody and authenticated state. Treat entitlement output as presentation only. Do not add provider code to Chromium, web pages, tab storage, profile sync, or browser preferences.

## Build checks

Run from the Aven root with the usual public Custos dependency. Default builds never need a managed SDK, headers, credentials or network access to the provider.

~~~sh
swift build --scratch-path .local/identity-standalone --product AvenUI
swift test --scratch-path .local/identity-standalone --filter 'standaloneManagedServicesNeverActivate|managedIdentity'
~~~

On a private macOS build host only, prepare a compatible CTessera package with a reviewed explicit test origin and a matching release dylib. Then run the following.

~~~sh
AVEN_TESSERA_PATH=/absolute/path/to/sdk python3 tools/build_modules.py --bundle modules/identity
~~~

The development dylib uses a checkout install name. Relocatable packaging, signing and release CI are outstanding. Never upload private build directories or logs to the public pipeline. Public CI can run the portable standalone test. Account mutations require user action. In a subscription build, the regular macOS browser checks a saved account on startup and periodically. Ordinary local features and status reads never start checks. Never place real kits in a UI test or screenshot.

## Device status and recovery

Use a matching SDK header and dylib with `tessera_start_v2` and the existing poll and release functions. On entry to Account, `ManagedOperation.inspect` only checks the selected provider’s local storage for saved data. A missing record or unused credential slot permits setup. A read error leaves only a local retry. This inspection must never open Keychain, create storage, resume an operation or make a request.

Explicit subscription checks from a paid action or opening the subscription pane after a saved hint separately request `subscriptionOverview()`. The macOS adapter uses v2 command 7, a non-replaying check that may unlock existing credentials, verify membership and request the current entitlement. No missing store is created and pending writes require explicit refresh. A provider without this operation returns the saved hint and waits for manual refresh. No status is derived from previously selected feature preferences.

Explicit refresh may unlock the store and reconcile a pending change. Only the SDK verifies membership. Check the current device, permissions, revision and kit generation together before showing connected actions. Never infer revocation from refusal or an outage. A pending takeover can require the kit again. After a conflicting takeover, the SDK may require a fresh recovery decision. Confirm every takeover and keep both kit files until a replacement is confirmed. Never place a hosted URL, recovery value or membership in browser preferences or logs. Drop the snapshot on error, cancellation, leaving the pane or closing Settings.

## Recovery review and device access

Use a matching header and library with the December 13 recovery retry extension. A connected v2 result supplies a verified identity and history head. Keep these in the in-memory membership only. The shared model permits administration only for a verified administrator, refuses unknown targets and self-removal, and preserves at least one administrator. The SDK independently checks the current history and signed permissions. A stale approval cannot sign a change against a new head.

| Host operation | Native entry | Result |
| --- | --- | --- |
| Check a backup | `tessera_preview_recovery_v1` | Show verified generation and revision. Discard the path and head. |
| Review a new takeover | `tessera_preview_recovery_v1` | Require eligibility. Hold the selected file and exact head in the review until confirmation or dismissal. |
| Confirm takeover | `tessera_recover_confirmed_v1` | Recheck the same file and history. Refresh separately after success. |
| Resume pending takeover | `tessera_resume_recovery_v1` | Require an existing pending takeover. Never use command 2 to retry. |
| Change access or close | `tessera_manage_v1` | Pass the identity and head from one snapshot. Accept only the requested receipt. Refresh after access changes. A confirmed closure is terminal. |

Opening a kit for review never creates the application directory. Only activation and a confirmed new takeover can create it. Never persist a recovery review or automatically repeat a mutation after cancellation. The adapter requests cancellation and releases the job on the polling task. Reconcile interrupted writes using explicit refresh. Closure does not cancel a subscription.

## Current device name

Providers opt in through `supportsDeviceRenaming`. The macOS adapter requires the matching header and library with `tessera_rename_device_v1`. The adapter passes the verified device ID, revision, previous name and new name to the SDK. A local success receipt updates only the label in the displayed snapshot. The SDK checks the encrypted checkpoint and refuses stale changes or pending identity operations. Saving never requests a cloud session. The name belongs to this installation. Recovery creates a new device without a name.

Use up to 96 UTF-8 bytes with no outer whitespace, control characters, line separators or bidi controls. Empty text clears the label. Never use a name to identify a device for authorization. This local nickname is never automatically populated from the operating system. The separate pairing form can suggest a system name for explicit review. Avoid including names in logs or analytics.

Named records use encrypted storage format 3. The new SDK reads formats 1 through 3. Before rolling back to a format 2 reader, clear the name with the current SDK and verify the empty label after refresh. Use a disposable identity and synthetic key store for storage tests. Keep the personal browser and its data out of these checks.

## Hosted account actions

The account provider advertises hosted billing separately from identity. The Tessera adapter reads capability bit 1. The public Eidos bundle renders identity setup, recovery, device controls and permission changes. Settings supplies the embedding window. The linked account module owns subscription presentation and submits one of two fixed intents. See the [module contract](../modules/README.md#host-communication).

[HostedAccountRequest](../core/Sources/AvenCore/HostedAccountRequest.swift) requires a verified checkpoint and billing permission, then binds the expected page, identity, history head and device to a single response. Only an inactive service decision permits checkout. A portal request can also originate from a billing-only device. The returned HTTPS link must have the exact host configured at build time for that operation, a nonempty session path and no user information or explicit port. The module never receives the link. [AccountSession](../platforms/macos/Sources/AvenUI/AccountSession.swift) checks cancellation and that the pane is still accessible. Checkout uses an isolated macOS sheet. The billing portal and explicit checkout fallback use the system browser. Ending inline checkout refreshes membership and service status. Returning from the browser requires an explicit refresh.

## Scope and provenance

12 December 2026, Quiddance Identity Platform brief §§3–6, 13–17 and 23, Aven 61b2fba3, existing Package.swift download opt-in, native SettingsGroup and local Swift tests. The managed adapter uses the versioned C contract only. No proprietary SDK implementation or assets are included. Observations and remaining verification are recorded under General in UI_BEHAVIOR.md. Alternative native providers, live pairing, renaming other devices, disconnection, service toggles and paid service consumption remain future work.

12 December 2026 device status follow-up. The requirements come from the Quiddance brief §§6, 13, 14 and 23. Implementation references are Aven 47e3e4ba plus the local changes to ManagedServices, ManagedProvider, ManagedServicesSettings and SettingsWindow, and the v2 native adapter based on Tessera 6b6182d. Tests use synthetic metadata, an absent disposable directory, and the local SDK built with the non-operational identity.example origin. The SDK currently enrolls one active device. Multi-entry tests exercise presentation only. No third-party implementation research was used.

12 December 2026 device naming follow-up. The basis is the Quiddance brief §§8.2, 14 and 23 and the Aven and Tessera revisions above. The installation-local scope is an implementation choice while pairing is disabled. ManagedServicesTests and ManagedProviderTests cover name validation, rights preservation, receipt handling and refusal to create missing storage. Tessera tests cover encrypted reopening, previous formats and conflicting edits. The macOS sheet is source- and build-checked. Interactive testing remains pending.

13 December 2026. The macOS integration started at fetched Aven main 31e50bc9. Requirements came from the Quiddance brief §§3, 6, 13, 14 and 23. Implementation used the public C declarations of the local Tessera 0.1.0 development build based on 6b6182d with the recovery and management extensions. No third-party implementation research was used. ManagedServices.swift owns the decision rules. ManagedProvider.swift routes and validates receipts. ManagedServicesSettings.swift owns the review and confirmation lifetime. ManagedServicesTests and ManagedProviderTests passed in the managed build (11 focused tests) and the applicable standalone subset (6). Both AvenUI products built. Dynamic dependency and symbol inspection found Tessera only in the managed product. This used synthetic inputs and the non-operational test origin. Interactive dialogs, real Keychain use, live service calls and successful second-device removal were not exercised.


13 December 2026 account pane. The design follows the requested public account and private subscription split. The input revisions were Aven e2b65828 including fetched main 31e50bc9, the Tessera e631394 public SDK contract and Eidos native integration guide at 1d9c123b. The implementation uses existing Aven icons, Settings components and the versioned module ABI. See [verification and limits](UI_BEHAVIOR.md#account-macos-13-december-2026).

### Device pairing UI, 13 December 2026

The user requested public pairing UI first. The inputs were the Aven Account implementation based on e2b65828, the native notice table and opt-in enrollment section of Tessera e631394’s README, and the 13 December enrollment and reservation documents in tessera-protocol. The public [pairing interface](../core/Sources/AvenCore/ManagedPairing.swift) is optional. DevicePairing and the [shared pairing view](../modules/kit/src/account/pairing.rs) present the two desktop roles and the mobile invitation, independently of subscription modules. See [Account behavior](UI_BEHAVIOR.md#account-macos-13-december-2026) for UI actions, fixtures and verification limits.

Ordinary builds omit pairing. A synthetic provider and an explicitly compiled development adapter implement this interface. An adapter must validate the invitation against its trusted provider, enforce the original deadline, bind approval to the exact device and Services-only permission, and close each single-use job. Deliver notices serially on the main actor. The view clears presentation state on exit. This does not establish secure buffer erasure or production readiness. Never use real credentials or invitations in preview exports.

The 13 December 2026 pairing correction request and Tessera preview notice 8 inform the retry flow. Only a joining device that has just submitted a code accepts `PairingEvent.invalidCode`. The host keeps the current job, clears the entry, and supplies `codeRejected` to the shared Eidos panel. Each replacement entry needs a new explicit submission. See DevicePairingTests for the deadline, retry and termination cases.

### Opt-in device descriptions on macOS

The 13 December 2026 request for human-readable approval and device rows uses the local Tessera pair v2 work based on e631394 and the enrollment extension based on tessera-protocol 8d7beaf. See [TesseraPairingAttempt](../platforms/macos/Sources/AvenUI/TesseraPairingAttempt.swift) and [provider tests](../platforms/macos/Tests/AvenUITests/ManagedProviderTests.swift). The macOS name comes from SystemConfiguration’s SCDynamicStoreCopyComputerName. The local system_profiler SPHardwareDataType mini JSON report provides machine_name. Only the model family is extracted. Missing fields fall back to Mac. The editable shared name and the local installation nickname have separate lifetimes.

For a disposable lab only, build a debug AvenUI with AVEN_TESSERA_PATH pointing at a matching preview SDK and pass `-Xswiftc -DAVEN_PAIRING_PREVIEW` to SwiftPM. The adapter checks the SDK’s pairing capability. All managed operations in this configuration use the separate Aven/ManagedPairingPreview directory. Do not use an existing account or ordinary provider database. A matching isolated relay and two explicitly enabled peers are required. Release and ordinary account builds do not compile the pairing adapter. No provider secrets, production enrollment or live billing were used for the preview.

The SDK receives reviewed metadata only on an explicit invitation or join. Notice 7 binds the displayed information to the exact approval ID. The native client replies with the ID alone and requests a separate refresh after success. Names are peer assertions and may repeat or change. The account pane supports ID-only results for devices without cached descriptions. No hardware attestation or subsequent name synchronization is implied.

### Independent identity and optional services, 13 December 2026

A standalone build uses the excluded provider. A build with an identity provider can expose Account, recovery and device management after verification. Pairing depends on provider support and the existing debug opt-in. The current macOS composition selects the Tessera adapter or the standalone provider. Third-party identity adapters and any future self-hosted sync belong only in an identity-only build. A managed build accepts only its bundled identity and managed services. It has no fallback to an independent provider.

The optional [account integration](../platforms/macos/Sources/AvenUI/AccountIntegration.swift) can narrow device access, supply native presentation and configure exact hosted destinations. Without it the session grants no hosted billing capability, even if the provider advertises one. Device operations still require current membership, and the provider checks permissions. Hiding controls does not enforce service authorization. Ordinary modules receive no account identifiers, device labels or payment links. The trusted Eidos account surface receives the specific device information it displays.

This split follows the user’s 13 December 2026 account and module requirements, Aven e2b65828 with local account changes, the existing Eidos dac5f17 host API and the local Tessera e631394 adapter with v2 status support. See [behavior and verification](UI_BEHAVIOR.md#account-macos-13-december-2026) and [policy tests](../platforms/macos/Tests/AvenUITests/AccountSessionTests.swift). Module-specific artwork, behavior and vendor integration are documented with the external implementation.

### Browser-wide subscription status, 13 December 2026

[BrowserSubscription](../core/Sources/AvenCore/BrowserSubscription.swift) owns a coarse in-memory decision shared by regular windows. macOS callers can observe `store.subscriptionStatus`, use `store.isSubscribed` for a positive check, or call `await store.refreshSubscription()` in response to an explicit paid action. Read the full state to distinguish a missing subscription from an unverified account or outage. The provider still authorizes each paid operation.

A standalone or identity-only build reports `excluded`. A managed build begins at `unknown`. Checks first inspect local storage. Only a saved hint permits a separate non-replaying overview. Concurrent feature requests share the check. A newer account operation supersedes outstanding results. Pending operations, cancellation, missing service rights or proof, hosted pages and failures cannot grant service access. Local metadata changes never renew a decision. Closing Settings discards membership details while preserving a completed decision. Shutdown clears the decision and stops browser services.

**Automatic refresh, 15 December 2026.** The first regular macOS browser with a live engine starts one check after startup yields. It shares the result and timer with its regular windows and browser services. Private windows, headless smoke fixtures, interface previews, standalone builds and identity-only builds do not start this timer. A local inspection with no saved account ends without contacting the service. With saved credentials the read-only provider overview can access Keychain and make a signed network request. It never submits pending mutations or starts feature activity.

The next check is due two hours after completion. The continuous clock includes sleep, so an overdue check runs once when the browser can resume. While verification is pending, expired or unavailable, access is unconfirmed. An outage leaves the status unavailable and the next check scheduled. Explicit feature requests, account refreshes and checkout confirmation can update the shared decision sooner and restart its interval. Starting a newer account check cancels earlier work and ignores late results. The timer never starts checkout and does not change provider session expiry or server authorization.

The requirement comes from the 15 December 2026 request for browser-wide Orbit refresh, using Aven e2b65828 with local module changes and the Tessera e631394 overview operation. [Browser startup](../platforms/macos/Sources/AvenUI/AvenWindow.swift) selects monitoring and the [status tests](../core/Tests/AvenCoreTests/BrowserSubscriptionTests.swift) use short intervals for active, inactive, outage, cancellation and recovery cases. Physical sleep and real account prompts have not been tested.

Based on the 13 December 2026 browser-wide subscription and provider-separation requests, Aven e2b65828 with local account changes, and the existing SDK overview contract. See [browser integration](../platforms/macos/Sources/AvenUI/BrowserModules.swift), [regular window ownership](../platforms/macos/Sources/AvenKit/AvenStore.swift), [status tests](../core/Tests/AvenCoreTests/BrowserSubscriptionTests.swift) and [account tests](../platforms/macos/Tests/AvenUITests/AccountSessionTests.swift). Native integration is currently macOS only.


### Shared account presentation, 13 December 2026

The [identity host contract](../modules/identity/README.md) covers the account surface, lifecycle, typed snapshot fields, actions and isolated hosted-page extension. The native session controls provider requests and validates replies. Only the dedicated account root sees display details for a device or pairing attempt. Sensitive messages stay in memory. Closing a view disposes its editor and pending callbacks.

The implementation follows the user’s cross-platform migration request and written pairing requirements. Sources were Aven e2b65828 with the local account integration, Eidos dac5f17 plus the local switch, submission and grouped input APIs, and the existing Aven hidden interaction fixtures. The user’s two 13 December pairing images (clipboard 3a23d38d and a27e8a64) supplied visual context only. The layout, illustrations and controls use independently authored Rust and native adapters. The shared UI uses qrcodegen 1.8.0 to encode the exact provider bytes with medium error correction and serde/serde_json for the host protocol. Retain dependency license notices when packaging a distribution. See [UI behavior](UI_BEHAVIOR.md#account-macos-13-december-2026).

### Public subscription pricing, 13 December 2026

The interval support follows the user's request for provider-sourced prices and uses Aven e2b65828 with main 31e50bc9 and the local v2 native provider interface. The provider supplies public amounts independently of account storage. See ManagedProvider.swift, AccountSession.swift, the module kit and HostedAccountRequestTests. A selected interval crosses the module boundary without processor identifiers. The host rechecks availability, the current account and billing rights. The verified provider controls the actual checkout destination. Sandbox catalog reads and simulated hosted destinations are separate from payment and fulfillment tests.

## Browser sync lifecycle

The 15 December 2026 sync request adds [BrowserSync](../core/Sources/AvenCore/BrowserSync.swift)
and a provider-selected worker to the macOS module host at e2b65828 with
working changes. The host selects the preference owner. Only a verified
active membership creates a temporary permit bound to the hashed account
and device, revision and expiry. An old worker must exit before another
starts. Check the permit before sending and committing. Server checks
and profile consent remain separate. [Tests](../core/Tests/AvenCoreTests/BrowserSubscriptionTests.swift)
cover scope changes, delayed replies, consent, inactive plans and shutdown.
The optional provider's hidden switch fixture uses a disposable home.
No production relay is configured by the public build.

The hidden signed workspace test passes `monitorDownloadFiles: false` to
AvenStore. On 15 December 2026 an Aven-only diagnostic traced a test host
stall to DownloadFileWatcher.watch during initial index reconciliation.
The fixture has no downloads. Normal stores still watch files by default.
This changes neither Downloads controls nor ordinary browser behavior.

### Shared browser sync worker, 26 December 2026

[QUI-257](https://linear.app/quiddance/issue/QUI-257) adds a
[standalone provider and exchange worker](../core/sync-provider/README.md#one-exchange-at-a-time).
The scheduler still requires an explicitly supplied service. No standard
build registers a worker, connects an endpoint or exposes new controls.
[QUI-299](https://linear.app/quiddance/issue/QUI-299) moves the optional
replica adapter and synthetic two-writer tests into the host. Before
activation, the host needs a verified provider, protected storage, explicit
profile and data consent, a validated projection that excludes private
and local-only state, and lifecycle checks at signing and persistence.
