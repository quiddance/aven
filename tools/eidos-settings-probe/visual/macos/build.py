"""Link the paired synthetic collectors on the Mac host. Never launch them."""

import argparse
import fcntl
import hashlib
import json
import runpy
import subprocess
import tempfile
from contextlib import ExitStack
from pathlib import Path

SOURCE = Path(__file__).resolve().parent
ROOT = SOURCE.parents[3]
OUT = ROOT / ".local/visual-profile-mac"
FOOTER_OUT = ROOT / ".local/visual-footer-mac"
FOOTER_SHA = "3f2654f11f52fbd3bdbbfb73c0e9a5ed873620623b8512cbfec45489d9c674f9"
DOWNLOADS_OUT = ROOT / ".local/visual-empty-downloads-mac"
LIBRARY_SHA = "c2786c00cc6e76ec569894b5796c1e838dbe5794d9ad3178b0bcccea60da5046"
DOWNLOAD_VIEWS_SHA = "b73549de6760bd4e72b887c0015c4a68d2f6f8008163c6528f1e4ad5f0bcc516"
DOWNLOAD_BODY_SHA = "248ff15af841d6c2c069b165855589b7698acea4f7b7cf60996d470284009c73"
LOADING_OUT = ROOT / ".local/visual-loading-mac"
LOADING_SHA = "30bbd3bc7a35b5bcdde76e86f9e1e5b3b8d04daf46407222b53876638cbd6470"
SPLIT_BOARD_SHA = "a882e4da0ecf25300828d42877034fd6659e06a3fb89af9960c6c95b41e457b2"
REGULAR_OUT = ROOT / ".local/visual-regular-tab-mac"
REGULAR_LORICA = "e871f31523ae04cc3cfb2aba772419bdf92d5fc3"
REGULAR_SHA = "3fbe882a880a03e0d56f7dc0f44c2b59dd5927925aa85938b777ecae996cfa2a"
NEW_TAB_OUT = ROOT / ".local/visual-new-tab-mac"
NEW_TAB_MAIN = "271a93bcce72dc4c88e16e425e9b67bd0f35a495"
UI = Path("platforms/macos/Sources/AvenUI")
TAB_SHA = "784807111e65cc07e9c1a0417395d90f069f4e3f3abf36386694e396ad5bef2a"
BUTTON_SHA = "b048c5183a49b748a0db703a2045f04b474e9050acf7d81d974c8a3eee37bb87"
STYLE_SHA = "76de306c06bdf28f3b67cb4a0072d995fd84bf6d5afdb463abcafb37508632b2"
ROW_STYLE_SHA = "97999313b3756e81c740a01bd5fa89ae64e744eda5fb8f15caa519d911e62360"
PRESET_OUT = ROOT / ".local/visual-preset-mac"
PRESET_MAIN = "4c7d4e1cc79047bea07133dc43fdff39b64df176"
LORICA = "6b96591b814217bcd0b93de9e72f4045b421d398"
PRESET_SDK = "920cb43701b89963f67cf692dbbeda907c3195fc"
PRESET_TREE = "f05cc8b3b5be54616e9a634f3cfa2a97d941ad2c"
PICKER = Path("platforms/macos/Sources/AvenUI/SpaceIconPicker.swift")
PICKER_SHA = "c0a02e98f0c56dc71115d515f854ad8c37676a14cac4693fc174523193943f2e"
GRID_SHA = "9d18b814517d0f34205db5dde077bcfa59a042111f61ecfe2e0e67b32cf3dfd5"
MAIN = "430a586276f1b90307ed8b6689ffbeac2e9a637b"
PROFILE = Path("platforms/macos/Sources/AvenUI/ProfileSettings.swift")
FILE_SHA = "2511e8218419ad7570f865567bca3c187ebca4bc005b87ad4c49fc95fced1c90"
CONTROLS_SHA = "b3af939bc71d05eb25068f3286b450541d2040d46504b4f71686616558fd9f2f"
FIND = runpy.run_path(str(ROOT / "tools/eidos-find-probe/visual/macos/build.py"))
git = FIND["git"]
digest = FIND["digest"]


