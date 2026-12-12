# Optional managed services

AvenCore defines ManagedProvider, ManagedServiceStatus, ManagedOperation and ManagedSnapshot. The standalone implementation always reports excluded, performs no discovery, and refuses every operation. A third-party provider can implement the same contract with its own explicit manifest selection and one platform composition point in ManagedProvider.swift. Require independent key namespaces, a pinned origin, cancellable operations, reviewed file custody and authenticated state. Treat entitlement output as presentation only. Do not add provider code to Chromium, web pages, tab storage, profile sync, or browser preferences.

## Build checks

Run from the Aven root with the usual public Custos dependency. Default builds never need a managed SDK, headers, credentials or network access to the provider.

~~~sh
swift build --scratch-path .local/identity-standalone --product AvenUI
swift test --scratch-path .local/identity-standalone --filter standaloneManagedServicesNeverActivate
~~~

On a private macOS build host only, prepare a compatible CTessera package with a reviewed explicit test origin and a matching release dylib. Then run the following.

~~~sh
AVEN_TESSERA_PATH=/absolute/path/to/tessera swift build --scratch-path .local/identity-managed --product AvenUI
~~~

The development dylib uses a checkout install name. Relocatable packaging, signing and release CI are outstanding. Never upload private build directories or logs to the public pipeline. Public CI can run the portable standalone test. Changes to provider state are user-initiated. There are no cloud requests from startup, activation of ordinary local features, or rendering the settings page. Never place real kits in a UI test or screenshot.

## Scope and provenance

12 December 2026, Quiddance Identity Platform brief §§3–6, 13–17 and 23, Aven 61b2fba3, existing Package.swift download opt-in, native SettingsGroup and local Swift tests. The managed adapter uses the versioned C contract only. No proprietary SDK implementation or assets are included. Observations and remaining verification are recorded under General in UI_BEHAVIOR.md. Alternative native providers, pairing, device renaming and disconnection, service toggles and paid service consumption remain future work.
