import AppKit
import AvenBridge
import AvenKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class DeveloperCapture: ObservableObject {
    struct Result: Identifiable {
        let id = UUID()
        let image: NSImage
        let region: CGRect?
        let profile: UUID
        let host: String?
        var fullPagePNG: Data?
    }

    @Published var result: Result?
    @Published private(set) var pending = false
    private typealias Request = CaptureRequest<ObjectIdentifier>
    private var request: Request?
    private var fullPageProgress: Progress?

    func capturingFullPage(in tab: UUID) -> Bool {
        pending && fullPageProgress != nil && request?.source.tab == tab
    }

    func cancel() {
        request = nil
        fullPageProgress?.cancel()
        fullPageProgress = nil
        if pending { pending = false }
        if result != nil { result = nil }
    }

    private func source(in store: AvenStore) -> Request.Source? {
        guard let tab = store.selectedTab, let page = store.pageForDisplay(tab.id) else { return nil }
        return Request.Source(
            tab: tab.id, page: ObjectIdentifier(page), profile: store.selectedProfileID, url: page.committedURL,
            developerMode: store.developerMode, library: store.librarySection != nil,
            reader: store.readerArticle?.tabID == tab.id)
    }

    func matches(store: AvenStore) -> Bool {
        request?.matches(source(in: store)) == true
    }

    func selectRegion(store: AvenStore) {
        guard !pending, let source = source(in: store) else { return }
        let selecting = store.selectingScreenshotRegion && request?.matches(source) == true
        cancel()
        if !selecting { request = Request(source) }
        store.selectingScreenshotRegion = !selecting
    }

    func resultBinding(region: Bool, tab: UUID, fullPage: Bool = false) -> Binding<Result?> {
        let owner = request
        return Binding {
            guard self.request == owner, owner?.source.tab == tab, let result = self.result,
                (result.region != nil) == region, (result.fullPagePNG != nil) == fullPage
            else { return nil }
            return result
        } set: { value in
            if self.request == owner, owner?.source.tab == tab, let result = self.result,
                (result.region != nil) == region, (result.fullPagePNG != nil) == fullPage
            {
                self.result = value
            }
        }
    }

    func captureFullPage(page: AVPage, store: AvenStore) {
        guard !pending, !store.selectingScreenshotRegion, let source = source(in: store),
            source.page == ObjectIdentifier(page), let start = page.captureFullPage
        else { return }
        let ticket = Request(source)
        let progress = Progress(totalUnitCount: -1)
        request = ticket
        fullPageProgress = progress
        result = nil
        pending = true
        start(progress) { [weak self, weak store, weak page] png, error in
            Task { @MainActor in
                guard let self, self.pending, self.request == ticket else { return }
                self.fullPageProgress = nil
                self.pending = false
                guard let store, page != nil, self.matches(store: store) else { return }
                guard let png, let image = NSImage(data: png) else {
                    store.showToast(error ?? "Screenshot unavailable", symbol: "exclamationmark")
                    return
                }
                self.result = Result(
                    image: image, region: nil, profile: source.profile, host: source.url?.host, fullPagePNG: png)
            }
        }
    }

    func capture(page: AVPage, bounds: CGRect? = nil, store: AvenStore) {
        guard !pending, let source = source(in: store), source.page == ObjectIdentifier(page) else { return }
        if let bounds {
            guard CaptureGeometry.isUnitRect(bounds), request?.matches(source) != false else { return }
        }
        let ticket = Request(source)
        request = ticket
        pending = true
        result = nil
        store.selectingScreenshotRegion = false
        page.captureScreenshot(in: bounds ?? CGRect(x: 0, y: 0, width: 1, height: 1)) {
            [weak self, weak store, weak page] image in
            Task { @MainActor in
                guard let self, self.pending, self.request == ticket else { return }
                self.pending = false
                guard let store, page != nil, self.matches(store: store) else { return }
                if let image {
                    self.result = Result(image: image, region: bounds, profile: source.profile, host: source.url?.host)
                } else {
                    store.showToast("Screenshot unavailable", symbol: "exclamationmark")
                }
            }
        }
    }
}