def footer_view(root):
    """Use the original regular sidebar body and menu, without the tab-window branch."""
    for name, expected in (
        ("SidebarFooter", "c3b5b45ff9d730d03e96e7e1e67ea9c770eca19540fea9ff2951e6ca2b0ac6de"),
        ("AvenView", "466321a7317221bcc11c0fc166d533511804cea5d2b3783ec4425105132655b7"),
        ("DownloadViews", DOWNLOAD_VIEWS_SHA),
        ("SpaceSettings", "c90fa1888e2b422c8140aea05b5b872886d496051f1cb877a96c5ebd45ecb7e1"),
        ("SpaceButtonPress", "498505fc9695f49d28f27a8e483341324f8afb4e2605a8e7fbd76dbbd7b1780c"),
    ):
        if digest(root / UI / f"{name}.swift") != expected:
            raise SystemExit(f"Unexpected {name} reference")
    lines = (root / UI / "AvenView.swift").read_bytes().splitlines(keepends=True)
    body = b"".join(lines[846:858] + lines[928:975] + lines[978:990] + lines[991:992])
    if hashlib.sha256(body).hexdigest() != FOOTER_SHA:
        raise SystemExit("Unexpected regular footer source")
    return (
        rb"""import SwiftUI
import AvenCore
import AvenKit
@testable import AvenUI

struct ReferenceFooter: View {
    @ObservedObject var store: AvenStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var downloadHover = DownloadHover()
    private let editingSpace: UUID? = nil
    private let spaceDraft = SpaceEditorDraft()
    init(store: AvenStore) { self.store = store }
    private func begin(_ kind: SpaceSheet) { fatalError("Capture only") }
    private func begin(_ kind: SpaceSheet, inSpace id: UUID) { fatalError("Capture only") }
    private func confirmSpaceDeletion(_ space: AvenSpace) { fatalError("Capture only") }
    private func selectSidebarSpace(_ id: UUID) { fatalError("Capture only") }
    var body: some View { sidebarFooter }
"""
        + body
        + b"}\n"
    )


def downloads_view(root):
    """Keep the private Library body with just its Downloads branch. No rail."""
    source = (root / UI / "LibraryView.swift").read_bytes()
    lines = source.splitlines(keepends=True)
    # Retain the original Group, layout, header and prompt. Remove only
    # the switch and the other cases, including the private ArchivedTabs.
    body = b"".join(lines[80:91] + lines[95:98] + lines[103:116])
    if (
        hashlib.sha256(source).hexdigest() != LIBRARY_SHA
        or hashlib.sha256(body).hexdigest() != DOWNLOAD_BODY_SHA
        or digest(root / UI / "DownloadViews.swift") != DOWNLOAD_VIEWS_SHA
    ):
        raise SystemExit("Unexpected main Library body or Downloads views")
    return (
        rb"""import SwiftUI
import AvenKit
@testable import AvenUI

struct ReferenceDownloads: View {
    @ObservedObject var store: AvenStore
    let section: LibrarySection = .downloads
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query: String

    init(store: AvenStore) {
        self.store = store
        _query = State(initialValue: store.downloads.filter.query)
    }

    var body: some View { libraryBody }

"""
        + body
    )


def reference_view(path):
    """Keep the main picker subtree verbatim. Never invoke its menu actions."""
    raw = path.read_bytes()
    lines = raw.splitlines(keepends=True)
    controls = b"".join(lines[144:176])
    if hashlib.sha256(raw).hexdigest() != FILE_SHA or hashlib.sha256(controls).hexdigest() != CONTROLS_SHA:
        raise SystemExit("Unexpected ProfileSettings.swift or profileControls source")
    return b"".join(
        [
            b"@testable import AvenUI\nimport AvenCore\n",
            *lines[:9],
            b"struct ReferenceProfiles: View {\n",
            *lines[10:14],
            b"    init(store: AvenStore, selected: UUID) {\n",
            b"        self.store = store\n",
            b"        _selected = State(initialValue: selected)\n",
            b"    }\n",
            *lines[30:34],
            b"        }\n    }\n",
            controls,
            b'    private func confirmRemoval() { fatalError("Capture only") }\n}\n',
        ]
    )


