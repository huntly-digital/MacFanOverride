import Foundation

struct FanSample: Sendable, Equatable {
    let actual: Int?
    let minimum: Int?
    let maximum: Int?

    init(actual: Int?, minimum: Int?, maximum: Int?) {
        self.actual = actual
        if let minimum, let maximum, minimum > maximum {
            self.minimum = nil
            self.maximum = nil
        } else {
            self.minimum = minimum
            self.maximum = maximum
        }
    }

    static let missing = Self(actual: nil, minimum: nil, maximum: nil)

    // F0 and F1 were matched to physical sides on this chassis by their distinct bounds.
    private static let positions = FMIsMac15_7() ? ["Левый", "Правый"] : []

    static func displayName(index: Int) -> String {
        guard positions.indices.contains(index) else { return L("Вентилятор ", "Fan ") + String(index + 1) }
        return index == 0 ? L("Левый вентилятор", "Left fan") : L("Правый вентилятор", "Right fan")
    }

    func menuTitle(index: Int) -> String {
        let range = "\(minimum.map(String.init) ?? "—")–\(maximum.map(String.init) ?? "—")"
        let id = "F\(index)"
        let name = Self.displayName(index: index) + " · " + id
        return "\(name)    \(actual.map(String.init) ?? "—") RPM    ·    \(range) RPM"
    }
}

enum FanReadings: Equatable, Sendable {
    case values([FanSample])
    case unavailable
    case waiting
    case stale

    static func readHardware() -> Self {
        var raw = [FMFanInfo](repeating: FMFanInfo(actual: -1, minimum: -1, maximum: -1),
                              count: Int(FMMaxFans))
        let count = Int(fm_read_fan_info(&raw))
        guard (0...raw.count).contains(count) else { return .unavailable }
        func rpm(_ value: Int32) -> Int? { value >= 0 ? Int(value) : nil }
        return .values(raw.prefix(count).map {
            FanSample(actual: rpm($0.actual), minimum: rpm($0.minimum), maximum: rpm($0.maximum))
        })
    }

    func valuesForDisplay(previousCount: Int) -> [FanSample] {
        if case .values(let values) = self { return values }
        return Array(repeating: .missing, count: previousCount)
    }

    func title(previousCount: Int) -> String {
        let values = valuesForDisplay(previousCount: previousCount)
        guard !values.isEmpty else { return self == .waiting ? "… RPM" : "— RPM" }
        return values.map { $0.actual.map(String.init) ?? "—" }.joined(separator: " / ") + " RPM"
    }

    var note: String? {
        switch self {
        case .waiting: return L("Чтение оборотов…", "Reading fan speeds…")
        case .stale: return L("Обороты устарели · ожидание контроллера", "Fan readings are stale · waiting for the controller")
        case .unavailable: return L("Контроллер вентиляторов недоступен", "Fan controller unavailable")
        case .values(let values):
            if values.isEmpty { return L("Вентиляторы не обнаружены", "No fans detected") }
            if values.contains(where: { $0.actual == nil || $0.minimum == nil || $0.maximum == nil }) {
                return L("Прочерк означает, что контроллер не вернул достоверное значение", "A dash indicates an unavailable reading")
            }
            return nil
        }
    }
}
