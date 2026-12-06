import XCTest

/// FIGURE_3D.md §2 ruling 7, §3.1 and §7: `Engine3D/Core` and the content built on it (`Engine3D/Content`)
/// are plain Swift over `Foundation` — they import nothing else and name no Apple platform type — so they
/// build with any Swift toolchain, lift into a package with no edits, and a port keeps them.
final class Engine3DSeamLogicTests: XCTestCase {

    /// Every `.swift` file under `PaintSoftware/Engine3D/Core` and `/Content`, with its code lines
    /// (comments stripped).
    private func coreSources() throws -> [(name: String, lines: [String])] {
        let repo = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath()
            .deletingLastPathComponent().deletingLastPathComponent()
        var sources = [(name: String, lines: [String])]()
        for folder in ["Core", "Content"] {
            let root = repo.appendingPathComponent("PaintSoftware/Engine3D/\(folder)")
            let files = FileManager.default.enumerator(atPath: root.path)?.compactMap { $0 as? String }
                .filter { $0.hasSuffix(".swift") }.sorted() ?? []
            for name in files {
                let text = try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
                sources.append(("\(folder)/\(name)", text.components(separatedBy: "\n").map { $0.components(separatedBy: "//")[0] }))
            }
        }
        return sources
    }

    func testTheCoreImportsOnlyFoundation() throws {
        let sources = try coreSources()
        XCTAssertGreaterThanOrEqual(sources.filter { $0.name.hasPrefix("Core/") }.count, 14, "the scan must find the core")
        XCTAssertGreaterThanOrEqual(sources.filter { $0.name.hasPrefix("Content/") }.count, 6, "the scan must find the content")
        for (name, lines) in sources {
            let imports = lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.hasPrefix("import ") || $0.contains(" import ") }
            XCTAssertEqual(imports, ["import Foundation"], name)
        }
    }

    /// `Foundation` re-exports CoreGraphics' types on Apple platforms, so an import scan alone would let a
    /// `CGPoint` in: no platform type may be named either.
    func testTheCoreNamesNoPlatformType() throws {
        let forbidden = try NSRegularExpression(pattern: #"\b(CG[A-Z]\w*|simd_\w+|MTL\w*|UI[A-Z][a-z]\w*|VN[A-Z]\w*|NS[A-Z]\w*Image|Dispatch\w*|CA[A-Z][a-z]\w*)\b"#)
        for (name, lines) in try coreSources() {
            for (number, line) in lines.enumerated() {
                let range = NSRange(line.startIndex..., in: line)
                if let match = forbidden.firstMatch(in: line, range: range) {
                    XCTFail("\(name):\(number + 1) names \((line as NSString).substring(with: match.range)) — the core is Foundation-only")
                }
            }
        }
    }
}