struct DeveloperToolbar: View {
    @ObservedObject var store: AvenStore
    let tabID: UUID
    @ObservedObject var capture: DeveloperCapture
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var page: AVPage? {
        guard store.readerArticle?.tabID != tabID else { return nil }
        return store.pageForDisplay(tabID)
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 3) {
                address
                actions
            }
            VStack(spacing: 2) {
                address
                ScrollView(.horizontal) { actions }.scrollIndicators(.hidden)
            }
        }
        .font(.system(size: 13, weight: .medium))
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(.regularMaterial)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var address: some View {
        HStack(spacing: 3) {
            Image(avenSymbol: "chevron.left.forwardslash.chevron.right")
                .foregroundStyle(.secondary)
                .padding(.leading, 5)
                .help(store.shortcutHelp("Developer Mode", .developerMode))
                .accessibilityLabel("Developer Mode")
            Button {
                if store.selectedTab?.id != tabID { store.selectTab(tabID) }
                store.showCommandBar(editCurrent: true)
            } label: {
                Text(store.tabForDisplay(tabID)?.url.absoluteString ?? "")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                    .padding(.horizontal, 7)
            }
            .buttonStyle(AvenButtonStyle(layout: .row))
            .accessibilityLabel("Edit Address")
        }
    }

    private var actions: some View {
        HStack(spacing: 3) {
            button("link", BrowserCommand.copyURL.title(on: .macOS), needsPage: false) { store.copyLink(tabID) }
                .disabled(store.tab(tabID)?.canCopyPageLink != true || page?.accessLocked == true)
            Divider().frame(height: 15).padding(.horizontal, 2)
            button("camera", "Capture Visible Area") {
                if let page { capture.capture(page: page, store: store) }
            }
            .disabled(capture.pending || store.selectingScreenshotRegion)
            .avenPopover(item: capture.resultBinding(region: false, tab: tabID), edge: .bottom) { result in
                ScreenshotMenu(
                    result: result, store: store, screen: page?.nativeView.window?.screen,
                    retake: {
                        capture.result = nil
                        if let page { capture.capture(page: page, store: store) }
                    }, dismiss: capture.cancel)
            }
            if let page, page.captureFullPage != nil {
                if capture.capturingFullPage(in: tabID) {
                    Button(action: capture.cancel) {
                        ZStack {
                            if !reduceMotion {
                                ProgressView().controlSize(.small).accessibilityHidden(true)
                            }
                            Image(avenSymbol: "xmark", size: 9, weight: .bold)
                        }
                    }
                    .buttonStyle(AvenButtonStyle(layout: .icon(28)))
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel("Cancel Full Page Capture")
                    .accessibilityValue("Capturing full page")
                    .help("Cancel Full Page Capture (Esc)")
                } else {
                    button("doc.viewfinder", "Capture Full Page") {
                        capture.captureFullPage(page: page, store: store)
                    }
                    .disabled(capture.pending || store.selectingScreenshotRegion)
                    .avenPopover(item: capture.resultBinding(region: false, tab: tabID, fullPage: true)) { result in
                        ScreenshotMenu(
                            result: result, store: store, screen: page.nativeView.window?.screen,
                            retake: { capture.captureFullPage(page: page, store: store) }, dismiss: capture.cancel)
                    }
                }
            }
            button(
                "rectangle.dashed", "Capture a Region",
                selected: store.selectingScreenshotRegion && store.selectedTab?.id == tabID
            ) {
                capture.selectRegion(store: store)
            }
            .disabled(capture.pending)
            Divider().frame(height: 15).padding(.horizontal, 2)
            button("terminal", "Console") { open(.javaScriptConsole) }
            button("network", "Network Inspector") { open(.networkInspector) }
            button("scope", "Inspect Element") { open(.inspectElements) }
            button("speedometer", "Performance") { open(.performancePanel) }
            button("doc.text", "Sources") { open(.sourcesPanel) }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func open(_ action: AVPageAction) {
        store.selectingScreenshotRegion = false
        page?.perform(action)
    }

    private func button(
        _ symbol: String, _ title: String, selected: Bool = false, needsPage: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            if store.selectedTab?.id != tabID { store.selectTab(tabID) }
            action()
        } label: {
            Image(avenSymbol: symbol)
                .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
        }
        .buttonStyle(AvenButtonStyle(layout: .icon(28)))
        .help(title)
        .accessibilityLabel(title)
        .disabled(needsPage && page == nil)
    }

}

