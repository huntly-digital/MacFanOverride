import Foundation
import Testing

/// Every string the core shows must have a Russian translation in the core's own catalog;
/// a key left only in the app catalog would silently show English in the Russian UI.
struct CatalogCoverageTests {
    private static let repo = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../../../..").standardizedFileURL
    private static let core = repo.appending(path: "Packages/MacFanOverrideKit/Sources/CoolingCore")

    @Test func coreCatalogCoversEveryLiteral() throws {
        let catalog = try JSONSerialization.jsonObject(
            with: Data(contentsOf: Self.core.appending(path: "Resources/Localizable.xcstrings"))) as? [String: Any]
        let strings = catalog?["strings"] as? [String: Any] ?? [:]
        func russian(_ key: String) -> String? {
            let entry = strings[key] as? [String: Any]
            let ru = (entry?["localizations"] as? [String: Any])?["ru"] as? [String: Any]
            return (ru?["stringUnit"] as? [String: Any])?["value"] as? String
        }
        var keys = Set<String>()
        for file in try Self.swiftFiles(in: Self.core) {
            let text = try String(contentsOf: file, encoding: .utf8)
            keys.formUnion(Self.literals(after: "L(\"", in: text))
            if file.lastPathComponent == "CoolingIssue+Text.swift" { keys.formUnion(Self.literals(after: "return \"", in: text)) }
        }
        // Helper replies and XPC failures reach the coordinator as text, which the core translates with coolingText.
        for dir in ["Sources/MacFanOverrideHelper", "Sources/MacFanOverride/Adapters", "Packages/MacFanOverrideKit/Sources/CoolingContract"] {
            for file in try Self.swiftFiles(in: Self.repo.appending(path: dir)) {
                let text = try String(contentsOf: file, encoding: .utf8)
                keys.formUnion(Self.literals(after: ".reason(\"", in: text))
                keys.formUnion(Self.literals(after: "message: \"", in: text))
            }
        }
        #expect(keys.count > 100, "the scan found too few strings to be meaningful")
        let missing = keys.filter { russian($0)?.isEmpty ?? true }.sorted()
        #expect(missing.isEmpty, "No Russian in the core catalog for: \(missing)")
    }

    private static func swiftFiles(in dir: URL) throws -> [URL] {
        try FileManager.default.subpathsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".swift") }.map { dir.appending(path: $0) }
    }

    /// Plain string literals that follow `prefix`; interpolated ones are skipped, as their keys are format strings.
    private static func literals(after prefix: String, in text: String) -> [String] {
        text.components(separatedBy: prefix).dropFirst().compactMap { rest in
            guard let end = rest.firstIndex(of: "\"") else { return nil }
            let literal = String(rest[..<end])
            return literal.contains("\\") ? nil : literal
        }
    }
}
