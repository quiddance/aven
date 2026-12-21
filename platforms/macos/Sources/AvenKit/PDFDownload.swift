import AvenBridge
import AvenCore
import Darwin
import Foundation

extension DownloadRecord {
    public var isPDF: Bool {
        let type = mime.prefix { $0 != ";" }.trimmingCharacters(in: .whitespaces).lowercased()
        return ["application/pdf", "application/x-pdf", "text/pdf"].contains(type)
            || URL(fileURLWithPath: path).pathExtension.lowercased() == "pdf"
    }

    /// Verify the opened descriptor, including after a rename between selection and open.
    /// The preview uses a bounded snapshot so a replacement cannot change a later page read.
    public func pdfPreviewData() async throws -> Data {
        guard isPDF, let url = previewURL else { throw CocoaError(.fileReadNoPermission) }
        let descriptor = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { throw CocoaError(.fileReadNoSuchFile) }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
            fileIdentity == "\(info.st_dev):\(info.st_ino)"
        else { throw CocoaError(.fileReadNoPermission) }
        guard info.st_size <= 256 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        var data = Data()
        while data.count < info.st_size {
            try Task.checkCancellation()
            let count = min(1024 * 1024, Int(info.st_size) - data.count)
            guard let chunk = try file.read(upToCount: count), !chunk.isEmpty else {
                throw CocoaError(.fileReadCorruptFile)
            }
            data.append(chunk)
        }
        guard data.prefix(1024).range(of: Data("%PDF-".utf8)) != nil else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return data
    }
}

extension AvenStore {
    func performPDFCommand(_ command: BrowserCommand) -> Bool {
        let pdf: AVPDFController?
        switch librarySection {
        case .downloads:
            guard downloads.selection?.isPDF == true else { return false }
            pdf = downloadPDFController
        case nil:
            pdf = selectedPage?.pdfController ?? nil
        default:
            return false
        }
        guard let pdf, pdf.pageCount > 0 else { return false }
        switch command {
        case .zoomIn: pdf.send("in", value: 0)
        case .zoomOut: pdf.send("out", value: 0)
        case .resetZoom: pdf.send("zoom", value: 100)
        case .printPage: pdf.send("print", value: 0)
        case .savePage:
            // A local preview never saves a second copy or the page behind Downloads.
            if librarySection == nil { pdf.send("download", value: 0) }
        default: return false
        }
        return true
    }
}
