import AvenCore
import Foundation
import XCTest

final class MobileBrowserShortcutTests: XCTestCase {
    func testNewFolderDefaultYieldsToAnExistingMobileBinding() throws {
        let folder = binding("f", .optionShiftCommand)
        XCTAssertEqual(effective(.newFolder, nil), folder)
        let previous = [BrowserCommand.newTab.rawValue: ShortcutOverride(binding: folder)]
        XCTAssertEqual(effective(.newTab, previous), folder)
        XCTAssertNil(effective(.newFolder, previous))

        let replacement = binding("f", .shiftCommand)
        let changed = try MobileBrowserShortcut.updating(
            previous, command: .newFolder, override: ShortcutOverride(binding: replacement))
        XCTAssertEqual(effective(.newFolder, changed), replacement)
        XCTAssertEqual(effective(.newTab, changed), folder)
    }

    func testToolbarFocusDefaultPreservesPreviousMobileBindings() throws {
        let command = BrowserCommand.focusBrowserToolbar
        let toolbar = ShortcutBinding("e", modifiers: ShortcutBinding.option | ShortcutBinding.command)
        let previous = binding("e", .shiftCommand)
        let custom = binding("b", .optionShiftCommand)
        let imported = [BrowserCommand.newTab.rawValue: ShortcutOverride(binding: previous)]
        XCTAssertEqual(effective(command, imported), toolbar)
        XCTAssertEqual(effective(.newTab, imported), previous)

        let changed = try MobileBrowserShortcut.updating(
            imported, command: command, override: ShortcutOverride(binding: custom))
        XCTAssertEqual(effective(command, changed), custom)
        let disabled = try MobileBrowserShortcut.updating(
            changed, command: command, override: ShortcutOverride(binding: nil))
        XCTAssertNil(effective(command, disabled))
        XCTAssertEqual(effective(.newTab, disabled), previous)
        XCTAssertEqual(
            effective(command, try MobileBrowserShortcut.updating(disabled, command: command, override: nil)), toolbar)
    }

    func testSidebarMoveDefaultsLeavePreviouslyAssignedMobileChordsInPlace() throws {
        let up = binding("k", .optionShiftCommand)
        let down = binding("j", .optionShiftCommand)
        XCTAssertEqual(effective(.moveTabUp, nil), up)
        XCTAssertEqual(effective(.moveTabDown, nil), down)
        let prior = [
            "nextTab": ShortcutOverride(binding: up),
            "previousTab": ShortcutOverride(binding: down),
        ]
        XCTAssertEqual(effective(.nextTab, prior), up)
        XCTAssertEqual(effective(.previousTab, prior), down)
        XCTAssertNil(effective(.moveTabUp, prior))
        XCTAssertNil(effective(.moveTabDown, prior))
        let replacement = binding("e", .shiftCommand)
        let changed = try MobileBrowserShortcut.updating(
            prior, command: .moveTabUp, override: ShortcutOverride(binding: replacement))
        XCTAssertEqual(effective(.moveTabUp, changed), replacement)
        XCTAssertEqual(effective(.nextTab, changed), up)
    }

    func testRecentTabDefaultsDeferToNativeKeyboardAndKeepExistingOwners() {
        let forward = binding("u", .shiftCommand)
        let backward = binding("u", .optionShiftCommand)
        XCTAssertEqual(effective(.recentTab, nil), forward)
        XCTAssertEqual(effective(.previousRecentTab, nil), backward)
        let imported = [
            "newTab": ShortcutOverride(binding: forward),
            "reopenTab": ShortcutOverride(binding: backward),
        ]
        let actions = MobileBrowserShortcut.resolve(imported)
        XCTAssertEqual(effective(.newTab, imported), forward)
        XCTAssertEqual(effective(.reopenTab, imported), backward)
        for command in [BrowserCommand.recentTab, .previousRecentTab] {
            let entry = actions.first { $0.command == command }
            XCTAssertEqual(entry?.bindings, [])
            XCTAssertEqual(entry?.defersToNativeKeyboard, true)
        }
    }

