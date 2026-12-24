import AvenCore
import Foundation

public typealias DesktopFaviconRow =
    @convention(c) (UnsafeMutableRawPointer?, Int64, UnsafePointer<UInt8>, Int32) -> Void
public typealias DesktopFaviconQuery =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<CChar>?, UnsafeMutableRawPointer?,
        DesktopFaviconRow
    ) -> Int32
public typealias DesktopFaviconPNG =
    @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<UInt8>, Int32, UnsafeMutablePointer<UInt8>, Int32) -> Int32
public typealias DesktopFaviconReceive =
    @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<UInt8>, Int32) -> Int32

@c(aven_core_read_browser_favicons)
public func desktopReadBrowserFavicons(
    _ gecko: Int32, _ urls: UnsafePointer<UnsafePointer<CChar>?>?, _ count: Int32,
    _ context: UnsafeMutableRawPointer?, _ query: DesktopFaviconQuery?, _ normalize: DesktopFaviconPNG?,
    _ receive: DesktopFaviconReceive?
) -> Int32 {
    typealias Plan = BrowserFaviconDatabaseImport
    guard gecko == 0 || gecko == 1, let urls, count > 0, count <= Plan.maximumURLs,
        let query, let normalize, let receive
    else { return 0 }
    var requested = Set<URL>()
    for index in 0..<Int(count) {
        guard let value = urls[index], let address = String(validatingCString: value), address.utf8.count <= 8192,
            let url = URL(string: address), url.absoluteString == address
        else { continue }
        requested.insert(url)
    }
    guard var plan = Plan(format: gecko == 1 ? .gecko : .chromium, urls: requested) else { return 1 }
    if gecko == 1 {
        let status = withUnsafeMutablePointer(to: &plan) { target in
            Plan.geckoPages.withCString { sql in
                query(context, sql, nil, target) { sink, id, data, size in
                    guard let sink, (1...8192).contains(size),
                        let url = String(bytes: UnsafeBufferPointer(start: data, count: Int(size)), encoding: .utf8)
                    else { return }
                    sink.assumingMemoryBound(to: Plan.self).pointee.addPage(id: id, address: url)
                }
            }
        }
        guard status == 1 else { return 0 }
    }
    func candidates(_ sql: String, _ key: String) throws -> [Data] {
        var rows = [Data]()
        let status = withUnsafeMutablePointer(to: &rows) { target in
            sql.withCString { statement in
                key.withCString { value in
                    query(context, statement, value, target) { sink, _, data, size in
                        guard let sink, size > 0, size <= Plan.maximumBlob else { return }
                        let output = sink.assumingMemoryBound(to: [Data].self)
                        if output.pointee.count < 8 { output.pointee.append(Data(bytes: data, count: Int(size))) }
                    }
                }
            }
        }
        guard status == 1 else { throw ProfileDataImportError.invalidFile }
        return rows
    }
    var buffer = [UInt8](repeating: 0, count: Plan.maximumBlob)
    func png(_ raw: Data) -> Data? {
        let size = raw.withUnsafeBytes { data -> Int32 in
            guard let bytes = data.baseAddress else { return 0 }
            return normalize(
                context, bytes.assumingMemoryBound(to: UInt8.self), Int32(raw.count), &buffer, Int32(Plan.maximumBlob))
        }
        guard size > 0, size <= Plan.maximumBlob else { return nil }
        return Data(buffer.prefix(Int(size)))
    }
    guard let images = try? plan.read(byteLimit: Plan.maximumBytes, candidates: candidates, png: png)
    else { return 0 }
    for (url, image) in images.sorted(by: { $0.key.absoluteString < $1.key.absoluteString }) {
        let status = url.absoluteString.withCString { address in
            image.withUnsafeBytes { data -> Int32 in
                guard let bytes = data.baseAddress else { return 0 }
                return receive(context, address, bytes.assumingMemoryBound(to: UInt8.self), Int32(image.count))
            }
        }
        guard status == 1 else { return 0 }
    }
    return 1
}
