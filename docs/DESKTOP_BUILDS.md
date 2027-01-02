# Desktop client checks

Run **Desktop client checks** on protected main. For a Mac or Windows client, first stage the existing engine in the private controller. Compare its selected source, architecture, producer and controller revision with the intended test. Supply only the target and SHA-256 from that run. The digest is public. Never supply a URL, credential or private repository name. If the package expires or is replaced, stage and approve a fresh digest.

The manually dispatched owner job calls a fixed reusable workflow. The main-only desktop-engines environment supplies CLIENT_READER and CLIENT_BUCKET. Its short-lived role can read the designated temporary packages only. Restrict trust to the repository and owner IDs, dispatching maintainer, main ref, environment and exact reusable workflow. The job checks the digest before extraction, discards tool output, strips transfer credentials and tests the client on a new native runner. Only the reviewed build adapter, pinned revisions and finished engine are needed. No compiler checkout, build artifact, installer, signing identity or release is shared through public Actions.

The Mac check builds the client, guardian and VPN helper and runs isolated history smoke with an ad hoc signature. The Windows check builds the unsigned installer, exercises installation and launches the installed client on the disposable machine. These are rehearsal checks. Developer ID signing and upgrade qualification remain separate. See [Intel CI](INTEL_CI.md) for the protected integration jobs.

Select **linux-components** with no digest for the standalone x64 Linux client checks. This builds the Swift bridge, checks the workspace ABI, stages the vault and tests the blocker. Linux also compiles native UI into the Chromium target. A component pass cannot certify that browser. Select **linux-arm64** for the existing, separately qualified Chromium 159 runtime. Its engine inventory is pinned to the QUI-399 Linux build of d212cf37. This job checks all 797 files, builds a fresh Swift bridge and vault, tests the workspace ABI and renders a synthetic page headlessly. Where Ubuntu restricts user namespaces, the runner loads an in-memory [Chromium AppArmor profile](https://chromium.googlesource.com/chromium/src/+/main/docs/security/apparmor-userns-restrictions.md) for the exact executable and removes it after the test. The browser sandbox remains enabled. It does not qualify interactive desktop behavior or change the persistent Ubuntu preview. A future Linux producer must advance the inventory and source pins together.

Based on the desktop build requirements of 30 December 2026, the public Aven sources at c035f246, [GitHub hosted runners](https://docs.github.com/en/actions/reference/runners/github-hosted-runners) and [OIDC claims](https://docs.aws.amazon.com/IAM/latest/UserGuide/reference_policies_iam-condition-keys.html). The workflow and tools/desktop_client.py implement the checks.

## Desktop rehearsal

Use [Desktop rehearsal](../.github/workflows/intel-rehearsal.yml) on protected main to qualify an existing engine. The historical workflow filenames preserve runner trust bindings. The maintainer selects a target and the approved staged package SHA-256. Leave recheck fields empty for a fresh run. A mismatch or cache miss stops the run. There is no compiler or publication fallback.

| Target | New run | Verification-only dispatch |
| --- | --- | --- |
| macos-intel, macos-arm64 | Assemble, example, sign and notarize, verify, upgrade | Verify and upgrade with the [original hashes](INTEL_CI.md#workflow-review-and-verification-retries) |
| windows-x64, windows-arm64 | Assemble the unsigned offline Nightly installer, verify on a separate native Windows runner | Verify the original unsigned installer |
| Linux | Use Desktop client checks | No installer rehearsal yet |

For Windows ARM64 use **Desktop rehearsal** and a reviewed ARM64 Nightly engine. The regular Windows profile build and x64 engines are incompatible. Both jobs require a [Windows 11 ARM64 runner](https://docs.github.com/en/actions/reference/runners/github-hosted-runners). Assembly uses the [Swift NoAsserts toolchain](https://github.com/tryswift/setup-swift/tree/8878a700c23da36ceec2cc4951e23013277683eb), a separate runtime inventory and a native ARM64 setup. The x64 and ARM64 transfers have separate keys. Neither target signs or publishes.

On Windows the verifier checks the assembly identity, executable and embedded runtime before opening setup. It exercises offline consent, installation, installed files, WinUI and Swift loading, profile separation and shutdown. The result does not certify Authenticode, updates, rollback or redistribution. Public logs contain only fixed diagnostics and hashes. Packages stay in the temporary private store under the one-day expiration policy.

For a Windows recheck, confirm a successful assembly from the protected workflow. Provide its run ID, unsigned package hash and receipt hash alongside the staged digest. Leave the signed field empty. A fresh verifier may use a newly staged adapter for the same engine, producer and source pins. Never submit a URL or credential. Expired packages require a new assembly.

New targets must declare their supported stages in tools/desktop_rehearsal.py and native host in tools/desktop_client.py. Add a runner with explicit target and operation checks, a reviewed private adapter, and scoped transfer permissions. Test both successful and rejected combinations. Keep signing isolated from build and test jobs. The final job checks the exact required stages and a verified digest.

QUI-495, 1 January 2027. Based on Aven 890f4ff2, the existing protected Mac rehearsal and [Windows client check](https://github.com/quiddance/aven/actions/runs/52743094614). The initial Windows cache corresponds to bb9d2ad4. A later revision needs its own compatibility check.

QUI-756, 1 January 2027. ARM64 rehearsal based on the Windows x64 workflow at dbcc4105 and the ARM64 files of the same pinned Windows App SDK 2.6.5 and WebView2 1.0.3719.77 packages. See tools/windows_installer.py and tools/tests/test_windows_installer.py.

### Windows ARM64 client diagnostics

Run [Windows ARM64 client check](../.github/workflows/windows-arm64-check.yml) to diagnose WinUI or Swift build failures separately. This job uses only public sources and checks the three DLLs on the same native runner image as the rehearsal. It has no private engine, credentials for transfers, signing environment or upload step. It cannot verify browser startup or setup. QUI-756, 2 January 2027, based on the client build at 1e654a7d and its first native rehearsal.

The independent desktop job measures whether a blank WPF window can hold foreground focus on both Windows 11 ARM64 images, reporting only fixed input, activation and foreground observations. It sends no keyboard or pointer input. A green diagnostic job means the probe ran. Check the sample count before drawing conclusions about focus. The protected verifier separately checks the actual application. An ARM64 desktop coverage warning means the runner verified the owned WinUI window and normal shutdown behind a Windows overlay. Foreground use then requires a separate interactive ARM64 check. QUI-756, 2 January 2027, following the foreground timeout in run 53247190792. See [GetUserObjectInformation](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-getuserobjectinformationw) for the input desktop flag.