    func testDownloadsAndZoomDefaultsKeepOneActionAndAllEffectiveKeys() throws {
        let command = ShortcutBinding.command
        let defaults = MobileBrowserShortcut.resolve(nil)
        XCTAssertEqual(defaults.filter { $0.command == .zoomIn }.count, 1)
        let zoomIn = try XCTUnwrap(defaults.first { $0.command == .zoomIn })
        XCTAssertEqual(
            zoomIn.bindings, [ShortcutBinding("=", modifiers: command), ShortcutBinding("+", modifiers: command)])
        XCTAssertEqual(zoomIn.keys, "Command + Equals or Shift + Command + Equals")
        XCTAssertEqual(effective(.zoomOut, nil), ShortcutBinding("-", modifiers: command))
        XCTAssertEqual(effective(.resetZoom, nil), ShortcutBinding("0", modifiers: command))
        XCTAssertEqual(effective(.downloads, nil), binding("j", .shiftCommand))

        let replacement = binding("e", .shiftCommand)
        let changed = try MobileBrowserShortcut.updating(
            nil, command: .zoomIn, override: ShortcutOverride(binding: replacement))
        XCTAssertEqual(MobileBrowserShortcut.resolve(changed).first { $0.command == .zoomIn }?.bindings, [replacement])
        let disabled = try MobileBrowserShortcut.updating(
            changed, command: .zoomIn, override: ShortcutOverride(binding: nil))
        XCTAssertEqual(MobileBrowserShortcut.resolve(disabled).first { $0.command == .zoomIn }?.bindings, [])
        let restored = try MobileBrowserShortcut.updating(disabled, command: .zoomIn, override: nil)
        XCTAssertEqual(MobileBrowserShortcut.resolve(restored).first { $0.command == .zoomIn }, zoomIn)
        XCTAssertThrowsError(
            try MobileBrowserShortcut.updating(
                nil, command: .newTab, override: ShortcutOverride(binding: zoomIn.bindings[1]))
        ) {
            XCTAssertEqual($0 as? ShortcutError, .invalidBinding)
        }
        XCTAssertThrowsError(
            try MobileBrowserShortcut.updating(
                nil, command: .downloads, override: ShortcutOverride(binding: binding("t", .shiftCommand)))
        ) {
            XCTAssertEqual($0 as? ShortcutError, .conflict(.reopenTab))
        }
    }

    func testPinAndSplitBindingsUseMacDefaultsAndCanBeCustomized() throws {
        let pin = ShortcutBinding("d", modifiers: ShortcutBinding.command)
        let split = ShortcutBinding("=", modifiers: ShortcutBinding.control | ShortcutBinding.shift)
        XCTAssertEqual(effective(.pinTab, nil), pin)
        XCTAssertEqual(effective(.addSplit, nil), split)
        let unsplit = ShortcutBinding("-", modifiers: ShortcutBinding.control | ShortcutBinding.shift)
        XCTAssertEqual(effective(.closeSplit, nil), unsplit)
        XCTAssertTrue(MobileBrowserShortcut.canCustomize(.closeSplit))
        XCTAssertEqual(
            MobileBrowserShortcut.resolve(nil).first { $0.command == .closeSplit }?.keys, "Control + Shift + Minus")
        XCTAssertEqual(
            MobileBrowserShortcut.resolve(nil).first { $0.command == .addSplit }?.keys, "Control + Shift + Equals")

        let disabled = try MobileBrowserShortcut.updating(
            nil, command: .pinTab, override: ShortcutOverride(binding: nil))
        XCTAssertNil(effective(.pinTab, disabled))
        let replacement = binding("e", .shiftCommand)
        let changed = try MobileBrowserShortcut.updating(
            disabled, command: .addSplit, override: ShortcutOverride(binding: replacement))
        XCTAssertEqual(effective(.addSplit, changed), replacement)
        XCTAssertEqual(
            effective(.addSplit, try MobileBrowserShortcut.updating(changed, command: .addSplit, override: nil)), split)
    }