struct RegionCaptureMenu: View {
    let page: AVPage
    let tabID: UUID
    let store: AvenStore
    @ObservedObject var capture: DeveloperCapture

    var body: some View {
        GeometryReader { geometry in
            let viewport = captureViewport(page: page, size: geometry.size)
            let region = capture.result?.region.map { captureRect($0, in: viewport) } ?? .zero
            Color.clear
                .allowsHitTesting(false)
                .frame(width: max(1, region.width), height: max(1, region.height))
                .avenPopover(item: capture.resultBinding(region: true, tab: tabID), edge: .trailing) { result in
                    ScreenshotMenu(
                        result: result, store: store, screen: page.nativeView.window?.screen,
                        retake: {
                            capture.result = nil
                            store.selectingScreenshotRegion = true
                        }, dismiss: capture.cancel)
                }
                .position(x: region.midX, y: region.midY)
        }
    }
}

@MainActor
private func captureViewport(page: AVPage, size: CGSize) -> CGRect {
    page.screenshotViewport.intersection(CGRect(origin: .zero, size: size)).standardized
}

func captureRect(_ region: CGRect, in viewport: CGRect) -> CGRect {
    guard !viewport.isEmpty else { return .zero }
    return CGRect(
        x: viewport.minX + region.minX * viewport.width, y: viewport.minY + region.minY * viewport.height,
        width: region.width * viewport.width, height: region.height * viewport.height)
}

private struct CaptureShade: Shape {
    var opening: CGRect

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(.init(opening.minX, opening.minY), .init(opening.width, opening.height)) }
        set {
            opening = CGRect(
                x: newValue.first.first, y: newValue.first.second,
                width: newValue.second.first, height: newValue.second.second)
        }
    }

    func path(in rect: CGRect) -> Path {
        Path { path in
            path.addRect(rect)
            if !opening.isEmpty {
                path.addRect(opening)
            }
        }
    }
}

