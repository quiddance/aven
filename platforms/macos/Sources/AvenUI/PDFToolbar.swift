import AvenBridge
import SwiftUI

/// The renderer owns the viewport. Keep only an in-progress page edit in the toolbar.
struct PDFToolbar: View {
    let controller: AVPDFController
    var downloaded = false
    @State private var editing: String?
    @FocusState private var pageFocused: Bool
    @State private var viewport = Viewport()

    private struct Viewport {
        var page = 0
        var count = 0
        var zoom = 0
        var sidebar = false
        var name = ""
    }

    var body: some View {
        VStack(spacing: 0) {
            if viewport.count > 0 {
                GeometryReader { geometry in
                    let width = geometry.size.width
                    HStack(spacing: 4) {
                        if width >= 660 {
                            HStack(spacing: 4) {
                                control(
                                    "sidebar.left", viewport.sidebar ? "Hide Thumbnails" : "Show Thumbnails", "sidebar"
                                )
                                .background(
                                    .primary.opacity(viewport.sidebar ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 8)
                                )
                                Text(viewport.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                                    .help(viewport.name)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            Spacer(minLength: 0)
                        }
                        ViewThatFits(in: .horizontal) {
                            navigation(compact: false)
                            navigation(compact: true)
                            navigation(compact: true, menuZoom: true)
                            ScrollView(.horizontal, showsIndicators: false) {
                                navigation(compact: true, menuZoom: true)
                            }
                        }
                        .layoutPriority(1)
                        if width < 660 { Spacer(minLength: 0) }
                        HStack(spacing: 4) {
                            if width >= 660 {
                                control("arrow.counterclockwise", "Rotate Left", "rotate")
                                control("printer", "Print", "print")
                                separator
                            } else {
                                overflow(showSidebar: width > 500)
                            }
                            fileAction(showLabel: width >= 800)
                        }
                        .fixedSize()
                        .frame(maxWidth: width >= 660 ? .infinity : nil, alignment: .trailing)
                    }
                    .font(.system(size: 13))
                    .padding(.horizontal, 10)
                    .frame(height: 44)
                }
                .frame(height: 44)
                .background(.bar)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("PDF controls")
                Divider()
            }
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: .init("AvenPDFStateChanged"), object: controller)) { _ in
            refresh()
        }
    }

    private func refresh() {
        viewport = Viewport(
            page: controller.pageNumber, count: controller.pageCount, zoom: controller.zoomPercent,
            sidebar: controller.showsSidebar, name: controller.documentName)
        if viewport.count == 0 { editing = nil }
    }

    private var separator: some View { Divider().frame(height: 16).padding(.horizontal, 5) }

    private func fileAction(showLabel: Bool) -> some View {
        let label = downloaded ? "Reveal in Finder" : "Download"
        return Button {
            controller.send(downloaded ? "reveal" : "download", value: 0)
        } label: {
            HStack(spacing: 6) {
                Image(avenSymbol: downloaded ? "magnifyingglass" : "arrow.down.to.line")
                if showLabel { Text(label).fontWeight(.medium) }
            }
        }
        .buttonStyle(AvenButtonStyle(layout: showLabel ? .label : .icon(28)))
        .help(label).accessibilityLabel(label)
    }

    private func navigation(compact: Bool, menuZoom: Bool = false) -> some View {
        HStack(spacing: 3) {
            if !compact {
                control("chevron.up", "Previous Page", "page", viewport.page - 1).disabled(viewport.page <= 1)
            }
            TextField("Page", text: Binding(get: { editing ?? String(viewport.page) }, set: { editing = $0 }))
                .textFieldStyle(.plain).multilineTextAlignment(.center)
                .frame(width: max(32, CGFloat(String(viewport.count).count * 9 + 12)), height: 24)
                .background(.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 6))
                .focused($pageFocused)
                .onSubmit {
                    if let number = Int(editing ?? ""), number > 0, number <= viewport.count {
                        controller.send("page", value: number)
                    }
                    pageFocused = false
                    editing = nil
                }
                .onChange(of: pageFocused) { _, focused in if !focused { editing = nil } }
                .accessibilityLabel("Page number")
            Text("/ \(viewport.count)").foregroundStyle(.secondary).padding(.trailing, 3)
                .accessibilityLabel("of \(viewport.count) pages")
            if !compact {
                control("chevron.down", "Next Page", "page", viewport.page + 1).disabled(
                    viewport.page >= viewport.count)
            }
            separator
            if !menuZoom { control("minus", "Zoom Out", "out") }
            Menu {
                if menuZoom {
                    Button("Zoom In") { controller.send("in", value: 0) }
                    Button("Zoom Out") { controller.send("out", value: 0) }
                    Divider()
                }
                Button("Fit Page") { controller.send("fit", value: 0) }
                Button("Fit Width") { controller.send("width", value: 0) }
                Divider()
                ForEach([50, 75, 100, 125, 150, 200, 300, 400], id: \.self) { percent in
                    Button("\(percent)%") { controller.send("zoom", value: percent) }
                }
            } label: {
                Text("\(viewport.zoom)%").frame(minWidth: 48, minHeight: 28)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .modifier(SidebarHover()).help("Zoom and Fit").accessibilityLabel("Zoom, \(viewport.zoom) percent")
            if !menuZoom { control("plus", "Zoom In", "in") }
        }
        .monospacedDigit().fixedSize()
    }

    private func overflow(showSidebar: Bool) -> some View {
        Menu {
            if showSidebar {
                Button(viewport.sidebar ? "Hide Thumbnails" : "Show Thumbnails") {
                    controller.send("sidebar", value: 0)
                }
            }
            Button("Rotate Left") { controller.send("rotate", value: 0) }
            Button("Print") { controller.send("print", value: 0) }
        } label: {
            Image(avenSymbol: "ellipsis").frame(width: 28, height: 28)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .modifier(SidebarHover()).accessibilityLabel("More PDF Actions").help("More PDF Actions")
    }

    private func control(_ icon: String, _ label: String, _ command: String, _ value: Int = 0) -> some View {
        Button {
            controller.send(command, value: value)
        } label: {
            Image(avenSymbol: icon)
        }
        .buttonStyle(AvenButtonStyle(layout: .icon(28))).help(label).accessibilityLabel(label)
    }
}
