import Foundation

extension LocalBrowserImport.Source {
    var chromium: (directory: String, keychain: String)? {
        switch self {
        case .arc: ("Arc/User Data", "Arc Safe Storage")
        case .dia: ("Dia/User Data", "Dia Safe Storage")
        case .chrome: ("Google/Chrome", "Chrome Safe Storage")
        case .opera: ("com.operasoftware.Opera", "Opera Safe Storage")
        case .vivaldi: ("Vivaldi", "Vivaldi Safe Storage")
        case .brave: ("BraveSoftware/Brave-Browser", "Brave Safe Storage")
        default: nil
        }
    }
}