struct RegionCaptureOverlay: View {
    let page: AVPage
    var pick: ((CGPoint) -> Void)?
    var instruction: String?
    let capture: (CGRect) -> Void
    let cancel: () -> Void
    @State private var element: CGRect?
    @State private var selection: CGRect?
    @State private var latestPoint: CGPoint?
    @State private var requesting = false
    @State private var dragging = false
    @State private var active = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let viewport = captureViewport(page: page, size: geometry.size)
            if !viewport.isEmpty {
                selector(in: viewport.size)
                    .frame(width: viewport.width, height: viewport.height)
                    .position(x: viewport.midX, y: viewport.midY)
            }
        }
        .onAppear { active = true }
        .onDisappear {
            active = false
            NSCursor.arrow.set()
        }
    }

    private func selector(in size: CGSize) -> some View {
        let bounds = CGRect(origin: .zero, size: size)
        let rect = dragging ? selection : element
        let opening = rect.map { captureRect($0, in: bounds) }
        return ZStack(alignment: .topLeading) {
            CaptureShade(opening: opening ?? .zero)
                .fill(.black.opacity(0.32), style: FillStyle(eoFill: true))
            if let opening {
                Rectangle()
                    .strokeBorder(.white, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                    .shadow(color: .black.opacity(0.75), radius: 2)
                    .frame(width: opening.width, height: opening.height)
                    .position(x: opening.midX, y: opening.midY)
            }
        }
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            switch phase {
            case .active(let point):
                NSCursor.crosshair.set()
                guard !dragging else { return }
                latestPoint = CaptureGeometry.normalized(point, in: size)
                inspectLatestPoint()
            case .ended:
                latestPoint = nil
                element = nil
                NSCursor.arrow.set()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard
                        case .drag(let rect, _) = CaptureGeometry.gesture(
                            from: value.startLocation, to: value.location, in: size, dragging: dragging)
                    else { return }
                    dragging = true
                    latestPoint = nil
                    selection = pick == nil ? rect : nil
                }
                .onEnded { value in
                    let gesture = CaptureGeometry.gesture(
                        from: value.startLocation, to: value.location, in: size, dragging: dragging)
                    dragging = false
                    selection = nil
                    if let pick {
                        if case .click(let point) = gesture { pick(point) }
                        return
                    }
                    switch gesture {
                    case .drag(let rect, true):
                        capture(rect)
                    case .click(let point):
                        page.screenshotElement(at: point) { rect in
                            Task { @MainActor in
                                if active, let rect { capture(rect.rectValue) }
                            }
                        }
                    case .drag(_, false), nil:
                        return
                    }
                }
        )
        .overlay(alignment: .top) {
            HStack(spacing: 8) {
                Text(instruction ?? "Drag a rectangle or click an element")
                    .font(.system(size: 11, weight: .semibold))
                    .allowsHitTesting(false)
                Button(action: cancel) { Image(avenSymbol: "xmark", size: 9, weight: .bold) }
                    .buttonStyle(AvenButtonStyle(layout: .icon(22)))
                    .accessibilityLabel(pick == nil ? "Cancel Capture" : "Cancel selection")
                    .help(pick == nil ? "Cancel Capture (Esc)" : "Cancel selection (Esc)")
            }
            .padding(.leading, 9)
            .padding(.trailing, 3)
            .padding(.vertical, 3)
            .foregroundStyle(.white)
            .background(.black.opacity(0.8), in: Capsule())
            .padding(8)
        }
    }

    private func inspectLatestPoint() {
        guard active, !requesting, let point = latestPoint else { return }
        requesting = true
        page.screenshotElement(at: point) { rect in
            Task { @MainActor in
                requesting = false
                guard active, !dragging, let latestPoint else { return }
                guard latestPoint == point else { inspectLatestPoint(); return }
                let next = rect.flatMap { CaptureGeometry.isUnitRect($0.rectValue) ? $0.rectValue : nil }
                guard next != element else { return }
                if !reduceMotion, element != nil, next != nil {
                    withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.14)) { element = next }
                } else {
                    element = next
                }
            }
        }
    }

}

struct ScreenshotHueSlider: View {
    @Binding var hue: Double
    private let thumb: CGFloat = 16

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width - thumb)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: (0...6).map { Color(hue: Double($0) / 6, saturation: 0.75, brightness: 0.95) },
                            startPoint: .leading, endPoint: .trailing)
                    )
                    .frame(height: 6)
                    .padding(.horizontal, thumb / 2)
                Circle().fill(.white)
                    .overlay { Circle().strokeBorder(.black.opacity(0.3)) }
                    .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
                    .frame(width: thumb, height: thumb)
                    .offset(x: width * hue)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { hue = min(1, max(0, ($0.location.x - thumb / 2) / width)) }
            )
        }
        .frame(height: 26)
        .focusable()
        .onMoveCommand { direction in
            switch direction {
            case .left, .down: hue = max(0, hue - 1 / 24)
            case .right, .up: hue = min(1, hue + 1 / 24)
            @unknown default: break
            }
        }
        .accessibilityRepresentation { Slider(value: $hue) { Text("Backdrop Color") } }
    }
}

