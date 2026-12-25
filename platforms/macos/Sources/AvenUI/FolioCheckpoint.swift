#if AVEN_FOLIO_SHARING && DEBUG
    import AvenCore
    import CryptoKit
    import AvenKit
    import CAvenFolio
    import Foundation

    /// A checkpoint contains the drawing and authenticated asset references. Each set operation references its value
    /// in this checkpoint so large paths and media are never encoded twice.
    enum FolioCheckpoint {
        typealias Map = [String: Any]
        static let components = ["notes", "marks", "styles", "runs", "angles", "media", "links"]
        static let layers = ["rectangles", "connectors", "groups"]

        private static func key(_ value: Any?, _ ids: FolioObjectIDs) throws -> String {
            guard let id = value as? UInt32, let key = ids.keys[String(id)] else { throw ShareFailure.invalid }
            return key
        }

        static func checkpoint(_ doc: FolioShareDocument, references: [String: String]? = nil) throws -> Map {
            guard let page = try JSONSerialization.jsonObject(with: doc.drawing) as? Map,
                let drawing = page["drawing"] as? Map, let version = page["version"] as? Int
            else { throw ShareFailure.invalid }
            let ids = doc.objectIDs ?? FolioObjectIDs().reconciled(with: doc.drawing)
            var result: Map = [
                "title": doc.title, "assets": references ?? doc.assets.mapValues { $0.base64EncodedString() },
                "pageVersion": version,
            ]
            var order = [String: [String]]()
            for layer in layers {
                var objects = Map()
                order[layer] = []
                for var item in (layer == "groups" ? page : drawing)[layer] as? [Map] ?? [] {
                    let id: String
                    if layer == "groups" {
                        guard let members = item["members"] as? [UInt32],
                            let group = ids.keys[FolioObjectIDs.group(members)]
                        else { throw ShareFailure.invalid }
                        id = group
                        item["members"] = try members.map { try key($0, ids) }
                    } else {
                        id = try key(item.removeValue(forKey: "id"), ids)
                        if layer == "connectors" {
                            for end in ["start", "end"] {
                                guard var port = item[end] as? Map else { throw ShareFailure.invalid }
                                port["rect"] = try key(port["rect"], ids)
                                item[end] = port
                            }
                        }
                    }
                    order[layer]?.append(id)
                    objects[id] = item
                }
                result[layer] = objects
            }
            result["order"] = order
            for field in components {
                var values = Map()
                for (handle, value) in page[field] as? Map ?? [:] {
                    guard let id = ids.keys[handle] else { throw ShareFailure.invalid }
                    values[id] = value
                }
                result[field] = values
            }
            return result
        }

        static func encode(
            _ document: FolioShareDocument, revision: Int, actor: UUID, previous: FolioShareDocument?,
            manifest: FolioMediaManifest? = nil, prior: FolioMediaManifest? = nil
        )
            throws -> Data
        {
            let after = try checkpoint(document, references: manifest?.files)
            let before = try previous.map { try checkpoint($0, references: prior?.files) } ?? [:]
            var edits = [[String]]()
            for field in ["title", "pageVersion"] where (after[field] as? NSObject)?.isEqual(before[field]) != true {
                edits.append(["set", field])
            }
            for field in layers + components + ["assets", "order"] {
                let old = before[field] as? Map ?? [:]
                let new = after[field] as? Map ?? [:]
                for id in Set(old.keys).union(new.keys).sorted() {
                    if new[id] == nil {
                        edits.append(["delete", field, id])
                    } else if (new[id] as? NSObject)?.isEqual(old[id]) != true {
                        edits.append(["set", field, id])
                    }
                }
            }
            let change: Map = ["id": UUID().uuidString, "actor": actor.uuidString, "base": revision - 1, "ops": edits]
            return try JSONSerialization.data(
                withJSONObject: [
                    "schema": manifest == nil ? 2 : 3, "revision": revision, "change": change, "data": after,
                ],
                options: [.withoutEscapingSlashes])
        }

        static func manifest(_ bytes: Data) throws -> FolioMediaManifest? {
            guard let root = try JSONSerialization.jsonObject(with: bytes) as? Map else { throw ShareFailure.invalid }
            guard root["schema"] as? Int == 3 else { return nil }
            guard let data = root["data"] as? Map, let files = data["assets"] as? [String: String]
            else { throw ShareFailure.invalid }
            return try FolioMediaManifest(files: files)
        }

        @MainActor
        static func decode(_ bytes: Data, revision: Int, cache: FolioAssetCache? = nil) throws -> FolioShareDocument {
            guard let root = try JSONSerialization.jsonObject(with: bytes) as? Map else { throw ShareFailure.invalid }
            if root["schema"] == nil { return try JSONDecoder().decode(FolioShareDocument.self, from: bytes) }
            guard let schema = root["schema"] as? Int, schema == 2 || schema == 3, root["revision"] as? Int == revision,
                let change = root["change"] as? Map, change["base"] as? Int == revision - 1,
                UUID(uuidString: change["actor"] as? String ?? "") != nil,
                UUID(uuidString: change["id"] as? String ?? "") != nil,
                change["ops"] is [[String]], let data = root["data"] as? Map
            else { throw ShareFailure.invalid }
            if schema == 3 {
                guard let cache, let files = data["assets"] as? [String: String] else { throw ShareFailure.invalid }
                return try materialize(data, files: cache.resolve(FolioMediaManifest(files: files)))
            }
            return try materialize(data)
        }

        @MainActor
        static func rebase(_ local: FolioShareDocument, from base: FolioShareDocument, onto head: FolioShareDocument)
            throws -> FolioShareDocument
        {
            // Rebase only references. Offline files need not fit the engine's document buffer.
            var blobs = [String: Data]()
            let pages = try [base, local, head].map { doc in
                try checkpoint(
                    doc,
                    references: doc.assets.mapValues { bytes in
                        let id = Data(SHA256.hash(data: bytes)).folioToken
                        blobs[id] = bytes
                        return id
                    })
            }
            let input = try JSONSerialization.data(withJSONObject: pages, options: [.withoutEscapingSlashes])
            let capacity = 8_388_608
            var output = Data(count: capacity)
            let size = output.withUnsafeMutableBytes { target in
                input.withUnsafeBytes { source in
                    aven_folio_rebase(
                        source.bindMemory(to: UInt8.self).baseAddress, source.count,
                        target.bindMemory(to: UInt8.self).baseAddress, capacity)
                }
            }
            guard size > 0, let merged = try JSONSerialization.jsonObject(with: output.prefix(size)) as? Map else {
                throw ShareFailure.conflict
            }
            guard let names = merged["assets"] as? [String: String] else { throw ShareFailure.invalid }
            return try materialize(
                merged,
                files: names.mapValues { name in
                    guard let data = blobs[name] else { throw ShareFailure.invalid }
                    return data
                })
        }

        @MainActor
        static func materialize(_ data: Map, files supplied: [String: Data]? = nil) throws -> FolioShareDocument {
            guard let version = data["pageVersion"] as? Int, let order = data["order"] as? [String: [String]],
                let title = data["title"] as? String, let assets = data["assets"] as? [String: String]
            else { throw ShareFailure.invalid }
            var drawing: Map = ["version": 1]
            var page: Map = ["version": version]
            var handles = [String: UInt32]()
            var ids = FolioObjectIDs()
            var seen = Set<UUID>()
            func handle(_ key: Any?) throws -> UInt32 {
                guard let id = key as? String, let number = handles[id] else { throw ShareFailure.invalid }
                return number
            }
            for layer in layers {
                guard let list = order[layer], let objects = data[layer] as? [String: Map],
                    list.count == objects.count
                else { throw ShareFailure.invalid }
                var items = [Map]()
                for id in list {
                    guard let uuid = UUID(uuidString: id), seen.insert(uuid).inserted,
                        var item = objects[id]
                    else { throw ShareFailure.invalid }
                    if layer == "groups" {
                        guard let members = item["members"] as? [String] else { throw ShareFailure.invalid }
                        let numbers = try members.map(handle)
                        item["members"] = numbers
                        ids.keys[FolioObjectIDs.group(numbers)] = id
                    } else {
                        let number = UInt32(handles.count + 1)
                        item["id"] = number
                        handles[id] = number
                        ids.keys[String(number)] = id
                        if layer == "connectors" {
                            for end in ["start", "end"] {
                                guard var port = item[end] as? Map else { throw ShareFailure.invalid }
                                port["rect"] = try handle(port["rect"])
                                item[end] = port
                            }
                        }
                    }
                    items.append(item)
                }
                if layer == "groups" { page[layer] = items } else { drawing[layer] = items }
            }
            page["drawing"] = drawing
            for field in components {
                guard let values = data[field] as? Map else { throw ShareFailure.invalid }
                var table = Map()
                for (id, value) in values { table[String(try handle(id))] = value }
                page[field] = table
            }
            guard let session = FolioSession(try JSONSerialization.data(withJSONObject: page)) else {
                throw ShareFailure.invalid
            }
            let files =
                try supplied
                ?? assets.mapValues { text in
                    guard let data = Data(base64Encoded: text) else { throw ShareFailure.invalid }
                    return data
                }
            return FolioShareDocument(title: title, drawing: session.drawing, assets: files, objectIDs: ids)
        }
    }
#endif
