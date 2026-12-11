# Windows Private Spaces storage provider

This is Aven's Windows-only provider foundation, prepared 26 November 2026.
It is not enabled in the installed application until the native lifecycle,
sealed Workspace, migration and runtime checks have been integrated and passed.
An authentication-only legacy Space must not be described as encrypted.

The user requested encryption of the complete dedicated Chromium profile and
Aven private data, following Aven's own Mac encrypted-volume lifecycle, with
the dependency delivered inside Aven. ARM64 is the first runtime target;
x86-64 uses the same provider contract and separate fixed build slot.

## Provider and ownership

The permitted MIT-licensed cppcryptfs 1.4.5.2 filesystem engine encrypts data
and filenames through Dokany 2.3.1.1000. The installed driver remains signed;
Aven bundles its own narrowly patched user-mode DLL. Aven does not implement a
new filesystem. The reproducible source identities and official download URLs are
in [the preparation tool](../../../tools/windows_vault.py).

Eight upstream files receive a narrow source patch: `libipc/common.h`,
`libipc/common.cpp`, `libipc/client.cpp`, `cppcryptfs/cppcryptfs.cpp`,
`cppcryptfs/cppcryptfs.h`, `cppcryptfs/ui/CryptSettings.cpp` and
`cppcryptfs/ui/CryptPropertySheet.cpp` and `cppcryptfs/ui/CryptPropertySheet.h`. The patch isolates the provider's
mutex, window and pipe by a random owner nonce, isolates registry identity,
disables provider persistence, saved passwords, automatic folder opening and
the provider's visible UI, enables the existing in-use unmount check, and pins the controller's pipe peer to the exact
expected process and birth. Filesystem and encryption algorithms are unchanged.
The helper's added [identity header](AvenProviderIdentity.h) is Aven-owned.
The source patch receipt records every before/after file hash.

[The native provider owner](../chromium/space_vault_provider.h) starts each
Space's provider suspended, assigns it to a noninherited kill-on-close Job,
then resumes it. The browser retains the Job through Space switching and app
deactivation. Children receive only explicitly allowed OS/user path variables,
the nonsecret nonce/process identity and an explicit stdin/NUL handle list.
The random provider secret travels through private stdin, never command
arguments, environment variables or a saved-password store. The packaged
engine and controller bytes are admitted by SHA-256 before launch.

Only an exact owned mount can be unmounted. Normal unmount refuses busy files;
there is no force/global-unmount route. Failed mount verification attempts
normal exact cleanup and retains explicit ownership when cleanup refuses.
The coordinator must preserve that owner and report incomplete sealing rather
than discard metadata, reset the shared session or claim successful encryption.
Each Space's independent Job prevents one Space failure from terminating another.

The intended profile mount is the existing `UserData/Profile <PROFILE UUID>`
directory. Its label is `Aven Private Space`; cppcryptfs reports the underlying
filesystem name, ordinarily `NTFS`, and a configuration-specific volume serial.
An NTFS name or label alone does not establish encryption. Native ownership and
the resolved root HANDLE, a distinct provider volume identity, private ACLs and
the exact `.aven-private/Identity` tuple must all agree before Core admission.
The identity bytes are UTF-8 with uppercase UUIDs and a final newline:

```text
Aven Windows vault 1
<SPACE UUID>
<PROFILE UUID>
<CREDENTIAL UUID>
```

