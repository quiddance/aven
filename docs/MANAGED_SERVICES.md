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
AVEN_TESSERA_PATH=/absolute/path/to/tessera swift build --scratch-path .local/identity-managed --product AvenUI
AVEN_TESSERA_PATH=/absolute/path/to/tessera swift test --scratch-path .local/identity-managed --filter 'managedProviderSeparatesPresenceAndVerifiedResults|managedProviderInspectsWithoutCreatingStorage|managedIdentity'
~~~

The development dylib uses a checkout install name. Relocatable packaging, signing and release CI are outstanding. Never upload private build directories or logs to the public pipeline. Public CI can run the portable standalone test. Changes to provider state are user-initiated. There are no cloud requests from startup, activation of ordinary local features, or rendering the settings page. Never place real kits in a UI test or screenshot.

## Device status and recovery

Use a matching SDK header and dylib with `tessera_start_v2` and the existing poll and release functions. On entry to General, `ManagedOperation.inspect` only checks the selected provider’s local storage for saved data. A missing record or unused credential slot permits setup. A read error leaves only a local retry. This inspection must never open Keychain, create storage, resume an operation or make a request.

Explicit refresh may unlock the store and reconcile a pending change. Only the SDK verifies membership. Check the current device, permissions, revision and kit generation together before showing connected actions. Never infer revocation from refusal or an outage. A pending takeover can require the kit again. After a conflicting takeover, the SDK may require a fresh recovery decision. Confirm every takeover and keep both kit files until a replacement is confirmed. Never place a hosted URL, recovery value or membership in browser preferences or logs. Drop the snapshot on error, cancellation, leaving the pane or closing Settings.

## Current device name

Providers opt in through `supportsDeviceRenaming`. The macOS adapter requires the matching header and library with `tessera_rename_device_v1`. The adapter passes the verified device ID, revision, previous name and new name to the SDK. A local success receipt updates only the label in the displayed snapshot. The SDK checks the encrypted checkpoint and refuses stale changes or pending identity operations. Saving never requests a cloud session. The name belongs to this installation. Recovery creates a new device without a name.

Use up to 96 UTF-8 bytes with no outer whitespace, control characters, line separators or bidi controls. Empty text clears the label. Never use a name to identify a device for authorization. No name is taken from the operating system. Avoid including names in logs or analytics.

Named records use encrypted storage format 3. The new SDK reads formats 1 through 3. Before rolling back to a format 2 reader, clear the name with the current SDK and verify the empty label after refresh. Use a disposable identity and synthetic key store for storage tests. Keep the personal browser and its data out of these checks.

## Scope and provenance

12 December 2026, Quiddance Identity Platform brief §§3–6, 13–17 and 23, Aven 61b2fba3, existing Package.swift download opt-in, native SettingsGroup and local Swift tests. The managed adapter uses the versioned C contract only. No proprietary SDK implementation or assets are included. Observations and remaining verification are recorded under General in UI_BEHAVIOR.md. Alternative native providers, pairing, renaming other devices, disconnection, service toggles and paid service consumption remain future work.

12 December 2026 device status follow-up. The requirements come from the Quiddance brief §§6, 13, 14 and 23. Implementation references are Aven 47e3e4ba plus the local changes to ManagedServices, ManagedProvider, ManagedServicesSettings and SettingsWindow, and the v2 native adapter based on Tessera 6b6182d. Tests use synthetic metadata, an absent disposable directory, and the local SDK built with the non-operational identity.example origin. The SDK currently enrolls one active device. Multi-entry tests exercise presentation only. No third-party implementation research was used.

12 December 2026 device naming follow-up. The basis is the Quiddance brief §§8.2, 14 and 23 and the Aven and Tessera revisions above. The installation-local scope is an implementation choice while pairing is disabled. ManagedServicesTests and ManagedProviderTests cover name validation, rights preservation, receipt handling and refusal to create missing storage. Tessera tests cover encrypted reopening, previous formats and conflicting edits. The macOS sheet is source- and build-checked. Interactive testing remains pending.