private struct ScreenshotMenu: View {
    let result: DeveloperCapture.Result
    let store: AvenStore
    let screen: NSScreen?
    let retake: () -> Void
    let dismiss: () -> Void
    @State private var hue = 0.69
    @State private var wallpaper: NSImage?
    @State private var usesWallpaper = false
    @State private var saving = false
    @State private var error: String?
    private var styled: Bool { result.region == nil && result.fullPagePNG == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(result.fullPagePNG != nil ? "Full Page Capture" : (styled ? "Page Screenshot" : "Region Capture"))
                .font(.system(size: 14, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            artwork(in: previewSize)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.12)) }
                .frame(maxWidth: .infinity)
                .accessibilityLabel("Screenshot Preview")
            if styled {
                HStack(spacing: 7) {
                    Image(avenSymbol: "paintpalette").foregroundStyle(.secondary)
                    ScreenshotHueSlider(hue: $hue)
                        .onChange(of: hue) {
                            usesWallpaper = false; wallpaper = nil; error = nil
                        }
                    Button {
                        error = nil
                        usesWallpaper.toggle()
                        wallpaper = nil
                    } label: {
                        if usesWallpaper && wallpaper == nil {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(avenSymbol: wallpaper == nil ? "photo" : "photo.fill")
                        }
                    }
                    .buttonStyle(AvenButtonStyle(layout: .icon(28)))
                    .accessibilityLabel("Desktop Wallpaper")
                    .help(usesWallpaper ? "Use Backdrop Color" : "Use Desktop Wallpaper")
                }
            }
            if let error {
                Text(error).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack(spacing: 4) {
                if !store.isPrivate {
                    Button("Add to Library") { addToLibrary() }
                        .buttonStyle(.borderedProminent)
                }
                Spacer(minLength: 0)
                Button("Copy") { copy() }.buttonStyle(AvenButtonStyle())
                Button("Save…") { save() }.buttonStyle(AvenButtonStyle())
                Button("Retake", action: retake).buttonStyle(AvenButtonStyle())
            }
            .disabled(saving)
        }
        .padding(14)
        .frame(width: 352)
        .task(id: usesWallpaper) {
            guard usesWallpaper else { return }
            let image = await ScreenshotWallpaper.load(for: screen)
            guard !Task.isCancelled, usesWallpaper else { return }
            wallpaper = image
            if image == nil {
                usesWallpaper = false
                error = "Aven couldn’t load the wallpaper for this display."
            }
        }
    }

    private var previewSize: CGSize {
        let aspect = result.image.size.width / max(1, result.image.size.height)
        let width = min(324, max(1, 210 * aspect))
        return CGSize(width: width, height: width / max(0.001, aspect))
    }

    private func artwork(in size: CGSize) -> some View {
        ZStack {
            if styled {
                if let wallpaper {
                    Image(nsImage: wallpaper).resizable().scaledToFill()
                        .frame(width: size.width, height: size.height)
                        .clipped()
                } else {
                    LinearGradient(
                        colors: [
                            Color(hue: hue, saturation: 0.44, brightness: 0.95),
                            Color(
                                hue: (hue + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.74, brightness: 0.74
                            ),
                        ], startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            }
            Image(nsImage: result.image).resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: styled ? size.width * 0.012 : 0))
                .shadow(
                    color: styled ? .black.opacity(0.30) : .clear, radius: size.width * 0.022,
                    y: size.width * 0.01
                )
                .padding(styled ? min(size.width, size.height) * 0.09 : 0)
        }
        .frame(width: size.width, height: size.height)
    }

    private func png() -> Data? {
        if let png = result.fullPagePNG { return png }
        let original = result.image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        let image = styled ? ImageRenderer(content: artwork(in: result.image.size)).cgImage : original
        return image.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    private func copy() {
        guard let data = png() else { error = "Couldn’t prepare the screenshot."; return }
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setData(data, forType: .png) else {
            error = "Couldn’t copy the screenshot."
            return
        }
        dismiss()
        store.showToast("Screenshot copied")
    }

    private func save() {
        guard let data = png() else { error = "Couldn’t prepare the screenshot."; return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Screenshot.png"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try data.write(to: url, options: .atomic)
                store.showToast("Screenshot saved")
            } catch {
                store.showToast("Couldn’t save the screenshot", symbol: "exclamationmark")
            }
        }
    }

    private func addToLibrary() {
        guard !store.isPrivate, let data = png() else {
            error = "Couldn’t prepare the screenshot."
            return
        }
        saving = true
        Task {
            defer { saving = false }
            let directory = store.workspaceURL.deletingLastPathComponent().appendingPathComponent("Screenshots")
            do {
                try await store.downloads.saveScreenshot(
                    data, profile: result.profile, host: result.host, directory: directory)
                dismiss()
                store.showToast("Screenshot added to Media")
            } catch {
                self.error = "Couldn’t add the screenshot to Media."
            }
        }
    }
}