The first [stock-provider probe](../../../.local/windows-e2e/windows-private-storage-capabilities-v1/stock-volume-probe-result.json)
failed overall and left a fixture for investigation. Its mounted HANDLE did
identify a distinct serial and an exact `\Device\Volume{UUID}\` root, while
the DOS and volume-GUID final-path requests failed. A documented Win32
`\\?\GLOBALROOT` route from that exact NT root requires a separate child-I/O
and retirement witness before Core admission. The second stock fixture did
prove create, flush, read, atomic replacement and delete through that GLOBALROOT
route. Its whole probe still failed during immediate stale-alias cleanup;
subsequent terminal checks found the old volume, provider and stock preferences
absent. That does not establish the complete Aven lifecycle. Ordinary paths
remain refused; there is no plaintext-profile fallback.

The native owner now admits only that exact virtual NT root, its root file ID,
the recorded physical placeholder ID and matching junction target. After normal
unmount it retries bounded retirement of only that owned reparse tag, once the
old virtual volume is absent. A sealed plain placeholder denies file creation.

[WindowsVault](../chromium/vault.h) is the worker adapter under integration.
Its package is the app-relative `PrivateStorage` directory. The encrypted
container is `UserData/Aven Vaults/<credential UUID>/cipher`; its password-wrapped
random key and bounded state record are sibling `key` and `state` files. The
state record contains UUIDs, phase, directory IDs and virtual-volume identity;
private filenames and file hash receipts remain in `.aven-private` on the
mounted encrypted filesystem. Fresh setup never creates authentication-only
protection as a fallback.

[The file helper](../chromium/vault_files.h) copies and independently hashes
regular file data and named streams, including Windows `Zone.Identifier`.
Reparse points, hardlinked files and unsupported directory streams are refused.
Legacy upgrade retains the exact original profile until Core commits the sealed
model, then retires only unchanged original items. Its encrypted receipt permits
retry after partial retirement and rejects changed or extra files. Removing
protection uses a verified ordinary copy of the final profile and payload;
Core must commit that copy before encrypted storage is retired. An interrupted
uncommitted copy is retired only with its owned directory identity and matching
encrypted receipt; uncertainty keeps the Space locked for recovery. The native
coordinator must keep pending cleanup owners alive on cancellation and failure.

## Fixed build and bundled delivery

Use one dependency cache and one incremental build slot per architecture.
The house operator owns all Windows execution. Do not create per-bug source
mirrors, dependency installs or historical binary packages.

The preparation tool verifies pinned archive hashes before bounded extraction.
`build.ps1` requires the matching Visual Studio environment, static ATL/MFC and
Spectre CRT/ATL/MFC libraries, native Windows Perl, Python and Dokany development
files. It retains upstream Spectre mitigation and Control Flow Guard. It builds
the pinned OpenSSL 3.5.9 static library once, then the existing cppcryptfs
solution. Its output contains compile/source/binary receipts; compilation is
not runtime qualification. The script performs no installation or restart.

`tools/windows_vault.py package` admits only the matching source/build receipts,
PE architecture, unchanged binaries and the exact signed architecture-specific
MSI. The bounded app package contains `AvenVaultProvider.exe`,
`AvenVaultControl.exe`, the Dokany MSI, all eight upstream embedded license
records, actual OpenSSL/RapidJSON/Dokany license texts and corresponding pinned
Dokany source. It emits a complete file hash manifest. Mutable outputs are copied
independently, never hardlinked. The native app's first-use setup route must use
this bundled MSI and request elevation once; users must not download or configure
a filesystem themselves. Installation failure or a required restart leaves
protection unavailable, without an authentication-only creation fallback.

The full profile, caches, private library catalog, internal clipboard staging
and default private downloads must reside on the admitted mount. Explicit
external user saves/copies are outside that boundary. Legacy migration/removal
must use the coordinator's fresh proof, closed-consumer and transactional Core
contracts before retiring any authoritative source.

## Verification and provenance

Sources reviewed 26 November 2026:

- Aven's own `SpaceStorage*`, `ProtectedStorage` and protected Workspace source.
- [cppcryptfs source tag](https://github.com/bailey27/cppcryptfs/tree/v1.4.5.2),
  commit `b26be49f89cbe728307709719c4baa14b2d50210`, its `INSTALL.md`,
  controller stdin/IPC, mount API and license.
- [Dokany source tag](https://github.com/dokan-dev/dokany/tree/v2.3.1.1000),
  commit `f1d5de68ff459af94e309cfdd171e4b8ca2af4dd`, public mount API,
  architecture-specific MSI source and LGPL/MIT license files.
- [OpenSSL official 3.5.9 release](https://github.com/openssl/openssl/releases/tag/openssl-3.5.9)
  and [RapidJSON 1.1.0](https://github.com/Tencent/rapidjson/tree/v1.1.0).
- Public Microsoft process, Job, restricted handle inheritance, file HANDLE,
  volume and BCrypt APIs. No proprietary third-party implementation was used.

The [host preparation tests](../../../tools/tests/test_windows_vault.py) verify
pinned patch scope, unchanged filesystem engine, drift refusal, project XML and
changed-driver refusal. The [Windows value/identity test](../Tests/space_vault_provider_test.cc)
checks real Windows argument decoding, path rejection, environment filtering,
peer PID/birth and foreign unmount refusal without opening a user profile.
The first namespaced ARM64 provider compiled and linked with zero warnings or
errors, but source review found upstream's in-use unmount warning defaults off.
The narrow Aven settings patch now forces that check on. Its bounded ARM64
successor compiled in the existing slot using cached OpenSSL; the value and
file/ADS fixtures passed. The genuine namespaced runtime proved initialization,
mounting, private ACLs, default/ADS writes and busy-file refusal, then failed
normal alias retirement with Win32 error 433. Remount was not reached. The
failed fixture and receipts are retained; this is not a complete runtime pass. The [file tests](../Tests/space_vault_files_test.cc)
and [owned-provider runtime fixture](../Tests/space_vault_provider_runtime_test.cc)
cover ADS copy, conservative retirement, sealed writes, real namespaced IPC,
busy unmount and remount persistence. Their Windows execution, crash withdrawal,
and the full encrypted Space lifecycle remain unqualified until receipts exist.

### Exact withdrawal and retirement correction (source phase 3)

The helper records successful acknowledgement of the exact normal-unmount
command. Only that state permits error 433 (`ERROR_NO_SUCH_DEVICE`) from the
same recorded virtual NT root during alias retirement. It still requires the
recorded placeholder ID and exact junction target, and never accepts an
arbitrary access or filesystem error as proof of withdrawal. Recovery calls
without this in-process acknowledgement continue to require file/path absence.
The runtime fixture emits numeric controller, volume, alias and final plain-path
observations so the next run can distinguish these stages.

This interpretation uses the permitted pinned Dokany source: `sys/dispatch.c`
and `sys/create.c` return `STATUS_NO_SUCH_DEVICE` when unmount is pending, and
Microsoft's [NTSTATUS reference](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-erref/596a1078-e883-4972-9bbc-49e60bebca55)
defines that status. It is a scoped implementation rule, not a retrospective
claim that the original failed probe proved the cause of error 433.

File retirement now holds the exact primary file without write/delete sharing,
temporarily denies new file/ADS data writes, and holds each existing named
stream while independently rehashing the receipt's exact stream set before
setting deletion by the held handle. Named read handles include delete sharing
to coexist with Aven's own primary DELETE handle; the primary handle continues
to exclude all foreign rename/delete opens. Failures restore the original DACL
protection/inheritance and any cleared readonly flag; restoration errors remain
failure/pending results. Concurrent ordinary editors and new ADS writers must
be refused. A same-account owner can deliberately change its own ACL; this is
not a confidentiality boundary against malicious code already running as that
owner. Microsoft documents [per-stream sharing](https://learn.microsoft.com/en-us/windows/win32/fileio/file-streams),
[handle stream enumeration](https://learn.microsoft.com/en-us/windows/win32/api/winbase/ns-winbase-file_stream_info)
and [security descriptor updates](https://learn.microsoft.com/en-us/windows/win32/api/aclapi/nf-aclapi-setsecurityinfo).

The expanded fixture tests held default/named writers, changed bytes and ADS,
extra/new ADS, rename refusal, inherited/protected DACL restoration, and readonly
restoration after failed directory retirement. Phase 3 remains source-only until
the operator records a fresh Windows compile/run receipt. The adapter's new
`InspectFile` route remains worker-only and admits only the live owned profile;
external files keep the ordinary inspector. Its borrowed provider process handle
is for the UI coordinator's process-exit watcher, which must stop before teardown.

### Exact ACL restoration evidence (source phase 4)

The phase-3 file fixture failed its strict original-DACL equality check. The
separate diagnostic then observed `SetSecurityInfo` restoring automatic
inheritance bits that were absent originally (for example 0x9004 to 0x9404) and
normalizing file ACE inheritance flags. This was a real restoration difference,
not a waived comparison. In all three controlled protected/inherited/directory
cases, by-handle `SetKernelObjectSecurity` with the saved original descriptor
and protection setting restored exact SDDL, control and ACE state. Phase 4 uses
that operation for restoration, retains equality checks and adds effective data
and ADS write checks afterward. The small diagnostic is not a foundation pass;
the subsequent phase-4 Windows replay passed all three component executables.
The exact normal-unmount acknowledgement permitted error 433, busy error 170
left the owned mount available, and normal remount retained default/ADS bytes
and the complete file reference identity. The receipt is
`.local/windows-e2e/windows-private-storage-capabilities-v1/foundation-4-result.json`.
No user profile was used; this is component evidence, not app qualification.


### Chromium integration successor

The first full pinned-Chromium compilation exposed SDK/style and unsafe-buffer
errors in the initial adapter closure. The successor uses the pinned SDK's
`base::DictValue`, bounded span decoding for reparse and stream records, and a
narrow documented Windows-owned ACL allocation boundary. CNG's authenticated
mode descriptor is initialized explicitly with the same size/version/zeroed
fields as the SDK macro; the envelope and derivation remain unchanged. This
successor must replay the key vectors and component tests and compile in the
actual Chromium target before it can inherit any earlier component result.

An unpublished timed-out mount intent remains owned even while its physical
stub is plain. Exact normal owner exit and observed matching PID/birth
termination, or exact appeared-mount withdrawal, must establish terminality.
The new delayed-command fixture suspends only its own dummy provider UI thread,
retains the intent across the short test timeout, always resumes that thread,
and checks normal cleanup. Production command deadlines are unchanged.

Legacy upgrade now prepares the wrapped key and verified encrypted profile at
one recorded temporary stub before moving the original. The temporary mount is
never admitted to Core/Chromium. The already recorded empty stub is published by
rename after preparation and source revalidation, avoiding an unjournaled new
directory in the publication gap. Private source/copy receipts stay encrypted.

Removal records only opaque ciphertext-relative retirement metadata outside the
vault. Current Core ordinary-profile/revision authority plus the exact published
ordinary root and Identity binds postcommit cleanup; recovery does not adopt a
fresh snapshot as deletion authority. Unknown ciphertext additions are retained
with an incomplete-cleanup marker. Once the mount and all handles are gone, that
inert old copy does not prevent ordinary browsing or quit. Credential Manager
acknowledgement remains a separate checked step after old storage retirement.
The complete adapter recovery, index-copy cancellation and crash fixtures remain
unqualified until their own Windows receipts exist. Neither ARM64 app delivery
nor x86-64 runtime parity is established by the component checks above.


### In-process provider crash withdrawal (source checkpoint 7)

The read-only dead-volume proof now lives in the provider owner and is reused
by the adapter. It requires the existing published mount's cached NT root,
matching owned process HANDLE/PID/birth observed exited, and a failed open of
that exact virtual root with only missing-file/path or withdrawn-device errors.
It cannot adopt a plain path, unknown alias or live provider as proof.

A separate private crash-alias route retains that witness, holds the original
physical mountpoint against writers/rename, verifies its recorded inode and
junction target, and removes only the matching tag. Its observation explicitly
records crash withdrawal with no normal controller acknowledgement. Generic
`RetireAlias` and startup recovery retain their strict existing defaults; no
force/global-unmount route is added. Native must still retire Core and all
consumers before invoking normal session sealing.

The new disposable crash fixture deliberately terminates only its exact
hash-admitted dummy engine, waits for its recorded root to become inaccessible,
checks that an unrelated replacement at the pathname is untouched, restores
the original recorded stub, and verifies crash-tag cleanup, denied plaintext
creation and the original child process's terminal state. The fixture does not
operate on the current app or any user profile. These successor source changes
need their own Windows compiler/runtime receipts; earlier normal-unmount passes
do not establish crash withdrawal or the complete application lifecycle.


### Physical mountpoint denial (source checkpoint 8)

A verified canonical or temporary mount seals its exact physical mountpoint
before Core/Chromium admission. The encrypted target remains writable. The
physical stub permits read/traversal, descriptor maintenance and file-attribute
maintenance, while denying child data/append creation and delete. The same deny
policy remains in force after engine death and throughout tag removal. An ACL
failure refuses admission and retains the owned mount for cleanup.

Tag retirement now requests only read/write attributes, without granting child
creation. Microsoft's [FSCTL_DELETE_REPARSE_POINT reply specification](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-fscc/97905ace-a734-442d-ac18-bc7b11433871)
explicitly permits handles opened for file-data **or file-attribute** writes.
The original pinned Dokany `dokan/mount.c` opens the physical directory with
`GENERIC_WRITE` to set/delete its reparse tag. The app-local user-mode DLL now
requests only `FILE_WRITE_ATTRIBUTES` at those two sites; the installed driver
is unchanged. The [modification and source/build record](DOKANY_MODIFICATIONS.md)
contains the public contracts, exact source identity and reproduction route.
This compatibility change still requires an actual normal-user runtime witness.

Only an exact closed empty stub with no owned mounts may receive narrow DELETE
permission for a recorded rename/removal. Child creation remains denied. The
canonical stub stays sealed before password verification and throughout remount;
the exact temporary legacy-preparation stub is also sealed before mounting. Ordinary profile data and
unknown directory entries are never granted cleanup authority by this policy.

The crash fixture first proves normal unmount/remount with a denied physical
stub and a writable encrypted target. Immediately after faulting its exact dummy
engine it repeatedly attempts DOS-alias writes, checks replacement refusal in a
separate closed operation, then repeats write attempts through exact crash-tag
retirement and afterward. Any physical-volume creation or nonempty plain stub
fails the fixture. This source supersedes the uncaptured checkpoint-7 draft;
no crash/denial runtime pass is claimed until the sole operator records one.


### Interrupted unpublished legacy preparation (source checkpoint 10)

Checkpoint 9 was rejected during independent review: an old `upgrade-preparing`
phase and a plain stub did not exclude a queued command that could publish a
mount later. It was not accepted or deployed. Schema 3 now writes a durable
`upgrade-no-command` record before key preparation or any owner command. Before
initialization or mount intent, Aven starts only its namespaced receiver, saves
its exact PID and creation FILETIME as canonical decimal strings, flushes that
intent record, and only then issues the command. No JSON floating-point roundtrip
is used. Missing, malformed and overflow identities refuse the proof.

The read-only inert classifier requires either the explicit schema-3 no-command
marker with zero owner/empty roots/plain stub, or a recorded owner proven no
longer running. A matching PID/birth must be observed signaled; an absent PID
(`ERROR_INVALID_PARAMETER`) or an opened PID with a different creation time
also excludes that recorded identity. Access denial, query failure and unknown
errors refuse classification. A reused PID is never terminated. Schema-2 or
unknown command history stays unclassified and is not rewritten by rollback.

The exact original must still be ordinary at its canonical inode, no reserved
moved-source sibling may exist, recorded container/stub IDs must match, and all
recorded or exact-stub observed virtual roots must be inaccessible with the
bounded missing/withdrawn-device errors. A live root, changed identity or unknown
reparse target stays pending. The retained unresolved session may recheck only
this read-only proof when the old owner later terminates.

`abandoned_preparation()` remains a distinct refused result with no process,
mount or directory handles. Classification launches no provider, rewrites no
journal, deletes nothing and derives no cleanup authority from a fresh snapshot.
The original and unknown incomplete artifacts stay preserved. Native retains
the visible unfinished-encryption error outside active sealing, preserves its
verifier and keeps the legacy protected Space locked. A same-credential retry
truthfully refuses unfinished setup. Removal `cleanup_only()` and strict tag
retirement remain separate.

The existing file fixture covers stopped/absent/live/different-birth identities,
real self-process access denial with its DACL restored before assertions,
lossless decimal boundaries, before-key and missing-receipt preservation and
identity/moved-source refusal. The paused-owner fixture now refuses inert proof
while a timed-out old command could still publish, then accepts only after exact
owner termination and owned cleanup. The genuine crash fixture also supplies its
recorded owner identity before checking withdrawn-volume classification. These
component tests and the actual schema/Native interruption/quit join require fresh
Windows receipts; checkpoint-8 passes do not qualify this successor. This Aven
change is independently authored from its explicit requirements and own adapter
source on 27 November 2026, with no new dependency or filesystem service.


### Hidden backend receiver and activation, 27 November 2026

The first browser reuse fixture (`final-reuse-restore-v5-existing-light`) reported
that the exact bundled A3CE provider's `#32770` receiver took foreground during
real password unlock. The existing Aven patch had hidden-show suppression but
still entered `CPropertySheet::DoModal`. That runtime failure remains the active
reproduction; source preparation does not qualify the successor.

