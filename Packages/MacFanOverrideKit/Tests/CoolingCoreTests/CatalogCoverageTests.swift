import Foundation
import Testing

/// Every string the core shows must have a Russian translation in the core's own catalog;
/// a key left only in the app catalog would silently show English in the Russian UI.
struct CatalogCoverageTests {
    private static let repo = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../../../..").standardizedFileURL
    private static let core = repo.appending(path: "Packages/MacFanOverrideKit/Sources/CoolingCore")
    private static let app = repo.appending(path: "Packages/MacFanOverrideKit/Sources/CoolingApp")

    /// Catalog keys that have a non-empty Russian value.
    private static func translatedKeys(in dir: URL) throws -> Set<String> {
        let catalog = try JSONSerialization.jsonObject(
            with: Data(contentsOf: dir.appending(path: "Resources/Localizable.xcstrings"))) as? [String: Any]
        let strings = catalog?["strings"] as? [String: Any] ?? [:]
        return Set(strings.keys.filter { key in
            let entry = strings[key] as? [String: Any]
            let ru = (entry?["localizations"] as? [String: Any])?["ru"] as? [String: Any]
            return !(((ru?["stringUnit"] as? [String: Any])?["value"] as? String) ?? "").isEmpty
        })
    }

    @Test func appModelCatalogCoversEveryLiteral() throws {
        let translated = try Self.translatedKeys(in: Self.app)
        var literals = Set<String>()
        for file in try Self.swiftFiles(in: Self.app) {
            let text = try String(contentsOf: file, encoding: .utf8)
            for prefix in ["L(\"", "showToast(\""] { literals.formUnion(Self.literals(after: prefix, in: text)) }
        }
        literals = literals.filter { $0.contains { $0.isLetter } && !Self.isIdentifier($0) }
        #expect(!literals.isEmpty, "the scan found no strings")
        let missing = literals.filter { literal in !translated.contains { Self.matches(literal, key: $0) } }.sorted()
        #expect(missing.isEmpty, "No Russian in the CoolingApp catalog for: \(missing)")
    }

    @Test func coreCatalogCoversEveryLiteral() throws {
        let translated = try Self.translatedKeys(in: Self.core)
        var literals = Set<String>()
        for file in try Self.swiftFiles(in: Self.core) {
            let text = try String(contentsOf: file, encoding: .utf8)
            for prefix in ["L(\"", "notice = \""] { literals.formUnion(Self.literals(after: prefix, in: text)) }
        }
        // Helper replies, XPC failures and issue texts reach the coordinator as text, which the core translates with coolingText.
        for dir in ["Sources/MacFanOverrideHelper", "Sources/MacFanOverride/Adapters", "Packages/MacFanOverrideKit/Sources/CoolingContract"] {
            for file in try Self.swiftFiles(in: Self.repo.appending(path: dir)) {
                // `reply("state", "message")`: drop the state so the message follows `reply("`.
                let text = try String(contentsOf: file, encoding: .utf8)
                    .replacingOccurrences(of: #"reply\("\w+", ""#, with: "reply(\"", options: .regularExpression)
                for prefix in [".reason(\"", "message: \"", "return \"", "reply(\""] {
                    literals.formUnion(Self.literals(after: prefix, in: text))
                }
            }
        }
        literals = literals.filter { $0.contains { $0.isLetter } && !Self.isIdentifier($0) }
        #expect(literals.count > 150, "the scan found too few strings to be meaningful")
        let missing = literals.filter { literal in !translated.contains { Self.matches(literal, key: $0) } }.sorted()
        #expect(missing.isEmpty, "No Russian in the core catalog for: \(missing)")
    }

    private static func swiftFiles(in dir: URL) throws -> [URL] {
        try FileManager.default.subpathsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".swift") }.map { dir.appending(path: $0) }
    }

    /// Reply states ("automatic", "rejected") and other code words are not shown to people.
    private static func isIdentifier(_ text: String) -> Bool { text.allSatisfy { $0.isLetter || $0.isNumber } && text.first?.isLowercase == true }

    /// The string literals that follow `prefix`, kept whole across interpolations that hold quotes of their own.
    static func literals(after prefix: String, in text: String) -> [String] {
        text.components(separatedBy: prefix).dropFirst().compactMap { rest in
            var depth = 0, escaped = false, out = ""
            for char in rest {
                if escaped { escaped = false; out.append(char); if char == "(" { depth += 1 }; continue }
                if char == "\\" { escaped = true; out.append(char); continue }
                if depth > 0 { if char == "(" { depth += 1 } else if char == ")" { depth -= 1 } }
                else if char == "\"" { return out }
                out.append(char)
            }
            return nil
        }
    }

    /// True when `literal`, with each `\(…)` standing for one format specifier, is exactly `key`.
    static func matches(_ literal: String, key: String) -> Bool {
        guard literal.contains("\\(") else { return literal == key }
        var pattern = "", depth = 0, index = literal.startIndex
        while index < literal.endIndex {
            let char = literal[index]
            if depth == 0, char == "\\", literal[literal.index(after: index)...].hasPrefix("(") {
                pattern += "%(\\d+\\$)?(lld|ld|d|@|lf|f|\\.\\d+f)"; depth = 1
                index = literal.index(index, offsetBy: 2); continue
            }
            if depth > 0 { if char == "(" { depth += 1 } else if char == ")" { depth -= 1 } }
            else { pattern += NSRegularExpression.escapedPattern(for: String(char)) }
            index = literal.index(after: index)
        }
        return key.range(of: "^" + pattern + "$", options: .regularExpression) != nil
    }
}

struct CatalogKeyMatchingTests {
    @Test func interpolatedLiteralMatchesItsFormatKey() {
        let literal = #"“\(name)” is unavailable. The controller rejected manual control (\(rejected ? "a" : "b"))."#
        #expect(CatalogCoverageTests.matches(literal, key: "“%@” is unavailable. The controller rejected manual control (%@)."))
        #expect(CatalogCoverageTests.matches(#"Fan \(index + 1)"#, key: "Fan %lld"))
        #expect(!CatalogCoverageTests.matches(#"Fan \(index + 1)"#, key: "Fan control needs the helper"))
    }

    @Test func literalsKeepInterpolationsWithQuotes() {
        let source = #"notice = "Applied \(on ? "on" : "off") now"; other("x")"#
        #expect(CatalogCoverageTests.literals(after: "notice = \"", in: source) == [#"Applied \(on ? "on" : "off") now"#])
    }
}