def preset_view(path):
    """Keep the caption and grid through onAppear. Exclude just Divider and EmojiField."""
    raw = path.read_bytes()
    lines = raw.splitlines(keepends=True)
    grid = b"".join(lines[15:51])
    if hashlib.sha256(raw).hexdigest() != PICKER_SHA or hashlib.sha256(grid).hexdigest() != GRID_SHA:
        raise SystemExit("Unexpected SpaceIconPicker.swift or preset grid")
    view = b"".join([*lines[:51], *lines[53:]]).replace(b"struct SpaceIconPicker:", b"struct ReferencePresets:")
    return b"@testable import AvenUI\n" + view


def new_tab_view(root):
    """Extract the resting button. Omit store commands, tooltip and the bounds preference."""
    tab = (root / UI / "TabSidebar.swift").read_bytes()
    style = (root / UI / "SidebarStyle.swift").read_bytes()
    row = tab.splitlines(keepends=True)[558:567]
    lines = style.splitlines(keepends=True)
    styles = b"".join(lines[:15] + lines[39:86])
    for data, expected in ((tab, TAB_SHA), (style, STYLE_SHA), (b"".join(row), BUTTON_SHA), (styles, ROW_STYLE_SHA)):
        if hashlib.sha256(data).hexdigest() != expected:
            raise SystemExit("Unexpected New Tab row or AvenButtonStyle source")
    return b"".join(
        [
            styles,
            b"struct ReferenceNewTab: View {\n    var body: some View {\n",
            row[0],
            b'                                fatalError("Capture only")\n',
            *row[2:-1],
            row[-1].split(b".help(")[0],
            b"\n    }\n}\n",
        ]
    )


def regular_tab_view(root):
    """Keep the original selection style, full private label and close button verbatim."""
    tab = (root / UI / "TabSidebar.swift").read_bytes()
    lines = tab.splitlines(keepends=True)
    row = b"".join(lines[915:920] + lines[973:1135])
    if hashlib.sha256(tab).hexdigest() != TAB_SHA or hashlib.sha256(row).hexdigest() != REGULAR_SHA:
        raise SystemExit("Unexpected TabSidebar.swift or SidebarTabLabel source")
    return (
        b"@testable import AvenUI\n"
        + b"".join(lines[:4])
        + row
        + b"""
@MainActor
func referenceRegularTab(_ tab: AvenTab, store: AvenStore) -> some View {
    SidebarTabLabel(
        tab: tab, store: store, selected: store.space.selectedTabID == tab.id, developer: false,
        picked: store.tabSelection.ids.contains(tab.id), detail: false, open: nil,
        renaming: .constant(false), folderPath: nil)
        .environmentObject(TabDragSession())
}
"""
    )


def verify_new_tab_sources():
    # The cached catalog objects are from PRESET_MAIN. Report that actual revision
    # even when the relevant source trees match the newer main exactly.
    sources = ["core/Sources", "platforms/macos/Sources", "platforms/ios/Sources", "assets/icons"]
    if git(ROOT, "diff", "--name-only", PRESET_MAIN, NEW_TAB_MAIN, "--", *sources):
        raise SystemExit("New Tab main differs from cached Swift or icon sources")
    if git(ROOT, "diff", "--name-only", NEW_TAB_MAIN, "HEAD", "--", "assets/icons"):
        raise SystemExit("Candidate icon assets changed")
    print("New Tab cached reference", PRESET_MAIN, "source equivalent through", NEW_TAB_MAIN)


def verify_preset_sources(root, backend, baseline=PRESET_MAIN, *, loading=False, downloads=False, footer=False):
    sources = [
        "Package.swift",
        "Package.resolved",
        "core/Sources",
        "platforms/macos/Sources",
        "platforms/macos/chromium/bridge",
        "platforms/ios/Sources",
    ]
    if git(root, "diff", "--name-only", baseline, "--", *sources):
        raise SystemExit("Reference object sources differ from preset main")
    artwork = [
        "platforms/macos/Sources/AvenUI/AvenIcon.swift",
        "platforms/macos/Sources/AvenKit/AvenIconCatalog.swift",
        "platforms/macos/Sources/AvenKit/Resources/AvenIcons.json",
        "core/Sources/AvenCore/SpaceIconPresets.swift",
        "core/Sources/AvenCore/SpaceSymbols.swift",
    ]
    if git(ROOT, "diff", "--name-only", baseline, "HEAD", "--", *artwork):
        raise SystemExit("Candidate preset catalog or artwork changed")
    revision = git(backend, "rev-parse", "HEAD")
    if (
        git(backend, "rev-parse", "HEAD^{tree}") != PRESET_TREE
        or (revision != PRESET_SDK and revision != git(backend, "rev-parse", "origin/main"))
        or git(backend, "status", "--porcelain", "--untracked-files=all")
    ):
        raise SystemExit("Expected clean preset Eidos revision or identical merged main")
    label = "loading" if loading else "regular tab" if baseline == NEW_TAB_MAIN else "preset"
    if footer:
        label = "sidebar footer"
    if downloads:
        label = "empty downloads"
    print(label, "source and object build", baseline, "Eidos", revision, "tree", PRESET_TREE)


