import AvenCore
import Foundation

private final class DesktopCapture {
    let request: CaptureRequest<UInt64>

    init(_ source: CaptureRequest<UInt64>.Source) {
        request = CaptureRequest(source)
    }

    static func source(
        _ tab: UnsafePointer<CChar>?, _ page: UInt64, _ profile: UnsafePointer<CChar>?, _ url: UnsafePointer<CChar>?,
        _ developer: Int32, _ library: Int32, _ reader: Int32
    ) -> CaptureRequest<UInt64>.Source? {
        guard let tab = tab.flatMap(String.init(validatingCString:)).flatMap(UUID.init(uuidString:)),
            page != 0, let profile = profile.flatMap(String.init(validatingCString:)).flatMap(UUID.init(uuidString:)),
            let url, let text = String(validatingCString: url),
            let address = URL(string: text, encodingInvalidCharacters: false), isDesktopPage(address)
        else { return nil }
        return .init(
            tab: tab, page: page, profile: profile, url: address,
            developerMode: developer == 1, library: library != 0, reader: reader != 0)
    }
}

@c(aven_core_capture_create)
public func desktopCaptureCreate(
    _ tab: UnsafePointer<CChar>?, _ page: UInt64, _ profile: UnsafePointer<CChar>?, _ url: UnsafePointer<CChar>?,
    _ developer: Int32, _ library: Int32, _ reader: Int32
) -> UnsafeMutableRawPointer? {
    guard let source = DesktopCapture.source(tab, page, profile, url, developer, library, reader) else { return nil }
    return Unmanaged.passRetained(DesktopCapture(source)).toOpaque()
}

@c(aven_core_capture_matches)
public func desktopCaptureMatches(
    _ ticket: UnsafeRawPointer?, _ tab: UnsafePointer<CChar>?, _ page: UInt64, _ profile: UnsafePointer<CChar>?,
    _ url: UnsafePointer<CChar>?, _ developer: Int32, _ library: Int32, _ reader: Int32
) -> Int32 {
    guard let ticket else { return 0 }
    let capture = Unmanaged<DesktopCapture>.fromOpaque(ticket).takeUnretainedValue()
    let source = DesktopCapture.source(tab, page, profile, url, developer, library, reader)
    return capture.request.matches(source) ? 1 : 0
}

@c(aven_core_capture_destroy)
public func desktopCaptureDestroy(_ ticket: UnsafeMutableRawPointer?) {
    if let ticket { Unmanaged<DesktopCapture>.fromOpaque(ticket).release() }
}

@c(aven_core_capture_valid_point)
public func desktopCaptureValidPoint(_ x: Double, _ y: Double) -> Int32 {
    CaptureGeometry.isUnitPoint(CGPoint(x: x, y: y)) ? 1 : 0
}

@c(aven_core_capture_valid_rect)
public func desktopCaptureValidRect(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> Int32 {
    CaptureGeometry.isUnitRect(CGRect(x: x, y: y, width: width, height: height)) ? 1 : 0
}

@c(aven_core_capture_point)
public func desktopCapturePoint(
    _ width: Double, _ height: Double, _ x: Double, _ y: Double,
    _ unitX: UnsafeMutablePointer<Double>?, _ unitY: UnsafeMutablePointer<Double>?
) -> Int32 {
    guard let unitX, let unitY,
        let point = CaptureGeometry.normalized(CGPoint(x: x, y: y), in: CGSize(width: width, height: height))
    else { return 0 }
    unitX.pointee = point.x
    unitY.pointee = point.y
    return 1
}

@c(aven_core_capture_drag)
public func desktopCaptureDrag(
    _ width: Double, _ height: Double, _ startX: Double, _ startY: Double, _ endX: Double, _ endY: Double,
    _ dragging: Int32, _ unitX: UnsafeMutablePointer<Double>?, _ unitY: UnsafeMutablePointer<Double>?,
    _ unitWidth: UnsafeMutablePointer<Double>?, _ unitHeight: UnsafeMutablePointer<Double>?
) -> Int32 {
    guard let unitX, let unitY, let unitWidth, let unitHeight, (0...1).contains(dragging),
        let gesture = CaptureGeometry.gesture(
            from: CGPoint(x: startX, y: startY), to: CGPoint(x: endX, y: endY),
            in: CGSize(width: width, height: height), dragging: dragging == 1)
    else { return -1 }
    guard case .drag(let rect, let canCapture) = gesture else { return 0 }
    unitX.pointee = rect.origin.x
    unitY.pointee = rect.origin.y
    unitWidth.pointee = rect.size.width
    unitHeight.pointee = rect.size.height
    return canCapture ? 2 : 1
}
