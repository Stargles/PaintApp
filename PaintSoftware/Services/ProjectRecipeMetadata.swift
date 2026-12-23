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

    /// **A recipe sidecar, read as this build's recipe** — the one place a package's in-between recipes
    /// are decoded, for opening, checking and restoring alike. The decoder knows only the current format;
    /// a recipe the previous build wrote (version 1, before drawing corrections) is the same recipe with
    /// no correction, and is read as that. Nothing is written here: the file changes only when the scene
    /// is next saved, so a version in Backups or Trash stays as the previous build wrote it and that build
    /// can still open it. A version-1 recipe that already holds a correction, or any other version, is
    /// left to the decoder, which refuses it.
    static func recipe(from data: Data, decoder: JSONDecoder) throws -> InterpolationRecipe {
        do { return try decoder.decode(InterpolationRecipe.self, from: data) }
        catch {
            guard var previous = try? object(from: data), previous["geometryVersion"] as? Int == 1,
                  previous["correction"] == nil else { throw error }
            previous["geometryVersion"] = InterpolationRecipe.geometryVersion
            previous["correction"] = ["id": UUID().uuidString, "lines": []] as [String: Any]
            return try decoder.decode(InterpolationRecipe.self, from: JSONSerialization.data(withJSONObject: previous))
        }
    }

    /// Whether a package, or one file of it, is in a format this build knows or a later one's.
    enum Format { case current, newer }

    /// Whether `fields` — a manifest, a drawing or a recipe — says a later build wrote it.
    static func isNewer(_ fields: [String: Any], than current: Int) -> Bool {
        (fields["geometryVersion"] as? Int).map { $0 > current } ?? false
    }

    /// Checks the ink metadata of a package whose manifest is in the current format, and throws where it is
    /// damaged. A drawing or recipe with a newer number is whole JSON this build does not know how to read,
    /// so nothing in it is held against the package; every other file still has to be right. Drawings and
    /// recipes are numbered apart from the manifest, which is why a newer one can sit under a current manifest.
    ///
    /// `asVersion` also asks for every saved stream to be readable: a version must be, before a restore can
    /// put it over the live scene, while the live scene keeps ordinary geometry's reported-loss policy.
    static func format(in package: URL, manifest: [String: Any], manifestData: Data, asVersion: Bool) throws -> Format {
        let reader = try reader(in: package, manifest: manifest)
        let saved = try JSONDecoder().decode(TextureMetadata.self, from: manifestData)
        try validateTextureNames(((saved.editorState?.tools?.profiles?.presets ?? []) + (saved.customBrushes ?? []))
            .reduce(into: Set<String>()) { $0.formUnion($1.importedTextureFileNames) }, in: package)
        var format = Format.current
        func check(_ url: URL, current: Int, _ read: (Data) throws -> Void) throws {
            try autoreleasepool {
                let data = try Data(contentsOf: url)
                do { try read(data) }
                catch {
                    guard let fields = try? object(from: data), isNewer(fields, than: current) else { throw error }
                    format = .newer
                }
            }
        }
        for url in reader.urls {
            try check(url, current: InterpolationRecipe.geometryVersion) { _ = try recipe(from: $0, decoder: reader.decoder) }
        }
        for url in reader.vectorURLs {
            try check(url, current: VectorCanvasData.currentGeometryVersion) { data in
                _ = try reader.decoder.decode(GeometryMetadata.self, from: data)
                guard asVersion, data.range(of: Data("\"stream\"".utf8)) != nil else { return }
                _ = try reader.decoder.decode(StreamMetadata.self, from: data)
            }
        }
        return format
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

    /// Reads only stream addresses.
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