def lorica_objects(root, ref, debug, commands, revision=LORICA):
    pins = json.loads((root / "Package.resolved").read_text())["pins"]
    if len(pins) != 1 or pins[0]["identity"] != "lorica" or pins[0]["state"]["revision"] != revision:
        raise SystemExit("Unexpected reference Lorica resolution")
    checkout = ref / "swift/checkouts/lorica"
    if FIND["reference_sources"](checkout, revision) != checkout:
        raise SystemExit("Aliased Lorica checkout")
    matches = [c for c in commands.values() if c["moduleName"] == "LoricaPreferences"]
    if len(matches) != 1:
        raise SystemExit("Expected one LoricaPreferences build")
    command = matches[0]
    tracked = git(checkout, "ls-files", "--", "sdk/swift").splitlines()
    sources = {checkout / name for name in tracked if name.endswith(".swift")}
    if not debug.is_relative_to(ref / "swift"):
        raise SystemExit("Unexpected reference scratch directory")
    module = debug / "LoricaPreferences.build"
    objects = {module / (source.name + ".o") for source in sources}
    if (
        not sources
        or len(objects) != len(sources)
        or sorted(map(Path, command["sources"])) != sorted(sources)
        or sorted(map(Path, command["objects"])) != sorted(objects)
        or set(module.glob("*.o")) != objects
        or any(not path.is_file() or path.resolve(strict=True) != path for path in sources | objects)
    ):
        raise SystemExit("Unexpected LoricaPreferences sources or objects")
    print("LoricaPreferences", revision, {path.name: digest(path) for path in sorted(objects)})
    return sorted(objects)


