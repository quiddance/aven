import AvenCore
import Foundation

public typealias DesktopHistoryQuery = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>) -> Void
public typealias DesktopHistoryVisit =
    @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<CChar>, Int64) -> Void

// The native adapter opens only a selected, closed local database. Neither
// callback needs a workspace or accesses any destination during review.
@c(aven_core_history_import_query)
public func desktopHistoryImportQuery(
    _ gecko: Int32, _ sink: UnsafeMutableRawPointer?, _ visit: DesktopHistoryQuery?
) -> Int32 {
    guard gecko == 0 || gecko == 1, let visit else { return 0 }
    BrowserHistoryImport.databaseQuery(gecko: gecko == 1, newestFirst: false).withCString { visit(sink, $0) }
    return 1
}

@c(aven_core_history_import_visit)
public func desktopHistoryImportVisit(
    _ gecko: Int32, _ url: UnsafePointer<CChar>?, _ title: UnsafePointer<CChar>?, _ micros: Int64,
    _ sink: UnsafeMutableRawPointer?, _ visit: DesktopHistoryVisit?
) -> Int32 {
    guard gecko == 0 || gecko == 1, let url, let title, let visit,
        let address = String(validatingCString: url), let name = String(validatingCString: title),
        let row = BrowserHistoryImport.Visit(
            address, title: name, microseconds: micros, chromiumDatabase: gecko == 0, now: Date())
    else { return 0 }
    row.url.withCString { url in
        row.title.withCString { title in visit(sink, url, title, row.unixMicroseconds) }
    }
    return 1
}