The narrow licensed UI patch now creates that same named receiver as a hidden
modeless property sheet with explicit styles excluding `WS_VISIBLE`, plus
`WS_EX_NOACTIVATE|WS_EX_TOOLWINDOW`. Its existing message handling runs through
`RunModalLoop` without `MLF_SHOWONIDLE`. Empty normal exit ends that loop and
destroys the modeless window exactly once; one flag handles exit arriving during
creation. Explicit backend restore/show routes are disabled. Startup/framework
messages cancel without a dialog, and the command-buffer allocation error uses
the existing IPC error response. Filesystem algorithms, secret transport,
namespace/peer checks and in-use unmount policy remain unchanged.

This follows Microsoft's public [modeless property sheet](https://learn.microsoft.com/en-us/cpp/mfc/creating-a-modeless-property-sheet?view=msvc-170),
[CWnd loop/lifetime](https://learn.microsoft.com/en-us/cpp/mfc/reference/cwnd-class?view=msvc-170),
[extended-style](https://learn.microsoft.com/en-us/windows/win32/winmsg/extended-window-styles)
and [message-box override](https://learn.microsoft.com/en-us/cpp/mfc/reference/cwinapp-class?view=msvc-170)
APIs, consulted 27 November 2026. The [window-position documentation](https://learn.microsoft.com/en-us/windows/win32/winmsg/wm-windowposchanging)
states that changing `SWP_NOACTIVATE` during `WM_WINDOWPOSCHANGING` is ignored;
that flag change alone is not the fix. No MFC private implementation or browser
refocus workaround is used.

The existing owned-runtime fixture now observes foreground/show events and
visible top-level windows belonging to the exact provider image throughout
initialization, mount, busy refusal, wrong-key IPC error and sealing. It issues
no desktop input and never restores focus. It also checks normal exit0.
Windows engine build, that real focus witness and the existing ambiguity/crash
replays must pass before a new package supersedes the retained A3CE reproduction.

The real F0B8 and disabled-window 6A96 successors still took foreground while
their receiver remained hidden. The strict observer rejected both; disabling
the receiver and suppressing default dialog focus were insufficient. The F997
successor installed a `WH_CBT` hook for `GetCurrentThreadId()` only, before any
receiver creation. It vetoed only `HCBT_ACTIVATE` and `HCBT_SETFOCUS` and passed
every other notification to the next hook. The hook remains installed through
receiver and framework destruction. Installation failure creates no receiver or
ready pipe and retains the existing nonzero startup-failure exit. No external
thread, keyboard/mouse hook, foreground lock or browser refocus is involved.

Microsoft's public [CBT callback](https://learn.microsoft.com/en-us/windows/win32/winmsg/cbtproc)
and [thread hook installation](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-setwindowshookexw)
contracts were consulted on 27 November 2026. The message-only-window alternative
would also require changing receiver discovery and proving property-sheet child
compatibility; the narrower veto was tried first. It passed the helper-not-in-
foreground checks but failed the stronger prior-foreground witness. In the
isolated test, a visible owned window held foreground for the 250 ms baseline,
then lost activation and focus during provider initialization. Foreground stayed
NULL until the helper exited and the previous window returned automatically.
The wrong-key owner repeated the result; input time remained unchanged and the
property checks stayed valid. No Native browser process was involved. See
`provider-prior-foreground-component-result.json` in the private capability
receipts. The veto does not meet the requirement and is removed from the next
source candidate.

The message-only experiment creates a real `CWnd` anchor with `HWND_MESSAGE`
through public `CWnd::CreateEx`, then creates the existing property sheet as its
child through public `CPropertySheet::Create`. Its pages and command loop remain
the actual licensed provider engine. Creation establishes the hierarchy before
any activation; no post-creation reparenting or focus repair is used. The sheet
is destroyed before its anchor. Startup remains refused until the existing
secret buffers and pipe are ready. Exact nonce anchor/child discovery requires
both owned process IDs and retains process birth, image and pipe checks; there
is no ordinary-window fallback. The controller remains pipe-only.

Public [message-only windows](https://learn.microsoft.com/en-us/windows/win32/winmsg/window-features#message-only-windows),
[CWnd creation](https://learn.microsoft.com/en-us/cpp/mfc/reference/cwnd-class?view=msvc-170#createex),
[child property-sheet creation](https://learn.microsoft.com/en-us/cpp/mfc/reference/cpropertysheet-class?view=msvc-170#create)
and [child lookup](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-findwindowexw)
were consulted on 27 November 2026. The actual 6CA95D6B helper created its child
and completed the storage lifecycle, but its STATIC anchor became foreground
during initialization. The same valid baseline, unchanged input and strict
observer rejected it. The failed result is retained in
`provider-message-only-component-result.json`; it does not qualify a Native
build. The child-anchor experiment is reverted rather than layered into the
next candidate.

### Owned non-input desktop candidate, 27 November 2026

The provider owner now prepares one nonce-named Windows desktop for each engine.
`CreateDesktopW` assigns its caller to the desktop, so only a short-lived
creation-only thread calls it. The storage worker joins that thread with the
request and security descriptor still alive. UI, WinUI and COM UI threads do
not create or wait for it. The caller's existing desktop is checked before and
after creation. No code switches desktops or changes a browser thread's desktop.

The desktop has a protected DACL for the current user and SYSTEM only. It grants
the existing GUI engine read/create-window/menu/hook/enumerate/write-object
rights, omits desktop-switch and journal rights, disables other-account hooks
and is not inheritable. Creation checks the documented desktop enumeration,
then verifies the resulting name, DACL, flags and `UOI_IO=false`. The random
128-bit name and checks are not a claim of an atomic create-only API or isolation
against a malicious process running as the same account.

Only engine process creation supplies its explicit window-station/desktop name.
The controller remains on the ordinary desktop and uses its existing private
pipe; engine-side window messages remain within the engine desktop. Readiness
enumerates only the held verified desktop, matches the unique exact receiver
nonce/PID/class, and retains process-birth, image and pipe
checks. There is no input-desktop receiver fallback. The failed anchor and CBT
code are removed; the earlier hidden modeless receiver and fail-closed secret
buffer/pipe ordering remain.

Normal empty-provider exit must be observed before `CloseDesktop`. A failed
close retains its owned handle for retry. Member order preserves the existing
scoped Job crash fallback before the desktop handle is released; no new kill or
force-unmount path is added. Windows keeps the object alive while other process
references exist. Resource or policy failure refuses encrypted setup rather
than choosing plaintext storage. Desktop heap can limit concurrent engines;
this change does not modify system heap settings. Thread/allocation failures
follow the repository's existing C++ runtime policy.

The standalone tests require exact caller-desktop preservation, positive private
desktop/DACL/noninheritance/non-input identity and owned-enumeration membership,
denied switch access, retained
prior foreground throughout the actual lifecycle, and owned desktop retirement
after normal/error/ambiguous/crashed engine exit. They retain the original
input-desktop helper-focus predicate and the strengthened transient-loss gate.
Compilation and real Windows replay are still required before a Native rebuild.

Implementation sources are Aven's own provider owner and the existing MIT
engine patch, plus Microsoft's public
[desktop creation](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-createdesktopw),
[process desktop selection](https://learn.microsoft.com/en-us/windows/win32/api/processthreadsapi/ns-processthreadsapi-startupinfow),
[thread desktop connection](https://learn.microsoft.com/en-us/windows/win32/winstation/thread-connection-to-a-desktop),
[desktop rights](https://learn.microsoft.com/en-us/windows/win32/winstation/desktop-security-and-access-rights),
[owned desktop enumeration](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-enumdesktopwindows),
[object identity](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-getuserobjectinformationw)
and [desktop close](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-closedesktop)
contracts, consulted 27 November 2026. No proprietary implementation research
was used.

The first isolated startup compiled but failed before mounting. The bounded
test-only trace proved desktop verification, the exact unique receiver on the
owned desktop, a live identity-bound engine and the expected pipe server PID.
Only `GetThreadDesktop` for the foreign receiver thread returned NULL with
access denied. The extra foreign borrowed-handle query is therefore removed
from acceptance; enumeration through the verified owned `HDESK` already proves
membership. This does not add permissions or an input-desktop fallback. The
diagnostic retains that advisory query without granting it authority. See
`provider-isolated-start-diagnostic-component-result.json`. The corrected
startup and full lifecycle still require actual Windows replay.
