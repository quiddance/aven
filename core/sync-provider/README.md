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

## Optional replica adapter

The [replica crate](replica/src/lib.rs) runs separately from the standalone
provider and the browser. It uses qd-sync to validate, fold, checkpoint
and retry records. A host implements Store for its typed projection,
holds an exclusive writer lease, protects the complete local checkpoint
and performs atomic revision-checked replacement. Only sealed records
and local routing metadata go into the checkpoint. The host supplies keys
on open. Reject a missing owner, a legacy backup or a different binding.
Never initialize a fresh queue implicitly. The lab limits checkpoints to
4 MiB and has no compaction or migration.

Use synthetic data only. From this directory run the standalone checks
with `cargo test --locked` and `cargo clippy --locked --all-targets -- -D warnings`.
For the optional tests, use sibling checkouts named browser, qd-sync at
`ec3bd089b12c908cefc970c0bddde51fa992d533` and aven-services at
`051f15e6cbe34849abc4d5cffa8a6bf6c03a9766`. Cargo's lockfile does not pin
local paths. Check the source revisions separately. Run the same commands
from `replica`. The [two-writer test](replica/tests/workspaces.rs) uses
an in-memory relay and temporary files. Mac and Windows are logical writer
names in each run. Neither client opens a real account or browser.

26 December 2026. [QUI-257](https://linear.app/quiddance/issue/QUI-257)
and the decision to keep live sync disabled supplied the requirements.
Sources were Aven cfc362b6, the account capabilities in e2b65828, the
Aven Services browser sync notes, Swift workspace probe and Rust model,
and the qd-sync draft API at the revisions above. Separate macOS host and
Windows ARM64 guest runs verified offline reopen, acknowledgement loss,
concurrent edits, conflict retention, deletion, stale writes and scope
changes. Live browser projection, protected storage, real signed delivery,
cross-device pairing, settings replication and Windows suspend/resume
remain outside these tests.