    func testSettingsChangesPreserveUnknownMobileEntriesAndRestoreTheMobileDefault() throws {
        let future = ShortcutOverride(binding: binding("b", .optionShiftCommand))
        let retained = ["futureCommand": future]
        let assigned = try MobileBrowserShortcut.updating(retained, command: .newTab, override: future)
        XCTAssertEqual(effective(.newTab, assigned), future.binding)
        XCTAssertEqual(assigned?["futureCommand"], future)

        let disabled = try MobileBrowserShortcut.updating(
            assigned, command: .newTab, override: ShortcutOverride(binding: nil))
        XCTAssertNil(effective(.newTab, disabled))
        XCTAssertTrue(MobileBrowserShortcut.resolve(disabled).contains { $0.command == .newTab })
        XCTAssertEqual(disabled?["futureCommand"], future)

        let restored = try MobileBrowserShortcut.updating(disabled, command: .newTab, override: nil)
        XCTAssertEqual(restored, retained)
        XCTAssertEqual(effective(.newTab, restored), ShortcutBinding("t", modifiers: ShortcutBinding.command))
    }

    func testConflictingAssignmentsAndResetsRefuseToReplaceAnotherShortcut() throws {
        let takeReopen = ShortcutOverride(binding: binding("t", .shiftCommand))
        XCTAssertThrowsError(try MobileBrowserShortcut.updating(nil, command: .newTab, override: takeReopen)) {
            XCTAssertEqual($0 as? ShortcutError, .conflict(.reopenTab))
        }
        let disabled = ["reopenTab": ShortcutOverride(binding: nil)]
        let reassigned = try MobileBrowserShortcut.updating(disabled, command: .newTab, override: takeReopen)
        XCTAssertThrowsError(try MobileBrowserShortcut.updating(reassigned, command: .reopenTab, override: nil)) {
            XCTAssertEqual($0 as? ShortcutError, .conflict(.newTab))
        }

        let duplicate = ShortcutOverride(binding: binding("e", .shiftCommand))
        let imported = ["newTab": duplicate, "reopenTab": duplicate, "futureCommand": duplicate]
        XCTAssertEqual(effective(.newTab, imported), duplicate.binding)
        XCTAssertNil(effective(.reopenTab, imported))
        let restored = try MobileBrowserShortcut.updating(imported, command: .reopenTab, override: nil)
        XCTAssertEqual(effective(.newTab, restored), duplicate.binding)
        XCTAssertEqual(effective(.reopenTab, restored), takeReopen.binding)
        XCTAssertEqual(restored?["futureCommand"], duplicate)
    }

    func testReservedAndUnsafeImportedBindingsDoNotOverrideNativeBehavior() throws {
        let nativeCopy = ShortcutOverride(binding: ShortcutBinding("c", modifiers: ShortcutBinding.command))
        let unsupported = ["newTab": nativeCopy, "find": ShortcutOverride(binding: nil)]
        XCTAssertEqual(effective(.newTab, unsupported), effective(.newTab, nil))
        XCTAssertEqual(effective(.find, unsupported), effective(.find, nil))
        XCTAssertThrowsError(try MobileBrowserShortcut.updating(nil, command: .newTab, override: nativeCopy)) {
            XCTAssertEqual($0 as? ShortcutError, .invalidBinding)
        }
        XCTAssertThrowsError(
            try MobileBrowserShortcut.updating(nil, command: .find, override: ShortcutOverride(binding: nil))
        ) {
            XCTAssertEqual($0 as? ShortcutError, .invalidBinding)
        }
        XCTAssertThrowsError(
            try MobileBrowserShortcut.updating(
                nil, command: .newTab, override: ShortcutOverride(binding: binding("z", .shiftCommand))
            )
        ) {
            XCTAssertEqual($0 as? ShortcutError, .invalidBinding)
        }
        XCTAssertFalse(MobileBrowserShortcut.Modifiers.shiftCommand.keys.contains("g"))
        for fixed in MobileBrowserShortcut.defaults where !MobileBrowserShortcut.canCustomize(fixed.command) {
            let stolen = ShortcutOverride(binding: try XCTUnwrap(fixed.binding))
            let imported = ["newTab": stolen, fixed.command.rawValue: ShortcutOverride(binding: nil)]
            XCTAssertEqual(effective(.newTab, imported), effective(.newTab, nil))
            XCTAssertEqual(effective(fixed.command, imported), fixed.binding)
            XCTAssertThrowsError(try MobileBrowserShortcut.updating(nil, command: .newTab, override: stolen)) {
                XCTAssertEqual($0 as? ShortcutError, .invalidBinding)
            }
        }
    }

