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

## One exchange at a time

The [worker](src/worker.rs) accepts an exclusive journal, an explicitly
selected provider and a short-lived permit. It owns no timer. The intended
caller is the single writer scheduled by AvenCore BrowserSync. Poll the
turn on a local executor because the permit callback is thread-local. No browser
registers this worker yet. Local browsing stays independent of a provider.

- Give each selected data collection a separate remote collection ID, key,
  typed model and protected local store. A workspace and the default font
  size are distinct choices. The category identifies the local binding.
  It cannot filter a sealed payload. The host must admit only eligible
  data before constructing a change and validate incoming records.
- Persist the original provider, principal, device, membership revision,
  profile, key epoch and category together with the journal. Derive the
  expected binding independently from verified local state on each open.
  Never relabel an old queue after a change.
- Supply the original permit's live validity check. Disabling sync,
  suspension, sign-out, expiry or revocation must retire that permit even
  if an identical selection later returns. Check scope again under the
  provider's signing authority and under the host's storage transaction.
- One turn offers one sealed page and prepares any reply on a detached
  replica. Only publish the workspace after its checkpoint is durable.
  A committed page can still leave outgoing changes pending. A missing
  acknowledgement retains the queue. The scheduler owns retry timing.

## Testing the standalone provider

Run these commands here with this directory alone. Only the first step
requires registry access on a machine with an empty Cargo cache.

```sh
cargo fetch --locked
cargo fmt --check
cargo test --locked --offline
cargo clippy --locked --offline --all-targets -- -D warnings
```

The [worker tests](tests/worker.rs) use a synthetic journal. Test concrete
replicas and workspace projections in the host that supplies them. The
host owns the exclusive writer lease and atomic revision check. Reject
old or mismatched checkpoints without silently starting a fresh queue.

26 December 2026. [QUI-257](https://linear.app/quiddance/issue/QUI-257)
introduced the worker based on Aven cfc362b6 and the account capabilities
in e2b65828. [QUI-299](https://linear.app/quiddance/issue/QUI-299) separates
the host integration from the public crate at Aven 8d96dcc2. The provider,
worker and standalone tests are unchanged. Live browser sync stays disabled.
