import Foundation
import Synchronization

/// The core's own string catalog. Tests pass it explicitly: there `Bundle.module` is the test bundle.
let coreBundle = Bundle.module

private let lprojCache = Mutex<[String: URL]>([:])

/// Looks `text` up in `bundle`'s catalog in the chosen language, which may differ from the system one.
/// Reads from that language's .lproj: overriding `locale` instead makes Foundation reparse the table on every call (~40x slower).
/// SwiftPM emits no en.lproj for the source language; a missing .lproj yields the English default value.
public func localizedString(_ text: LocalizedStringResource, bundle: Bundle, russian: Bool) -> String {
    let code = russian ? "ru" : "en"
    let key = bundle.bundlePath + "|" + code
    let lproj = lprojCache.withLock { cache in
        if let url = cache[key] { return url }
        let url = bundle.url(forResource: code, withExtension: "lproj") ?? bundle.bundleURL.appending(path: "en.lproj")
        cache[key] = url
        return url
    }
    return String(localized: LocalizedStringResource(text.defaultValue, table: text.table, bundle: .atURL(lproj)))
}

/// A core string in the language chosen in Settings, read live so a change applies on the next call.
func L(_ text: LocalizedStringResource) -> String {
    localizedString(text, bundle: coreBundle, russian: AppPreferences.shared.usesRussian)
}
