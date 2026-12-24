import AvenCore
import Foundation

/// -1 means unavailable, 0 hidden, 1 visible. A missing override follows the URL.
@c(aven_core_developer_mode)
public func desktopDeveloperMode(_ address: UnsafePointer<CChar>?, _ setting: Int32) -> Int32 {
    guard (-1...1).contains(setting), let address, let text = String(validatingCString: address),
        let url = URL(string: text, encodingInvalidCharacters: false), isDesktopPage(url)
    else { return -1 }
    return DeveloperMode.enabled(for: url, override: setting < 0 ? nil : setting != 0) ? 1 : 0
}
