# Aven sync provider contract

An Aven build can use its own Tessera-compatible identity implementation
and sync service. The public Rust crate depends only on serde and serde_json.
It has no account discovery, default network destination or subscription
check. There is no browser startup or settings integration yet.

## Implementing a provider

1. Select a trusted implementation explicitly. Pin the provider's canonical
   HTTPS origin. Follow the Tessera V1 identity protocol, including membership
   verification, device service permission, signed requests and replay checks.
   Keep keys, session credentials and storage namespaces local to that provider.
2. Implement [Provider](src/lib.rs). Return a verified identity only for a
   connected, authorized session. Bind each queue to its original provider,
   principal, device, membership revision, profile and key epoch. Store that
   binding with the encrypted outbox. Reauthorize before resuming after a
   membership change. Never redirect old work to a different account.
3. After local consent, create a Pending request from the saved scope and a
   sealed batch. Call send with the selected provider. The provider owns the
   transport, authorization policy and endpoint. Check the scope again at
   signing time, sign the exact request bytes and reject redirects.
4. Authenticate the returned records in the replica before advancing its
   cursor. Encrypt each change once. After a lost reply, retry the same
   ciphertext with fresh request authentication.

The experimental exchange is an application extension to Tessera. The
reference binding uses signed POST to `/v1/sync-exchange` at the provider
origin. The JSON body contains `epoch` and `batch`. The batch contains
`profile`, `after` and `append`. A page contains `after` and `entries`.
Offsets start at zero. Each array carries at most four envelopes with a
24-byte nonce and 17–1024 ciphertext bytes, both in lowercase hex. Requests
and pages are bounded to 16 KiB. The identity and authorization come from
the verified session. No action fields or credentials belong in a batch.

Quiddance Cloud accepts only its own authorized sessions with an active
Orbit entitlement and an explicit device grant. Supplying another provider
gives access only to services that trust that provider. Native providers
are trusted application code. The service enforces its own access rules
independently of any browser build.

## Verification and provenance

Run `cargo test --locked` here. [Standalone tests](tests/providers.rs)
use an in-process provider and cover routing, identity replacement, late
responses and invalid payloads. They make no network requests.

15 December 2026. Based on the Aven requirement for independent providers,
the Aven managed service contract at 47e3e4ba with local changes, and the
Tessera protocol draft v1.md at 8d7beaf with local changes. The Aven
exchange format is experimental. No third-party implementation is required.

22 December 2026. Integrated the standalone provider against Aven caeda0b2.
The locked crate tests and Clippy passed locally. The crate stays outside the
application build graph. No shipped account, sync or subscription behavior
changes. Its direct dependencies are serde and serde_json from crates.io.
