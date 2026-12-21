import Foundation

/// Named ink sidecars and their package brush-number remap. Readers release each drawing before
/// reading the next; no canvas, image or brush texture is loaded here.
nonisolated enum ProjectRecipeMetadata {
    struct Reader {
        let urls: [URL]
        let vectorURLs: [URL]
        let decoder: JSONDecoder
    }

    static func reader(in package: URL, manifest: [String: Any]? = nil) throws -> Reader {
        try autoreleasepool {
            let manifest = try manifest ?? object(at: ProjectPackageLayout.resolve("manifest.json", in: package))
            guard let layers = manifest["layers"] as? [[String: Any]] else { throw InvalidMetadata() }
            var urls: [URL] = []
            var vectorURLs: [URL] = []
            for layer in layers {
                guard let cels = layer["cels"] as? [[String: Any]] else { throw InvalidMetadata() }
                for cel in cels {
                    for (key, role) in [("interpolationFileName", ProjectPackageLayout.Role.interpolation),
                                        ("vectorFileName", .drawing)] {
                        guard let name = cel[key] else { continue }
                        guard let name = name as? String,
                              let idString = cel["id"] as? String, let id = UUID(uuidString: idString) else {
                            throw InvalidMetadata()
                        }
                        let url = try ProjectPackageLayout.existingURL(named: name, role: role, cel: id, in: package)
                        if role == .interpolation { urls.append(url) } else { vectorURLs.append(url) }
                    }
                }
            }
            let decoder = JSONDecoder()
            decoder.userInfo[ProjectPackageLayout.packageURLUserInfoKey] = package
            // Recipes contain ordinary LocalEdit strokes and need their document brush remap.
            // Geometry preflight reads only placements, never ordinary brush fields.
            if let name = manifest["brushTableFileName"] {
                guard let name = name as? String else { throw InvalidMetadata() }
                let table = try JSONDecoder().decode(BrushTable.self,
                    from: Data(contentsOf: ProjectPackageLayout.resolve(name, in: package)))
                try validateTextureNames(table.importedTextureFileNames, in: package)
                if !urls.isEmpty { decoder.userInfo[.brushTable] = table.resolvingIntoPool() }
            } else if !urls.isEmpty { decoder.userInfo[.brushTable] = BrushTable().resolvingIntoPool() }
            return Reader(urls: urls, vectorURLs: vectorURLs, decoder: decoder)
        }
    }

    /// TODO 40 temporary, remove with the launch repair after the owner's confirmation. Validate
    /// the exact bytes that will replace each version-1 recipe, including its document brush remap.
    /// The regular load and restore paths accept only the current format.
    static func updatedRecipe(_ data: Data, decoder: JSONDecoder) throws -> Data? {
        var object = try object(from: data)
        guard object["geometryVersion"] as? Int == 1 else { return nil }
        guard object["correction"] == nil else { throw InvalidMetadata() }
        object["geometryVersion"] = InterpolationRecipe.geometryVersion
        object["correction"] = ["id": UUID().uuidString, "lines": []] as [String: Any]
        let bytes = try JSONSerialization.data(withJSONObject: object)
        _ = try decoder.decode(InterpolationRecipe.self, from: bytes)
        return bytes
    }

    /// The ordinary gallery walk tolerates partial results. A one-shot upgrade cannot: every package
    /// is visited, one that fails does not stop the rest, and the first failure is thrown once they are
    /// done. A link or a special file is never followed — it is not a package of ours.
    static func forEachProject(in folder: URL, _ body: (URL) throws -> Void) throws {
        var failure: Error?
        for url in try ProjectFileTree.children(of: folder) where !url.lastPathComponent.hasPrefix(".") {
            do {
                guard try ProjectFileTree.entry(at: url) == .directory else { continue }
                if url.pathExtension == ProjectBackupManager.projectExtension {
                    try autoreleasepool { try body(url) }
                } else if !ProjectBackupManager.isPackage(url) {
                    try forEachProject(in: url, body)
                }
            } catch ProjectFileTree.ReadError.unsupportedEntry(let entry) where entry == url {
                continue
            } catch {
                failure = failure ?? error
            }
        }
        if let failure { throw failure }
    }

    /// Projects first: a live package is copied into Backups before it changes (`keepUpdateCopy`), and
    /// that copy is converted with the rest of Backups. Folder adoption runs this same pass on both
    /// libraries before copying or changing the bookmark.
    static func upgradeLibrary(at root: URL) throws {
        let present = Set(try ProjectFileTree.children(of: root).map(\.lastPathComponent))
        var failure: Error?
        for name in ProjectLibraryMigration.subdirectories where present.contains(name) {
            do {
                try forEachProject(in: root.appendingPathComponent(name, isDirectory: true)) { package in
                    try upgradeRecipes(in: package) {
                        if name == "Projects" { try ProjectBackupManager.keepUpdateCopy(of: package, inLibrary: root) }
                    }
                }
            } catch { failure = failure ?? error }
        }
        if let failure { throw failure }
    }

    /// Sidecars are independent and atomically replaced. Interrupted upgrades can restart.
    /// Missing/malformed content is left untouched for normal corruption handling. A read that fails
    /// is thrown, never taken for either: it must stop automatic restores and retention before either
    /// can replace unread artwork. `beforeChanging` runs once, before the first recipe is rewritten;
    /// when it throws, the package is left as it was.
    static func upgradeRecipes(in package: URL, beforeChanging: () throws -> Void) throws {
        let reader: Reader
        do {
            let data = try Data(contentsOf: ProjectPackageLayout.resolve("manifest.json", in: package))
            guard data.range(of: Data("\"interpolationFileName\"".utf8)) != nil else { return }
            reader = try self.reader(in: package, manifest: object(from: data))
        } catch let error where !isReadFailure(error) { return }
        var protected = false
        for url in reader.urls {
            try autoreleasepool {
                let data: Data
                do { data = try Data(contentsOf: url) } catch let error where !isReadFailure(error) { return }
                let bytes: Data?
                do { bytes = try updatedRecipe(data, decoder: reader.decoder) }
                catch { return }
                guard let bytes else { return }
                if !protected { try beforeChanging(); protected = true }
                try bytes.write(to: url, options: .atomic)
            }
        }
    }

    /// The filesystem refused a read, as opposed to content that is missing or malformed.
    private static func isReadFailure(_ error: Error) -> Bool {
        if case ProjectPackageLayout.AddressError.unreadable = error { return true }
        guard let error = error as? CocoaError, error.isFileError else { return false }
        return error.code != .fileReadNoSuchFile && error.code != .fileNoSuchFile
    }

    static func validate(in package: URL, manifestData: Data, preparingUpdate: Bool = false) -> Bool {
        do {
            _ = try JSONDecoder().decode(ProjectManifest.GeometryVersion.self, from: manifestData)
            let manifest = try object(from: manifestData)
            let reader = try reader(in: package, manifest: manifest)
            let saved = try JSONDecoder().decode(TextureMetadata.self, from: manifestData)
            try validateTextureNames(((saved.editorState?.tools?.profiles?.presets ?? []) + (saved.customBrushes ?? []))
                .reduce(into: Set<String>()) { $0.formUnion($1.importedTextureFileNames) }, in: package)
            for url in reader.urls {
                try autoreleasepool {
                    let bytes = try Data(contentsOf: url)
                    if preparingUpdate, try updatedRecipe(bytes, decoder: reader.decoder) != nil { return }
                    _ = try reader.decoder.decode(InterpolationRecipe.self, from: bytes)
                }
            }
            for url in reader.vectorURLs {
                try autoreleasepool {
                    _ = try reader.decoder.decode(GeometryMetadata.self, from: Data(contentsOf: url))
                }
            }
            return true
        } catch { return false }
    }

    /// Reads only address-bearing brush populations; absent fields in a metadata-only skeleton
    /// do not manufacture an editor or change the full manifest decoder's requirements.
    private struct TextureMetadata: Decodable {
        let customBrushes: [Brush]?
        let editorState: Editor?
        struct Editor: Decodable {
            let tools: Tools?
            struct Tools: Decodable { let profiles: ToolProfiles? }
        }
    }

    /// Version, projective ownership and admitted video timing are payload integrity. Ordinary
    /// damaged element fields keep their reported-loss policy; no stroke samples or pixels are read.
    private struct GeometryMetadata: Decodable {
        private enum Root: String, CodingKey { case geometryVersion, elements }
        private enum Slot: String, CodingKey { case kind, stroke, video }
        private enum Stroke: String, CodingKey { case placement }
        init(from decoder: Decoder) throws {
            try VectorGeometryCodingError.preserving {
                let root = try decoder.container(keyedBy: Root.self)
                guard try root.decode(Int.self, forKey: .geometryVersion) == VectorCanvasData.currentGeometryVersion else {
                    throw InvalidMetadata()
                }
                var elements = try root.nestedUnkeyedContainer(forKey: .elements)
                while !elements.isAtEnd {
                    let decoder = try elements.superDecoder()
                    try VectorCanvasData.validateResourceAddress(from: decoder)
                    guard let slot = try? decoder.container(keyedBy: Slot.self),
                          let kind = try? slot.decode(String.self, forKey: .kind) else { continue }
                    if kind == "video" {
                        try VectorCanvasData.VideoRef.validateTiming(from: slot.superDecoder(forKey: .video))
                        continue
                    }
                    guard kind == "stroke", slot.contains(.stroke),
                          let stroke = try? slot.superDecoder(forKey: .stroke).container(keyedBy: Stroke.self) else { continue }
                    guard stroke.contains(.placement) else { throw InvalidMetadata() }
                    if try !stroke.decodeNil(forKey: .placement) {
                        _ = try stroke.decode(StrokePlacement.self, forKey: .placement)
                    }
                }
            }
        }
    }

    /// A saved reference must remain readable before a restore can displace the live scene. This
    /// reads only stream addresses, preserving ordinary geometry's reported-loss policy.
    static func validateRestoreStreams(in package: URL, manifestData: Data) -> Bool {
        do {
            let manifest = try object(from: manifestData)
            let reader = try reader(in: package, manifest: manifest)
            for url in reader.vectorURLs {
                try autoreleasepool {
                    let data = try Data(contentsOf: url)
                    guard data.range(of: Data("\"stream\"".utf8)) != nil else { return }
                    _ = try reader.decoder.decode(StreamMetadata.self, from: data)
                }
            }
            return true
        } catch { return false }
    }

    private struct StreamMetadata: Decodable {
        private enum Root: String, CodingKey { case elements }
        private enum Slot: String, CodingKey { case kind, stream }

        init(from decoder: Decoder) throws {
            let root = try decoder.container(keyedBy: Root.self)
            guard var elements = try? root.nestedUnkeyedContainer(forKey: .elements) else { return }
            while !elements.isAtEnd {
                let decoder = try elements.superDecoder()
                try VectorCanvasData.validateResourceAddress(from: decoder)
                guard let slot = try? decoder.container(keyedBy: Slot.self),
                      let kind = try? slot.decode(String.self, forKey: .kind), kind == "stream" else { continue }
                _ = try slot.decode(VectorCanvasData.StreamRef.self, forKey: .stream)
            }
        }
    }

    static func validateTextureNames(_ names: Set<String>, in package: URL) throws {
        for name in names {
            _ = try ProjectPackageLayout.resolve("brushes/\(name)", in: package)
        }
    }

    static func object(at url: URL) throws -> [String: Any] { try object(from: Data(contentsOf: url)) }

    static func object(from data: Data) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: data)
        guard let object = object as? [String: Any] else { throw InvalidMetadata() }
        return object
    }

    private struct InvalidMetadata: Error {}
}
