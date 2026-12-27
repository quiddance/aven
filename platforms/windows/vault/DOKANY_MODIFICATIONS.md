# Aven's app-local Dokany library

Recorded 27 November 2026. The user-mode `dokan2.dll` is built from the
LGPL-3.0-or-later Dokany 2.3.1.1000 source, commit
`f1d5de68ff459af94e309cfdd171e4b8ca2af4dd`. The corresponding unmodified source
archive is bundled as `source/dokany-v2.3.1.1000.zip` (SHA-256
`e017405580bf1cede17a7d5fe0d310571ff81dbb10cf4c9f8033ff89ee477fc8`). Its
copyright headers and license texts are retained.
The incorporated GPL-3.0 text is also bundled; the verbatim text comes from
the permitted pinned Chromium source's `third_party/ffmpeg/COPYING.GPLv3`,
with the Free Software Foundation's copyright and copying notice intact.

The bundled `source/platforms/windows/vault/dokan-mount-attributes.patch`
changes exactly two access requests in `dokan/mount.c`: creating and deleting
the directory mountpoint's reparse tag request `FILE_WRITE_ATTRIBUTES` instead
of `GENERIC_WRITE`. No filesystem, cryptography, kernel driver, wire protocol,
export, or version change is intended. This permits Aven's physical mountpoint
to keep denying child file/directory creation before, during and after mounting.
The encrypted target remains writable.

The public Microsoft specifications permit file-attribute-write access for
[setting a reparse point](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-fsa/4aeefef8-92c3-4abc-af7a-a610caf8a165)
and
[deleting a reparse point](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-fsa/0b7952d6-9588-4c9c-bbb7-4875014a0fac).
These public contracts and the appropriately licensed source are the
implementation basis; actual normal-user mount/unmount compatibility requires
separate runtime verification.

To reproduce the user-mode library, extract the bundled archive to a fixed
`<cache>/source` directory and place the unchanged archive in `<cache>/downloads`.
From the matching Visual Studio v145 ARM64 or x64 developer environment with
the Windows SDK and Spectre CRT installed, run the bundled
`source/platforms/windows/vault/build-dokan.ps1 -Cache <cache> -BuildRoot <output>
-Python <native-python> -Architecture arm64` (or `x64`). The adjacent bundled
`source/tools/windows_vault.py` verifies every source file against the pinned
archive, permitting only the two reviewed substitutions. The build receipt
records all source hashes, recipe/tool identities and the resulting DLL hash.

The DLL is dynamically linked beside `AvenVaultProvider.exe` and
`AvenVaultControl.exe`; Aven's package manifest records its admitted bytes.
The installed signed Dokany driver and architecture-specific official installer
are unchanged. This source/build record does not claim that runtime checks or
the separate dependency-publication review have passed.

## Using a modified user-mode library

You may modify the library and reverse engineer the combined work to debug
those modifications. Preserve the signed driver. Use an independent copy of
the application with a disposable profile and no personal data.

The supplied build recipe verifies Aven's exact changes. To build a different
version, apply the supplied patch to the matching sources, make your edits
and build the user-mode project using the MSBuild settings in the recipe.
Keep the same architecture, DLL name, ABI and compatible driver interface.
The release verifier only qualifies the distributed version.

In the separate local copy, replace `PrivateStorage/dokan2.dll` with the
compatible build. Update only its entry in `PrivateStorage/manifest.json`
to the lowercase SHA-256 digest of the replacement. Save as UTF-8 without
a byte-order mark. Aven reads this manifest at startup and checks the
library before loading it. Keep the other file identities unchanged.
The modified copy is independent of the signed update distribution.
Verify loading, mounting, unmounting and reopening with synthetic data
before relying on the build.
