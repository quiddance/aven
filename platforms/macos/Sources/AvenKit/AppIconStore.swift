import AvenCore
import Foundation

extension AvenStore {
    package var customIconURL: URL { workspaceURL.appendingPathExtension("icon.png") }

    /// Save before publishing to the running browser or the Dock.
    package func saveAppIcon(_ preset: AppIconPreset, custom: (design: AppIconDesign, png: Data)? = nil) throws {
        guard !isPrivate, profileStorageAvailable, !isShutDown else { throw CocoaError(.fileWriteNoPermission) }
        if engineOwner !== self { return try engineOwner.saveAppIcon(preset, custom: custom) }
        var updated = workspace
        guard
            updated.updateBrowserPreferences({
                $0.icon = preset.rawValue
                $0.customIcon = custom?.design
            }) != nil
        else { throw CocoaError(.fileWriteInvalidFileName) }

        if let custom {
            let previous: Data?
            do {
                let info = try customIconURL.resourceValues(forKeys: [
                    .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
                ])
                guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize,
                    size <= 8 * 1024 * 1024
                else { throw CocoaError(.fileWriteNoPermission) }
                previous = try Data(contentsOf: customIconURL)
            } catch CocoaError.fileReadNoSuchFile {
                previous = nil
            }
            try custom.png.write(to: customIconURL, options: .atomic)
            do {
                try updated.save(to: workspaceURL)
            } catch {
                if let previous {
                    try previous.write(to: customIconURL, options: .atomic)
                } else {
                    try FileManager.default.removeItem(at: customIconURL)
                }
                throw error
            }
        } else {
            try updated.save(to: workspaceURL)
        }
        workspace = updated
    }
}
