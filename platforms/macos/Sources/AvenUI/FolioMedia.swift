#if AVEN_FOLIO
    import AppKit
    import AvenKit
    import AVFoundation
    import CAvenFolio
    import ImageIO
    import UniformTypeIdentifiers

    struct FolioMedia: Codable, Equatable, Sendable {
        enum Kind: String, Codable, Sendable {
            case image, video, audio, youtube, music, apple, spotify, page
            var title: String {
                switch self {
                case .page: "Link"
                case .image: "Image"
                case .video: "Video"
                case .audio: "Audio"
                case .youtube: "YouTube"
                case .music: "YouTube Music"
                case .apple: "Apple Music"
                case .spotify: "Spotify"
                }
            }
            var local: Bool { self == .image || self == .video || self == .audio || self == .page }
        }

        let kind: Kind
        let source: String
        var name: String
        var width: Int
        var height: Int
        var crop: [Double] = [0, 0, 1, 1]
        var turns = 0
        var flipped = false

        func samePlayer(as other: Self?) -> Bool {
            kind == other?.kind && source == other?.source
        }

        var displayName: String {
            if (kind == .youtube || kind == .music), name == "Video · " + String(source.suffix(11)) {
                return kind == .music ? "Track" : "Video"
            }
            return name
        }

        static func namedLink(_ input: String, title: String) -> FolioMedia? {
            guard var item = link(input) else { return nil }
            let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard value.utf8.count <= 1024 else { return nil }
            if !value.isEmpty { item.name = value }
            return item
        }

        var playCenter: CGPoint {
            let tall = height > 175
            return CGPoint(
                x: tall || width < 175 || height < 90 ? CGFloat(width) / 2 : 48, y: CGFloat(height) / 2 - (tall ? 8 : 0)
            )
        }

        static func link(_ input: String) -> FolioMedia? {
            let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
            guard value.utf8.count <= 4096, let parts = URLComponents(string: value),
                parts.scheme?.lowercased() == "https", let host = parts.host?.lowercased(),
                parts.port == nil, parts.user == nil, parts.password == nil
            else { return nil }
            let path = parts.path.split(separator: "/").map(String.init)
            func query(_ name: String) -> String? { parts.queryItems?.first { $0.name == name }?.value }
            func token(_ s: String) -> Bool {
                !s.isEmpty && s.utf8.count <= 128
                    && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
            }
            switch host {
            case "youtu.be", "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com":
                let kind: Kind = host == "music.youtube.com" ? .music : .youtube
                let id: String?
                if host == "youtu.be" {
                    id = path.first
                } else if path == ["watch"] {
                    id = query("v")
                } else if path.count == 2 && ["embed", "shorts", "live"].contains(path[0]) {
                    id = path[1]
                } else {
                    id = nil
                }
                let base = kind == .music ? "https://music.youtube.com" : "https://www.youtube.com"
                if let id, token(id), id.count == 11 {
                    return Self(
                        kind: kind, source: base + "/watch?v=" + id, name: kind == .music ? "Track" : "Video",
                        width: 432, height: 275)
                }
                if path == ["playlist"], let list = query("list"), token(list) {
                    return Self(
                        kind: kind, source: base + "/playlist?list=" + list, name: "Playlist",
                        width: 432, height: 275)
                }
                return nil
            case "open.spotify.com":
                let pair = Array(path.suffix(2))
                guard pair.count == 2, ["track", "album", "playlist", "episode", "show", "artist"].contains(pair[0]),
                    token(pair[1]), pair[1].count == 22
                else { return nil }
                return Self(
                    kind: .spotify, source: "https://open.spotify.com/" + pair.joined(separator: "/"),
                    name: pair[0].capitalized, width: 380,
                    height: ["track", "episode", "show"].contains(pair[0]) ? 184 : 384)
            case "music.apple.com":
                guard path.count >= 3, path[0].count == 2, token(path[0]),
                    ["song", "album", "playlist", "music-video"].contains(path[1]),
                    let id = path.last, id.utf8.count < 150,
                    id.allSatisfy({ $0.isASCII && ($0.isNumber || $0.isLetter || ".-_".contains($0)) })
                else { return nil }
                var url = URLComponents()
                url.scheme = "https"
                url.host = host
                url.path = "/" + path.joined(separator: "/")
                if let song = query("i"), token(song), song.allSatisfy(\.isNumber) {
                    url.queryItems = [URLQueryItem(name: "i", value: song)]
                }
                guard let source = url.string else { return nil }
                let name =
                    path.count > 3 ? path[2].replacingOccurrences(of: "-", with: " ").capitalized : path[1].capitalized
                let single = path[1] == "song" || url.queryItems != nil
                return Self(
                    kind: .apple, source: source, name: String(name.prefix(120)), width: 400, height: single ? 223 : 498
                )
            default: return nil
            }
        }

        var playerURL: URL? {
            guard !kind.local, let canonical = Self.link(source), canonical.kind == kind, canonical.source == source,
                var parts = URLComponents(string: source)
            else { return nil }
            switch kind {
            case .youtube, .music:
                guard let item = parts.queryItems?.first, let id = item.value else { return nil }
                let tail = item.name == "v" ? id : "videoseries?list=" + id
                return URL(string: "https://www.youtube.com/embed/" + tail)
            case .spotify: parts.path = "/embed" + parts.path
            case .apple: parts.host = "embed.music.apple.com"
            default: return nil
            }
            return parts.url
        }

        func file(in directory: URL?) -> URL? {
            guard let directory, kind.local, let dot = source.firstIndex(of: "."),
                UUID(uuidString: String(source[..<dot])) != nil, !source.contains("/"),
                directory.resolvingSymlinksInPath().standardizedFileURL.path == directory.standardizedFileURL.path
            else { return nil }
            let file = directory.appendingPathComponent(source)
            guard file.resolvingSymlinksInPath().path == file.path,
                (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            else { return nil }
            return file
        }

        static func readImage(_ file: URL, limit: Int = 2048) -> CGImage? {
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: limit,
                    kCGImageSourceShouldCacheImmediately: true,
                ] as CFDictionary)
        }

        static func store(_ url: URL, in directory: URL) async throws -> FolioMedia {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let ext = url.pathExtension.lowercased()
            guard url.isFileURL, let type = UTType(filenameExtension: ext), (1...12).contains(ext.utf8.count),
                ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
                try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
            else { throw CocoaError(.fileReadUnsupportedScheme) }
            let kind: Kind
            let size: (Int, Int)
            if type.conforms(to: .image), let image = readImage(url, limit: 1024) {
                kind = .image
                size = fit(width: image.width, height: image.height)
            } else {
                guard type.conforms(to: .movie) || type.conforms(to: .audio) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let asset = AVURLAsset(url: url)
                guard try await asset.load(.isPlayable) else { throw CocoaError(.fileReadCorruptFile) }
                if let track = try await asset.loadTracks(withMediaType: .video).first {
                    kind = .video
                    let bounds = try await track.load(.naturalSize).applying(track.load(.preferredTransform))
                    size = fit(width: Int(abs(bounds.width)), height: Int(abs(bounds.height)))
                } else {
                    guard try await !asset.loadTracks(withMediaType: .audio).isEmpty else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    kind = .audio
                    size = (380, 132)
                }
            }
            let fm = FileManager.default
            try fm.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            guard directory.resolvingSymlinksInPath().path == directory.path else {
                throw CocoaError(.fileWriteNoPermission)
            }
            let source = UUID().uuidString + "." + ext
            try fm.copyItem(at: url.resolvingSymlinksInPath(), to: directory.appendingPathComponent(source))
            return Self(kind: kind, source: source, name: url.lastPathComponent, width: size.0, height: size.1)
        }

        static func fit(width: Int, height: Int) -> (Int, Int) {
            let scale = min(1, 480 / CGFloat(max(1, width)), 340 / CGFloat(max(1, height)))
            return (max(1, Int((CGFloat(width) * scale).rounded())), max(1, Int((CGFloat(height) * scale).rounded())))
        }
    }

    @MainActor extension FolioSession {
        var selectedMedia: FolioMedia? { status.selection.flatMap { status.media[String($0)] } }

        func applyMedia(_ item: FolioMedia, id: UInt32 = 0) {
            guard id == 0 || id == status.selection, let data = try? JSONEncoder().encode(item) else { return }
            tool = .select
            send(FolioMediaChange, at: CGPoint(x: 0, y: CGFloat(id)), text: String(decoding: data, as: UTF8.self))
        }

        func importMedia(_ file: URL) async {
            guard let directory = mediaDirectory, !importing else { return }
            importing = true
            defer { importing = false }
            do {
                let item = try await FolioMedia.store(file, in: directory)
                guard !Task.isCancelled else { return }
                applyMedia(item)
            } catch { mediaError = "Couldn’t import this file. " + error.localizedDescription }
        }

        func playHit(_ point: CGPoint) -> Bool {
            guard let media = selectedMedia, media.kind != .image, media.kind != .page, let origin = status.mediaOrigin,
                origin.count == 3
            else { return false }
            let center = CGPoint(x: Double(media.width) / 2, y: Double(media.height) / 2)
            let location = media.playCenter.applying(
                CGAffineTransform(translationX: center.x, y: center.y)
                    .rotated(by: status.angle ?? 0).translatedBy(x: -center.x, y: -center.y))
            return hypot(point.x - origin[0] - location.x * origin[2], point.y - origin[1] - location.y * origin[2])
                <= 25 * origin[2]
        }

        func wantsPlayer(_ id: UInt32, item: FolioMedia) -> Bool {
            if item.kind.local { return (item.kind == .audio || item.kind == .video) && localPlayerID == id }
            return !hiddenPlayers.contains(id)
        }

        func hidePlayer(_ id: UInt32) {
            if localPlayerID == id { localPlayerID = nil } else { hiddenPlayers.insert(id) }
            focusCanvas?()
        }

        func openMedia() {
            guard let item = selectedMedia, let id = status.selection else { return }
            if item.kind.local && item.file(in: mediaDirectory) == nil {
                mediaError = "Can’t find this file on your Mac. Add it to the Folio again."
                return
            }
            if item.kind == .page {
                guard let file = item.file(in: mediaDirectory), let card = FolioLinkCache.read(file),
                    let store = browser, !store.isPrivate, !store.isSpaceLocked(store.space.id)
                else {
                    mediaError = "This link is unavailable."
                    return
                }
                store.openURL(card.url, inSpace: store.space.id)
                return
            }
            if item.kind == .image {
                mediaPanel = .image(id, item)
                return
            }
            guard let frame = playerFrame(id) else {
                mediaError = "Move the card clear of other objects to show its player."
                return
            }
            if item.kind.local { localPlayerID = id } else { hiddenPlayers.remove(id) }
            if frame.zoom < 0.6 {
                send(FolioZoom, at: CGPoint(x: frame.rect.midX, y: frame.rect.midY), scale: 1 / frame.zoom)
            }
            focusCanvas?()
        }
    }
#endif
