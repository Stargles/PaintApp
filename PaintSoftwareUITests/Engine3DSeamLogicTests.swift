import XCTest

/// FIGURE_3D.md §2 ruling 7 and §3.1: `Engine3D/Core` is plain Swift over `Foundation` — it imports
/// nothing else and names no Apple platform type — so it builds with any Swift toolchain and lifts into
/// a package with no edits.
final class Engine3DSeamLogicTests: XCTestCase {

    /// Every `.swift` file under `PaintSoftware/Engine3D/Core`, with its code lines (comments stripped).
    private func coreSources() throws -> [(name: String, lines: [String])] {
        let repo = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath()
            .deletingLastPathComponent().deletingLastPathComponent()
        let core = repo.appendingPathComponent("PaintSoftware/Engine3D/Core")
        let names = try FileManager.default.contentsOfDirectory(atPath: core.path).filter { $0.hasSuffix(".swift") }.sorted()
        return try names.map { name in
            let text = try String(contentsOf: core.appendingPathComponent(name), encoding: .utf8)
            return (name, text.components(separatedBy: "\n").map { $0.components(separatedBy: "//")[0] })
        }
    }

    func testTheCoreImportsOnlyFoundation() throws {
        let sources = try coreSources()
        XCTAssertGreaterThanOrEqual(sources.count, 13, "the scan must find the core")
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
