#if AVEN_FOLIO
    import CAvenFolio
    import SwiftUI

    struct FolioConnection: Decodable, Equatable {
        let style: FolioLineStyle
        let bends: [[Double]]
        let corners: [[Double]]?
        let slots: [Int]
        let position: Double
    }

    struct FolioLineStyle: Codable, Equatable {
        enum Pattern: String, CaseIterable, Codable { case solid, dashed, dotted }
        enum End: String, CaseIterable, Codable { case none, arrow, dot, diamond, bar }
        var smooth: Bool
        var color: Int
        var opacity: Int
        var width: Int
        var pattern: Pattern
        var start: End
        var end: End
        var label: String
        var follow: Bool

        var paint: FolioPaint { FolioPaint(rgb: color, opacity: opacity) }
    }

    extension FolioSession {
        func adjustConnectionWidth(_ change: FolioAdjustment, id: UInt32) {
            guard var style = status.link?.style else { return }
            guard let width = change.value else {
                setConnection(nil, id: id, preview: true)
                return
            }
            style.width = width
            setConnection(style, id: id, preview: change.isPreview)
        }

        func setConnection(_ style: FolioLineStyle?, id: UInt32, preview: Bool = false) {
            guard status.selection == id, status.link != nil else { return }
            let text = style.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) }
            send(preview ? FolioConnectionPreview : FolioConnectionStyle, at: CGPoint(x: 0, y: CGFloat(id)), text: text)
        }
    }

    private struct FolioRouteButtons: View {
        @Binding var smooth: Bool
        var body: some View {
            HStack(spacing: 2) {
                ForEach([false, true], id: \.self) { curve in
                    let title = curve ? "Bézier curve" : "Right angles"
                    Button {
                        smooth = curve
                    } label: {
                        Canvas { context, _ in
                            var path = Path()
                            path.move(to: CGPoint(x: 5, y: 20))
                            let end = CGPoint(x: 25, y: 8)
                            if curve {
                                path.addCurve(to: end, control1: CGPoint(x: 18, y: 20), control2: CGPoint(x: 12, y: 8))
                            } else {
                                path.addLine(to: CGPoint(x: 12, y: 20))
                                path.addQuadCurve(to: CGPoint(x: 15, y: 17), control: CGPoint(x: 15, y: 20))
                                path.addLine(to: CGPoint(x: 15, y: 11))
                                path.addQuadCurve(to: CGPoint(x: 18, y: 8), control: CGPoint(x: 15, y: 8))
                                path.addLine(to: end)
                            }
                            context.stroke(
                                path, with: .foreground,
                                style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                            for point in [CGPoint(x: 5, y: 20), end] {
                                context.fill(
                                    Path(ellipseIn: CGRect(x: point.x - 2, y: point.y - 2, width: 4, height: 4)),
                                    with: .foreground)
                            }
                        }.frame(width: 30, height: 28)
                            .background(
                                smooth == curve ? Color.primary.opacity(0.13) : .clear,
                                in: RoundedRectangle(cornerRadius: 7)
                            )
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).folioTooltip(title).accessibilityLabel(title)
                        .accessibilityAddTraits(smooth == curve ? .isSelected : [])
                }
            }
        }
    }

    struct FolioConnectionPrompt: View {
        @ObservedObject var session: FolioSession
        var body: some View {
            #if AVEN_FOLIO_EIDOS
                FolioEidosInspector(session: session, content: .prompt)
            #else
                HStack(spacing: 8) {
                    Text(session.status.selection == nil ? "Select the first object" : "Select the second object")
                        .font(.system(size: 12, weight: .medium)).padding(.leading, 6)
                    Divider().frame(height: 18)
                    FolioRouteButtons(
                        smooth: Binding(
                            get: { session.smoothConnections },
                            set: {
                                session.smoothConnections = $0
                                session.send(FolioArmConnection, scale: $0 ? 1 : 0)
                            }))
                    Button {
                        session.perform(.select)
                    } label: {
                        Image(avenSymbol: "xmark", size: 12).frame(width: 24, height: 26).contentShape(Rectangle())
                    }.buttonStyle(.plain).folioTooltip("Cancel connection", key: "Esc").accessibilityLabel(
                        "Cancel connection")
                }.modifier(FolioControlPlate())
            #endif
        }
    }

    struct FolioConnectionBar: View {
        @ObservedObject var session: FolioSession
        let id: UInt32
        let link: FolioConnection
        @State private var colorOpen = false
        @State private var endsOpen = false
        @State private var labelOpen = false
        @State private var colorPreview: FolioPaint?

        private func binding<T>(_ key: WritableKeyPath<FolioLineStyle, T>) -> Binding<T> {
            Binding(
                get: { link.style[keyPath: key] },
                set: { next in
                    guard var style = session.status.link?.style else { return }
                    style[keyPath: key] = next
                    session.setConnection(style, id: id)
                })
        }

        var body: some View {
            #if AVEN_FOLIO_EIDOS
                FolioEidosInspector(session: session, content: .connection(id, link))
            #else
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 7) {
                        pathControls
                        Divider().frame(height: 18)
                        strokeControls
                        Divider().frame(height: 18)
                        annotations
                    }.fixedSize()
                    VStack(spacing: 4) {
                        HStack(spacing: 8) {
                            pathControls
                            Divider().frame(height: 18)
                            annotations
                        }
                        HStack(spacing: 8) { strokeControls }
                    }.fixedSize()
                }.buttonStyle(.plain).font(.system(size: 12, weight: .medium))
                    .modifier(FolioControlPlate()).accessibilityElement(children: .contain).accessibilityLabel(
                        "Connection")
            #endif
        }

        @ViewBuilder private var pathControls: some View {
            FolioRouteButtons(smooth: binding(\.smooth))
            Menu {
                Button("Add bend") { session.send(FolioBend, scale: 1) }.disabled(link.bends.count >= 64)
                Button("Remove last bend") { session.send(FolioBend, scale: -1) }.disabled(link.bends.isEmpty)
                Button("Reset path") { session.send(FolioBend, scale: 0) }
                    .disabled(link.bends.isEmpty && link.corners == nil)
                Divider()
                if !link.style.smooth { Text("Drag a straight segment to move it.") }
                Text("Double-click the line to add a bend.")
                Text("Option-click a bend or square to remove it.")
            } label: {
                Text("Path")
            }.menuStyle(.borderlessButton).tint(Color.primary).fixedSize()
                .folioTooltip("Edit path", detail: "Drag a circle to reconnect. Double-click the line to add a bend.")
                .accessibilityHint("Drag a circle to reconnect. Double-click the line to add a bend.")
        }

        @ViewBuilder private var strokeControls: some View {
            color
            FolioMeasure(label: "Thickness", value: link.style.width, range: 1...32, unit: " pt") {
                session.adjustConnectionWidth($0, id: id)
            }
            Menu {
                Picker("Stroke", selection: binding(\.pattern)) {
                    ForEach(FolioLineStyle.Pattern.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }.pickerStyle(.inline)
            } label: {
                Text(link.style.pattern.rawValue.capitalized)
            }.menuStyle(.borderlessButton).tint(Color.primary).fixedSize()
                .accessibilityLabel("Stroke pattern").accessibilityValue(link.style.pattern.rawValue).folioTooltip(
                    "Stroke pattern")
        }

        @ViewBuilder private var annotations: some View {
            Button("Ends") { endsOpen.toggle() }.popover(isPresented: $endsOpen, arrowEdge: .bottom) {
                VStack(spacing: 12) {
                    endPicker("Start", binding(\.start))
                    endPicker("End", binding(\.end))
                }.padding(14).frame(width: 224)
            }
            Button(link.style.label.isEmpty ? "Label" : "Edit label") { labelOpen.toggle() }
                .padding(.horizontal, 4).frame(height: 28).popover(isPresented: $labelOpen, arrowEdge: .bottom) {
                    FolioConnectionLabel(session: session, id: id, style: link.style) { labelOpen = false }
                }
        }

        private func endPicker(_ title: String, _ selection: Binding<FolioLineStyle.End>) -> some View {
            Picker(title, selection: selection) {
                ForEach(FolioLineStyle.End.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }.pickerStyle(.menu)
        }

        private var color: some View {
            let paint = colorPreview ?? link.style.paint
            return Button {
                colorOpen.toggle()
            } label: {
                FolioSample(paint: paint).frame(width: 18, height: 18).padding(4).contentShape(Rectangle())
            }.folioTooltip("Stroke color and opacity").accessibilityLabel("Stroke color and opacity")
                .accessibilityValue("#\(paint.hex), \(paint.opacity)%")
                .popover(isPresented: $colorOpen, arrowEdge: .bottom) {
                    FolioColorPicker(channel: .stroke, initial: link.style.paint) { paint in
                        colorPreview = paint
                        apply(paint, preview: true)
                    } complete: { choice in
                        colorPreview = nil
                        if let choice {
                            apply(choice, preview: false)
                            FolioRecentColors.record(choice.rgb)
                        } else {
                            session.setConnection(nil, id: id, preview: true)
                        }
                        colorOpen = false
                    }
                }
        }

        private func apply(_ paint: FolioPaint, preview: Bool) {
            var style = link.style
            style.color = paint.rgb
            style.opacity = paint.opacity
            session.setConnection(style, id: id, preview: preview)
        }
    }

    struct FolioConnectionLabel: View {
        @ObservedObject var session: FolioSession
        let id: UInt32
        @State var style: FolioLineStyle
        let close: () -> Void
        @State private var finished = false
        @FocusState private var typing: Bool

        var body: some View {
            #if AVEN_FOLIO_EIDOS
                EidosFolioSurface(
                    create: { aven_folio_line_create(28) },
                    snapshot: Data([style.follow ? 1 : 0]) + Data(style.label.utf8),
                    onIntent: { data in
                        guard !finished, session.status.selection == id, data.count >= 2,
                            let text = String(data: data.dropFirst(2), encoding: .utf8)
                        else { return }
                        style.follow = data[1] == 1
                        style.label = data[0] == 3 ? "" : text
                        if data[0] == 0 {
                            session.setConnection(style, id: id, preview: true)
                        } else {
                            finish(data[0] == 2)
                        }
                    }
                )
                .frame(width: 284, height: 162)
                .onExitCommand { finish(true) }
                .onDisappear { if !finished { session.setConnection(nil, id: id, preview: true) } }
            #else
                VStack(alignment: .leading, spacing: 12) {
                    TextField("Connection label", text: $style.label).textFieldStyle(.roundedBorder)
                        .focused($typing).onSubmit { finish(false) }.accessibilityLabel("Connection label")
                    HStack(spacing: 2) {
                        ForEach([false, true], id: \.self) { follow in
                            Button {
                                style.follow = follow
                            } label: {
                                Text(follow ? "Follow path" : "Horizontal").font(.system(size: 12, weight: .medium))
                                    .frame(maxWidth: .infinity).frame(height: 26)
                                    .background(
                                        style.follow == follow ? Color.primary.opacity(0.12) : .clear,
                                        in: RoundedRectangle(cornerRadius: 6)
                                    )
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityAddTraits(style.follow == follow ? .isSelected : [])
                        }
                    }.padding(2).background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
                    Text("Drag the label along the line to move it.").font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("Remove") {
                            style.label = ""; finish(false)
                        }.disabled(style.label.isEmpty)
                        Spacer()
                        Button("Cancel") { finish(true) }
                        Button("Done") { finish(false) }.keyboardShortcut(.defaultAction)
                    }
                }.padding(14).frame(width: 268)
                    .onAppear { typing = true }
                    .onChange(of: style) {
                        guard !finished else { return }
                        let clean = String(
                            style.label.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.prefix(
                                160))
                        if style.label != clean { style.label = clean; return }
                        session.setConnection(style, id: id, preview: true)
                    }
                    .onExitCommand { finish(true) }
                    .onDisappear { if !finished { session.setConnection(nil, id: id, preview: true) } }
            #endif
        }

        private func finish(_ cancel: Bool) {
            guard !finished else { return }
            finished = true
            session.setConnection(cancel ? nil : style, id: id, preview: cancel)
            close()
        }
    }
#endif