def link(args, out):
    baseline = PRESET_MAIN if args.presets or args.new_tab else MAIN
    if args.regular_tab or args.loading or args.empty_downloads or args.footer:
        baseline = NEW_TAB_MAIN
    reference_root = FIND["reference_sources"](args.reference_root, baseline)
    candidate = git(ROOT, "rev-parse", "HEAD")
    if git(ROOT, "status", "--porcelain", "--untracked-files=all"):
        raise SystemExit("Expected a clean candidate checkout")
    backend = ROOT.parent / "eidos"
    if args.presets or args.new_tab or args.regular_tab or args.loading or args.empty_downloads or args.footer:
        if candidate == baseline:
            raise SystemExit("Expected a distinct preset candidate")
        verify_preset_sources(
            reference_root, backend, baseline, loading=args.loading, downloads=args.empty_downloads, footer=args.footer
        )
        if (args.regular_tab or args.loading or args.empty_downloads or args.footer) and git(
            ROOT, "diff", "--name-only", baseline, "HEAD", "--", "assets/icons"
        ):
            raise SystemExit("Candidate icon assets changed")
        if args.new_tab:
            verify_new_tab_sources()
    elif git(backend, "rev-parse", "HEAD") != FIND["EIDOS"]["58"] or git(backend, "status", "--porcelain"):
        raise SystemExit("Expected clean Eidos #58")
    host = args.host.resolve(strict=True)
    archive = args.archive.resolve(strict=True)
    frontend = host / "libEidosHost.a"
    if (
        archive.name != "libaven_settings_probe.a"
        or digest(archive) != args.archive_sha256
        or digest(host / "eidos_ui.h") != digest(backend / "include/eidos_ui.h")
        or digest(host / "EidosHost.swiftmodule") != args.module_sha256
        or digest(frontend) != args.host_sha256
    ):
        raise SystemExit("Unverified capture inputs")
    ref = args.reference.resolve(strict=True)
    debug = (ref / "swift/debug").resolve(strict=True)
    commands = json.loads((debug / "description.json").read_text())["swiftCommands"]
    FIND["check_reference_objects"](reference_root, debug, commands)
    flags = next(c for c in commands.values() if c["moduleName"] == "AvenUI")["otherArguments"]
    package = flags[flags.index("-package-name") + 1]
    if not package.isidentifier():
        raise SystemExit("Invalid reference package name")
    maps = [x for i, flag in enumerate(flags) if flag == "-Xcc" for x in flags[i : i + 2]]
    modules = ["AvenCore", "AvenWebKit", "AvenBridge", "CustosMac", "AvenKit", "AvenUI"]
    objects = [p for name in modules for p in sorted((debug / (name + ".build")).glob("*.o"))]
    if args.regular_tab or args.loading or args.empty_downloads or args.footer:
        objects.extend(lorica_objects(reference_root, ref, debug, commands, REGULAR_LORICA))
        catalog = debug / "Aven_AvenKit.bundle/Resources/AvenIcons.json"
        if digest(catalog) != digest(reference_root / "platforms/macos/Sources/AvenKit/Resources/AvenIcons.json"):
            raise SystemExit("Unexpected reference icon bundle")
    elif args.presets:
        objects.extend(lorica_objects(reference_root, ref, debug, commands))
    with tempfile.TemporaryDirectory(dir=out) as directory:
        work = Path(directory)
        if args.footer:
            extracted = work / "ReferenceFooter.swift"
            extracted.write_bytes(footer_view(reference_root))
            print("Sidebar footer", FOOTER_SHA, "generated", digest(extracted))
        elif args.empty_downloads:
            extracted = work / "ReferenceDownloads.swift"
            extracted.write_bytes(downloads_view(reference_root))
            print("Library Downloads body", DOWNLOAD_BODY_SHA, "generated", digest(extracted))
        elif args.loading:
            for name, expected in (("PageLoadingIndicator", LOADING_SHA), ("SplitBoard", SPLIT_BOARD_SHA)):
                if digest(reference_root / UI / f"{name}.swift") != expected:
                    raise SystemExit(f"Unexpected {name} reference")
                print(name, expected)
            # The collector can directly instantiate the original internal view.
            extracted = None
        elif args.regular_tab:
            extracted = work / "ReferenceRegularTab.swift"
            extracted.write_bytes(regular_tab_view(reference_root))
            print("SidebarTabLabel", REGULAR_SHA, "generated", digest(extracted))
        elif args.new_tab:
            extracted = work / "ReferenceNewTab.swift"
            extracted.write_bytes(new_tab_view(reference_root))
            print("New Tab", BUTTON_SHA, "row style", ROW_STYLE_SHA, "generated", digest(extracted))
        elif args.presets:
            extracted = work / "ReferencePresets.swift"
            extracted.write_bytes(preset_view(reference_root / PICKER))
            print("preset grid", GRID_SHA, "generated", digest(extracted))
        else:
            extracted = work / "ReferenceProfiles.swift"
            extracted.write_bytes(reference_view(reference_root / PROFILE))
            print("profileControls", CONTROLS_SHA, "generated", digest(extracted))
        reference = [
            "-D",
            "REFERENCE",
            "-I",
            debug / "Modules",
            *maps,
            *([extracted] if extracted else []),
            *objects,
            ref / "cargo/release/libcustos.a",
            "-liconv",
            "-lsqlite3",
        ]
        header = SOURCE.parent / ("NewTabCapture.h" if args.new_tab else "ProfileCapture.h")
        if args.footer:
            header = SOURCE.parent / "FooterCapture.h"
        elif args.empty_downloads:
            header = SOURCE.parents[1] / "native/DownloadProbe.h"
        elif args.loading:
            header = SOURCE.parent / "LoadingCapture.h"
        mounted = [
            "-I",
            host,
            "-import-objc-header",
            SOURCE.parent / "RegularTabCapture.h" if args.regular_tab else header,
            frontend,
            archive,
            "-framework",
            "AppKit",
            "-framework",
            "CoreText",
        ]
        if args.presets or args.new_tab or args.empty_downloads or args.footer:
            # Share the verified Aven catalog without linking the browser UI into the candidate.
            catalog = debug / "Aven_AvenKit.bundle/Resources/AvenIcons.json"
            if digest(catalog) != digest(ROOT / "platforms/macos/Sources/AvenKit/Resources/AvenIcons.json"):
                raise SystemExit("Unexpected reference icon bundle")
            artwork = [
                "-I",
                debug / "Modules",
                *maps,
                (reference_root if args.new_tab else ROOT) / UI / "AvenIcon.swift",
                debug / "AvenCore.build/SpaceSymbols.swift.o",
                debug / "AvenCore.build/SpaceIconPresets.swift.o",
                debug / "AvenKit.build/AvenIconCatalog.swift.o",
                debug / "AvenKit.build/resource_bundle_accessor.swift.o",
            ]
            if args.new_tab:
                reference = ["-D", "REFERENCE", extracted, *artwork]
            else:
                mounted.extend(artwork)
        targets = [
            ("ProfileReference", baseline, reference),
            ("ProfileMounted", candidate, mounted),
        ]
        if any((out / name).exists() or (out / name).is_symlink() for name, _, _ in targets):
            raise SystemExit("Occupied output slot")
        for name, revision, extra in targets:
            stamp = work / "Revision.swift"
            stamp.write_text(f'let sourceRevision = "{revision}"\n')
            subprocess.run(
                [
                    "xcrun",
                    "swiftc",
                    "-target",
                    "arm64-apple-macosx14.0",
                    "-Onone",
                    "-swift-version",
                    "5",
                    "-package-name",
                    package,
                    "-parse-as-library",
                    "-module-cache-path",
                    out / "cache",
                    *(["-D", "PRESETS"] if args.presets else []),
                    *(["-D", "NEW_TAB"] if args.new_tab else []),
                    *(["-D", "FOOTER"] if args.footer else []),
                    *(["-D", "REGULAR_TAB"] if args.regular_tab else []),
                    *(["-D", "EMPTY_DOWNLOADS"] if args.empty_downloads else []),
                    *(["-D", "LOADING"] if args.loading else []),
                    SOURCE / "ProfileCapture.swift",
                    SOURCE / "Frames.swift",
                    stamp,
                    *extra,
                    "-o",
                    work / name,
                ],
                check=True,
            )
            subprocess.run(["codesign", "--verify", "--strict", work / name], check=True)
            print(name, revision, digest(work / name))
        for name, _, _ in targets:
            (work / name).rename(out / name)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("reference-root", "reference", "host", "archive"):
        parser.add_argument("--" + key, type=Path, required=True)
    for key in ("host-sha256", "archive-sha256", "module-sha256"):
        parser.add_argument("--" + key, required=True)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument(
        "--empty-downloads", action="store_true", help="Capture the empty Downloads body without the rail"
    )
    mode.add_argument("--loading", action="store_true", help="Capture static page loading fractions")
    mode.add_argument("--footer", action="store_true", help="Capture the resting regular sidebar footer")
    mode.add_argument("--regular-tab", action="store_true", help="Capture resting regular sidebar tab states")
    mode.add_argument("--new-tab", action="store_true", help="Capture the resting sidebar New Tab button")
    mode.add_argument("--presets", action="store_true", help="Capture the standalone Space preset grid")
    args = parser.parse_args()
    out = NEW_TAB_OUT if args.new_tab else PRESET_OUT if args.presets else OUT
    if args.footer:
        out = FOOTER_OUT
    elif args.empty_downloads:
        out = DOWNLOADS_OUT
    elif args.loading:
        out = LOADING_OUT
    elif args.regular_tab:
        out = REGULAR_OUT
    out.mkdir(parents=True, exist_ok=True)
    shared = Path(git(ROOT, "rev-parse", "--path-format=absolute", "--git-common-dir")).parent
    with ExitStack() as stack:
        for root in dict.fromkeys([shared, ROOT]):
            lock = stack.enter_context((root / ".local/engine-operation.lock").open("a"))
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        link(args, out)


if __name__ == "__main__":
    main()
