#if AVEN_FOLIO
    import SwiftUI
    #if AVEN_FOLIO_EIDOS
        import CAvenFolio

        private extension AvenFolioCrop {
            init(_ rect: CGRect) {
                self.init(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
            }

            var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
        }
    #endif

    extension FolioMedia {
        var cropRect: CGRect {
            get { CGRect(x: crop[0], y: crop[1], width: crop[2], height: crop[3]) }
            set { crop = [newValue.minX, newValue.minY, newValue.width, newValue.height] }
        }

        #if AVEN_FOLIO_EIDOS
            private mutating func transform(_ command: UInt8) {
                let current = AvenFolioImage(
                    crop: AvenFolioCrop(cropRect), width: UInt32(width), height: UInt32(height),
                    turns: UInt8(turns), flipped: flipped)
                let result = aven_folio_image_transform(current, command)
                cropRect = result.crop.rect
                width = Int(result.width)
                height = Int(result.height)
                turns = Int(result.turns)
                flipped = result.flipped
            }

            mutating func rotate(clockwise: Bool) { transform(clockwise ? 1 : 0) }
            mutating func mirror() { transform(2) }
        #else
            mutating func rotate(clockwise: Bool) {
                let r = cropRect
                cropRect = CGRect(
                    x: clockwise ? 1 - r.maxY : r.minY, y: clockwise ? r.minX : 1 - r.maxX, width: r.height,
                    height: r.width
                )
                crop[0] = max(0, crop[0])
                crop[1] = max(0, crop[1])
                turns = (turns + (clockwise != flipped ? 1 : 3)) % 4
                (width, height) = (height, width)
            }

            mutating func mirror() {
                crop[0] = max(0, 1 - cropRect.maxX)
                flipped.toggle()
            }

        #endif
        func aspect(_ image: CGImage) -> CGFloat {
            turns.isMultiple(of: 2)
                ? CGFloat(image.width) / CGFloat(image.height) : CGFloat(image.height) / CGFloat(image.width)
        }
    }

    struct FolioImageEditor: View {
        let session: FolioSession
        let id: UInt32
        @State var item: FolioMedia
        @State private var image: CGImage?
        @State private var failed = false
        #if AVEN_FOLIO_EIDOS
            @State private var valid = true
        #else
            @State private var locked = true
            @State private var width = ""
            @State private var height = ""
        #endif
        @Environment(\.dismiss) private var dismiss

        init(session: FolioSession, id: UInt32, item: FolioMedia, image: CGImage? = nil) {
            self.session = session
            self.id = id
            _item = State(initialValue: item)
            _image = State(initialValue: image)
            #if AVEN_FOLIO_EIDOS
                _valid = State(initialValue: (1...8192).contains(item.width) && (1...8192).contains(item.height))
            #else
                _width = State(initialValue: String(item.width))
                _height = State(initialValue: String(item.height))
            #endif
        }

        var body: some View {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text("Edit image").font(.headline)
                    Text(item.name).foregroundStyle(.primary.opacity(0.74)).lineLimit(1).truncationMode(.middle).help(
                        item.name)
                    Spacer()
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Done") {
                        session.applyMedia(item, id: id)
                        dismiss()
                    }.disabled(image == nil || !valid).keyboardShortcut(.defaultAction)
                }.padding(.horizontal, 18).frame(height: 54)
                Divider()
                HStack(spacing: 0) {
                    ZStack {
                        Color(white: 0.075)
                        if let image {
                            FolioCropView(image: image, item: $item).padding(28)
                        } else if failed {
                            Text("Can’t open this image. Try adding the file again.").foregroundStyle(.white)
                        } else {
                            ProgressView().controlSize(.small).colorScheme(.dark)
                        }
                    }
                    if let image { inspector(image) }
                }
            }
            .frame(width: 760, height: 490)
            .background(Color(nsColor: .windowBackgroundColor))
            .task {
                guard image == nil else { return }
                guard let file = item.file(in: session.mediaDirectory) else { failed = true; return }
                image = await Task.detached { FolioMedia.readImage(file) }.value
                failed = image == nil
            }
            #if !AVEN_FOLIO_EIDOS
                .onChange(of: item.crop) { if locked { fitHeight() } }
            #endif
        }

        #if AVEN_FOLIO_EIDOS
            private func inspector(_ image: CGImage) -> some View {
                let snapshot: [Double] =
                    [Double(image.width), Double(image.height)] + item.crop
                    + [Double(item.width), Double(item.height), Double(item.turns), item.flipped ? 1 : 0]
                return EidosFolioSurface(
                    create: { aven_folio_image_create() },
                    snapshot: snapshot.withUnsafeBytes { Data($0) }, onIntent: updateDraft
                )
                .frame(width: 182, height: 398).padding(.horizontal, 18)
            }

            private func updateDraft(_ bytes: Data) {
                guard bytes.count == 44 else { return }
                valid = bytes[0] == 1
                item.turns = Int(bytes[2])
                item.flipped = bytes[3] == 1
                bytes.withUnsafeBytes { buffer in
                    item.width = Int(buffer.loadUnaligned(fromByteOffset: 4, as: UInt32.self))
                    item.height = Int(buffer.loadUnaligned(fromByteOffset: 8, as: UInt32.self))
                    // Dimension echoes must not overwrite a newer pointer drag.
                    if bytes[1] == 1 {
                        item.crop = (0..<4).map { buffer.loadUnaligned(fromByteOffset: 12 + $0 * 8, as: Double.self) }
                    }
                }
            }

            static func preset(_ target: CGFloat, imageAspect: CGFloat) -> CGRect {
                aven_folio_crop_preset(target, imageAspect).rect
            }
        #else
            private func inspector(_ image: CGImage) -> some View {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Crop").font(.headline)
                    Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                        GridRow {
                            cropButton("Full", item.aspect(image), image)
                            cropButton("1:1", 1, image)
                            cropButton("4:3", 4 / 3, image)
                        }
                        GridRow {
                            cropButton("16:9", 16 / 9, image)
                            cropButton("4:5", 4 / 5, image)
                            cropButton("9:16", 9 / 16, image)
                        }
                    }
                    HStack(spacing: 6) {
                        turnButton(false)
                        turnButton(true)
                        Button {
                            item.mirror()
                        } label: {
                            Text("Flip").frame(width: 32)
                        }
                        .help("Flip horizontally").accessibilityLabel("Flip horizontally")
                    }
                    Divider().padding(.vertical, 4)
                    Text("Size on canvas").font(.headline)
                    HStack(spacing: 10) {
                        dimension("Width", text: $width)
                        dimension("Height", text: $height)
                    }
                    Toggle("Keep proportions", isOn: $locked).toggleStyle(.checkbox)
                        .onChange(of: locked) { if locked { fitHeight() } }
                    if !valid {
                        Text("Enter a whole number from 1 to 8,192.").foregroundStyle(.red).font(.callout)
                    }
                    Spacer(minLength: 0)
                    Button("Reset all edits") {
                        item.turns = 0
                        item.flipped = false
                        item.crop = [0, 0, 1, 1]
                        (item.width, item.height) = FolioMedia.fit(width: image.width, height: image.height)
                        locked = true
                        sync()
                    }.frame(maxWidth: .infinity)
                }
                .padding(18).frame(width: 218)
            }

            private func turnButton(_ clockwise: Bool) -> some View {
                let title = clockwise ? "Rotate right" : "Rotate left"
                return Button {
                    rotate(clockwise)
                } label: {
                    Image(avenSymbol: clockwise ? "arrow.clockwise" : "arrow.counterclockwise").frame(width: 32)
                }.help(title).accessibilityLabel(title)
            }

            private func cropButton(_ title: String, _ aspect: CGFloat, _ image: CGImage) -> some View {
                let frame = Self.preset(aspect, imageAspect: item.aspect(image))
                let full = title == "Full"
                let selected =
                    full
                    ? item.cropRect == frame
                    : item.cropRect != CGRect(x: 0, y: 0, width: 1, height: 1) && abs(ratio - aspect) < 0.00001
                return Button {
                    item.cropRect = frame
                } label: {
                    VStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2)
                            .strokeBorder(lineWidth: 1.5)
                            .frame(width: max(5, min(24, 18 * aspect)), height: max(5, min(18, 24 / aspect)))
                            .frame(height: 18)
                        Text(title).font(.system(size: 11, weight: .medium)).monospacedDigit()
                    }
                    .frame(width: 56, height: 52)
                    .background(.primary.opacity(selected ? 0.13 : 0.045), in: RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        if selected {
                            RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.55), lineWidth: 1.5)
                        }
                    }
                }
                .buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityLabel(full ? "Show full image" : "Crop to " + title)
                .help(full ? "Show full image" : "Center a " + title + " crop")
            }

            private var valid: Bool { Int(width) == item.width && Int(height) == item.height }
            private var ratio: CGFloat {
                guard let image else { return 1 }
                return item.aspect(image) * item.cropRect.width / item.cropRect.height
            }
            private func bounded(_ n: CGFloat) -> Int { min(8192, max(1, Int(n.rounded()))) }
            private func fitHeight() {
                item.height = bounded(CGFloat(item.width) / ratio)
                if item.height == 8192 { item.width = bounded(8192 * ratio) }
                sync()
            }
            private func sync() { width = String(item.width); height = String(item.height) }
            private func rotate(_ clockwise: Bool) { item.rotate(clockwise: clockwise); sync() }
            static func preset(_ target: CGFloat, imageAspect: CGFloat) -> CGRect {
                let normalized = target / imageAspect
                let w = min(1, normalized), h = min(1, 1 / normalized)
                return CGRect(x: (1 - w) / 2, y: (1 - h) / 2, width: w, height: h)
            }
            private func dimension(_ label: String, text: Binding<String>) -> some View {
                VStack(alignment: .leading, spacing: 5) {
                    Text(label).font(.callout).foregroundStyle(.primary.opacity(0.76))
                    TextField(
                        label,
                        text: Binding(
                            get: { text.wrappedValue },
                            set: { raw in
                                text.wrappedValue = raw
                                guard let n = Int(raw), (1...8192).contains(n) else { return }
                                if label == "Width" {
                                    item.width = n
                                    if locked { fitHeight() }
                                } else {
                                    item.height = n
                                    if locked {
                                        item.width = bounded(CGFloat(n) * ratio)
                                        if item.width == 8192 { item.height = bounded(8192 / ratio) }
                                        sync()
                                    }
                                }
                            })
                    ).monospacedDigit().textFieldStyle(.roundedBorder).controlSize(.large)
                        .accessibilityLabel(label == "Width" ? "Canvas width" : "Canvas height")
                }
            }
        #endif
    }

    struct FolioCropView: View {
        let image: CGImage
        @Binding var item: FolioMedia
        @State private var start: CGRect?
        static func adjusted(_ base: CGRect, handle: Int, delta: CGSize) -> CGRect {
            #if AVEN_FOLIO_EIDOS
                aven_folio_crop_drag(AvenFolioCrop(base), UInt8(clamping: handle), delta.width, delta.height).rect
            #else
                let dx = delta.width, dy = delta.height
                if handle == 4 {
                    return CGRect(
                        x: max(0, min(1 - base.width, base.minX + dx)), y: max(0, min(1 - base.height, base.minY + dy)),
                        width: base.width, height: base.height)
                }
                let minW = min(0.03, base.width), minH = min(0.03, base.height)
                let x = handle % 3 == 0 ? max(0, min(base.maxX - minW, base.minX + dx)) : base.minX
                let y = handle / 3 == 0 ? max(0, min(base.maxY - minH, base.minY + dy)) : base.minY
                let right = handle % 3 == 2 ? min(1, max(x + minW, base.maxX + dx)) : base.maxX
                let bottom = handle / 3 == 2 ? min(1, max(y + minH, base.maxY + dy)) : base.maxY
                return CGRect(x: x, y: y, width: right - x, height: bottom - y)
            #endif
        }

        var body: some View {
            GeometryReader { area in
                let ratio = item.aspect(image)
                let w = min(area.size.width, area.size.height * ratio)
                let h = w / ratio
                let upright = item.turns.isMultiple(of: 2)
                let box = item.cropRect.applying(CGAffineTransform(scaleX: w, y: h))
                ZStack(alignment: .topLeading) {
                    Image(decorative: image, scale: 1).resizable()
                        .frame(width: upright ? w : h, height: upright ? h : w)
                        .rotationEffect(.degrees(Double(item.turns) * 90))
                        .scaleEffect(x: item.flipped ? -1 : 1, y: 1)
                        .position(x: w / 2, y: h / 2)
                    Canvas { context, _ in
                        var mask = Path(CGRect(x: 0, y: 0, width: w, height: h))
                        mask.addRect(box)
                        context.fill(mask, with: .color(.black.opacity(0.56)), style: FillStyle(eoFill: true))
                        context.stroke(Path(box), with: .color(.white), lineWidth: 1.5)
                        var grid = Path()
                        for v in [1.0 / 3, 2.0 / 3] {
                            let x = box.minX + v * box.width, y = box.minY + v * box.height
                            grid.move(to: CGPoint(x: x, y: box.minY)); grid.addLine(to: CGPoint(x: x, y: box.maxY))
                            grid.move(to: CGPoint(x: box.minX, y: y)); grid.addLine(to: CGPoint(x: box.maxX, y: y))
                        }
                        if start != nil {
                            context.stroke(grid, with: .color(.white.opacity(0.62)), lineWidth: 0.8)
                        }
                    }.allowsHitTesting(false)
                    Color.clear.frame(width: box.width, height: box.height).contentShape(Rectangle())
                        .gesture(drag(4, w, h)).position(x: box.midX, y: box.midY)
                    ForEach(0..<9) { index in
                        if index != 4 {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(.white)
                                .frame(
                                    width: index == 1 || index == 7 ? 20 : index == 3 || index == 5 ? 4 : 9,
                                    height: index == 3 || index == 5 ? 20 : index == 1 || index == 7 ? 4 : 9
                                )
                                .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
                                .frame(width: 22, height: 22).contentShape(Rectangle()).gesture(drag(index, w, h))
                                .position(
                                    x: box.minX + CGFloat(index % 3) * box.width / 2,
                                    y: box.minY + CGFloat(index / 3) * box.height / 2)
                        }
                    }
                }.frame(width: w, height: h).position(x: area.size.width / 2, y: area.size.height / 2)
            }.accessibilityLabel("Image crop frame").help("Drag an edge to crop, or drag inside the frame to move it.")
        }
        private func drag(_ handle: Int, _ w: CGFloat, _ h: CGFloat) -> some Gesture {
            DragGesture(minimumDistance: 0, coordinateSpace: .global).onChanged { input in
                let base = start ?? item.cropRect
                start = base
                item.cropRect = Self.adjusted(
                    base, handle: handle,
                    delta: CGSize(
                        width: input.translation.width / max(1, w), height: input.translation.height / max(1, h)))
            }.onEnded { _ in start = nil }
        }
    }
#endif