    func testLegacyMacOverridesSurviveMobileEditResetLoadAndBackup() throws {
        var workspace = Workspace()
        let mac = [
            "newTab": ShortcutOverride(binding: binding("g", .shiftCommand)),
            "findPrevious": ShortcutOverride(binding: nil),
            "futureMacCommand": ShortcutOverride(binding: binding("e", .optionShiftCommand)),
        ]
        workspace.shortcutOverrides = mac
        let legacy = try WorkspaceSnapshot.encode(workspace, includeSessionHistory: true)
        var loaded = try WorkspaceSnapshot.decode(legacy).workspace
        XCTAssertEqual(loaded.shortcutOverrides, mac)
        XCTAssertNil(loaded.mobileShortcutOverrides)
        XCTAssertEqual(effective(.findPrevious, loaded.mobileShortcutOverrides), mac["newTab"]?.binding)
        XCTAssertEqual(effective(.newTab, loaded.mobileShortcutOverrides), effective(.newTab, nil))

        let changed = ShortcutOverride(binding: binding("e", .shiftCommand))
        loaded.mobileShortcutOverrides = try MobileBrowserShortcut.updating(
            loaded.mobileShortcutOverrides, command: .newTab, override: changed)
        let saved = try WorkspaceSnapshot.encode(loaded, includeSessionHistory: true)
        let reloaded = try WorkspaceSnapshot.decode(saved).workspace
        XCTAssertEqual(reloaded.shortcutOverrides, mac)
        XCTAssertEqual(effective(.newTab, reloaded.mobileShortcutOverrides), changed.binding)
        let backup = try WorkspaceSnapshot.encode(reloaded, includeSessionHistory: false)
        var imported = try WorkspaceRestorePolicy.decodeBackup(backup)
        XCTAssertEqual(imported.shortcutOverrides, mac)
        XCTAssertEqual(effective(.newTab, imported.mobileShortcutOverrides), changed.binding)
        imported.mobileShortcutOverrides = try MobileBrowserShortcut.updating(
            imported.mobileShortcutOverrides, command: .newTab, override: nil)
        XCTAssertNil(imported.mobileShortcutOverrides)
        XCTAssertEqual(imported.shortcutOverrides, mac)
    }

    func testMalformedPlatformOverridesDoNotAffectTheOtherPlatformOrWorkspace() throws {
        var workspace = Workspace()
        let assigned = ["newTab": ShortcutOverride(binding: binding("e", .shiftCommand))]
        workspace.shortcutOverrides = assigned
        workspace.mobileShortcutOverrides = assigned
        let encoded = try JSONEncoder().encode(workspace)
        let values = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        for key in ["shortcutOverrides", "mobileShortcutOverrides"] {
            var malformed = values
            malformed[key] = ["newTab": ["binding": ["key": "a", "modifiers": "invalid"]]]
            let decoded = try WorkspaceSnapshot.decode(JSONSerialization.data(withJSONObject: malformed)).workspace
            XCTAssertEqual(decoded.spaces, workspace.spaces)
            XCTAssertEqual(decoded.shortcutOverrides, key == "shortcutOverrides" ? nil : assigned)
            XCTAssertEqual(decoded.mobileShortcutOverrides, key == "mobileShortcutOverrides" ? nil : assigned)
        }
    }

    private func effective(_ command: BrowserCommand, _ overrides: [String: ShortcutOverride]?) -> ShortcutBinding? {
        MobileBrowserShortcut.resolve(overrides).first { $0.command == command }?.binding
    }

    private func binding(_ key: String, _ modifiers: MobileBrowserShortcut.Modifiers) -> ShortcutBinding {
        ShortcutBinding(key, modifiers: modifiers.flags)
    }
}
