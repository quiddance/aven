# Linux encrypted Spaces

Linux uses the sibling **custos** SDK. The browser no longer implements
password-to-filesystem key handling or its own vault lifecycle. The SDK owns
hardware-bound authentication, durable retry state, the recovery kit, the key
envelope and journal, and the Linux filesystem owner. The browser owns dialogs,
Space/profile routing, authenticated payload admission, and consumer draining.

Build `custos/linux/build.py OUTPUT --arch arm64` or `--arch x64`, then pass
that package as `platforms/desktop/build.py --custos-sdk OUTPUT`. Cross builds
supply the corresponding Rust target, C/C++ compilers, sysroot and pkg-config
paths. Both architectures are required; each distribution carries only its
matching SDK owner and provider. SDK source hashes and executable hashes are
retained in `custos-linux.json`; staging and release packaging reject
wrong architectures or modified owners. The SDK is linked into one stripped
owner, with no separately installed Rust or Go runtime and no always-on daemon.

The pinned MIT-licensed gocryptfs 2.6.1 executable remains the encrypted
filesystem engine. It receives a versioned, high-entropy key derived by the
SDK, never the user's password. `provider.lock.json` pins official archive
hashes; `THIRD_PARTY_NOTICES.txt` retains its license/dependency notices.
The build host needs `curl` to fetch the provider over HTTPS on a cache miss.

The distribution must supply FUSE (`fuse3`, `/dev/fuse`) and the matching
TPM2-TSS ESAPI, MU, TCTI loader and device transport libraries. Installers must
declare these dependencies; opening a Space never runs a package installer or
asks for administrator authentication. Hardware password mode requires access
to `/dev/tpmrm0`. Missing or locked TPM capability does not select a software
fallback. Biometric/user-presence authentication is not offered on Linux.

## Storage and recovery

New Spaces use browser storage version 2. `Aven Vaults/<credential UUID>` holds
SDK metadata, TPM-bound credential blobs and the `data` ciphertext directory.
The exclusive `Profile <UUID>` mount holds Chromium data, caches, default
private downloads and `.aven-private/Space.json`. Public workspace bytes keep
only a sealed projection. A stored and read-back recovery key outside Aven's
profile tree is mandatory before creating ciphertext. Unlock offers recovery
with that key and a replacement password. Keep the vault directory and recovery
key: losing both permanently loses access.

Lock revokes Core access, sends SDK begin-lock, closes pages and downloads,
releases profiles and Core descriptors, then asks the owner to finish sealing.
A busy mount remains locking; normal and EOF cleanup never report a lazy or
forced unmount as success. Kernel mount identity, vault source, backing inode
identities and a durable completion receipt are checked. An empty sealed
mountpoint is mode 000. Unknown storage/ownership evidence is retained and
refused. Earlier development storage is not converted or deleted. Linux still
has no Remove Protection or ordinary password-change UI; recovery can replace
a forgotten password. Making an ordinary Space private gives it a fresh
exclusive browsing profile rather than migrating cookies.

## Provenance and verification — 1 December 2026

Sources: explicit Aven migration requirements; first-party custos ABI 1,
Linux TPM adapter and macOS/Windows integrations; first-party Linux guardian
filesystem/process utilities moved into the SDK; official pinned Chromium
158.0.8127.18 Views, SelectFileDialog, process and profile APIs; the licensed
[gocryptfs 2.6.1 source/manual](https://github.com/rfjakob/gocryptfs/tree/v2.6.1).
No proprietary implementation material or assets were used. SDK implementation
provenance is also recorded in its `docs/provenance.md`.

The SDK `linux/tests/owner_test.py` uses real FUSE storage and a fixture-only
software TPM for create/kit readback, encrypted payloads, busy seal, duplicate
ownership, password rejection/cooldown, EOF, crash recovery, kit reset and
native-state tamper refusal. Browser `EncryptedStorageTests.swift` covers
mount admission, metadata redaction and lock/reopen. `vault_bundle_test.py` and
`tools/tests/test_linux_vault_package.py` check architecture and package inputs.
`spaces_e2e.py` covers the native drawer and save-recovery-key flow. Actual runs
and remaining limitations are recorded in `docs/UI_BEHAVIOR.md`. Emulator and
Rosetta runs do not qualify physical TPMs or a native x86-64 browser; other
distributions, clean-install dependency delivery and OS suspend/lock remain
separate verification work.
