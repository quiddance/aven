import AvenCore
import Foundation

public typealias DesktopGeckoBookmarkAdd =
    @convention(c) (
        UnsafeMutableRawPointer?, Int64, Int64, UnsafePointer<CChar>?, UnsafePointer<CChar>?, UnsafePointer<CChar>?
    ) -> Int32
public typealias DesktopGeckoBookmarkRead =
    @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafeMutableRawPointer?, DesktopGeckoBookmarkAdd)
    -> Int32

private struct GeckoBookmarkStream {
    var reader = GeckoBookmarkReader()
    var status: Int32 = 1

    mutating func append(
        _ id: Int64, _ parent: Int64, _ guid: UnsafePointer<CChar>?, _ title: UnsafePointer<CChar>?,
        _ url: UnsafePointer<CChar>?
    ) -> Int32 {
        guard status == 1 else { return status }
        func text(_ pointer: UnsafePointer<CChar>?) throws -> String? {
            guard let pointer else { return nil }
            guard let value = String(validatingCString: pointer) else { throw WorkspaceMigrationError.invalidBookmarks }
            return value
        }
        do {
            try reader.append(id: id, parent: parent, guid: text(guid), title: text(title) ?? "", url: text(url))
        } catch WorkspaceMigrationError.oversizedFile {
            status = -2
        } catch {
            status = -1
        }
        return status
    }
}

@c(aven_core_gecko_bookmark_import)
public func desktopGeckoBookmarkImport(
    _ source: UnsafeMutableRawPointer?, _ read: DesktopGeckoBookmarkRead?, _ status: UnsafeMutablePointer<Int32>?
) -> UnsafeMutableRawPointer? {
    guard let status else { return nil }
    status.pointee = -1
    guard let read else { return nil }
    var stream = GeckoBookmarkStream()
    let result = withUnsafeMutablePointer(to: &stream) { rows in
        GeckoBookmarkReader.query.withCString { sql in
            read(source, sql, rows) { sink, id, parent, guid, title, url in
                guard let sink else { return -1 }
                return sink.assumingMemoryBound(to: GeckoBookmarkStream.self).pointee.append(
                    id, parent, guid, title, url)
            }
        }
    }
    guard result == 1, stream.status == 1 else {
        if result == -3 { status.pointee = -3 } else if result == -2 || stream.status == -2 { status.pointee = -2 }
        return nil
    }
    do {
        let bookmarks = try stream.reader.bookmarks()
        status.pointee = 1
        return Unmanaged.passRetained(DesktopBookmarkImport(bookmarks)).toOpaque()
    } catch WorkspaceMigrationError.oversizedFile {
        status.pointee = -2
    } catch {
        status.pointee = -1
    }
    return nil
}
