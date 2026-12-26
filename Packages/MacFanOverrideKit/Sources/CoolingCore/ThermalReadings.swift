import Foundation

public enum SensorGroup: CaseIterable, Sendable {
    case cpu, gpu, battery, power, wireless, trackpad, drive, other

    public var displayName: String {
        switch self {
        case .cpu: return L("CPU")
        case .gpu: return L("GPU")
        case .battery: return L("Battery")
        case .power: return L("Power")
        case .wireless: return "Wi-Fi"
        case .trackpad: return L("Trackpad")
        case .drive: return L("Drives")
        case .other: return L("Other sensors")
        }
    }

    public var symbol: String {
        switch self {
        case .cpu: return "cpu"
        case .gpu: return "memorychip"
        case .battery: return "battery.100percent"
        case .power: return "bolt.fill"
        case .wireless: return "wifi"
        case .trackpad: return "rectangle.and.hand.point.up.left"
        case .drive: return "internaldrive"
        case .other: return "thermometer.medium"
        }
    }
}

public struct SensorReading: Equatable, Sendable {
    public let id: String
    public let label: String
    public let celsius: Double?

    public init(id: String, label: String, celsius: Double?) {
        self.id = id
        self.label = label
        self.celsius = celsius
    }

    public var group: SensorGroup {
        switch id {
        case "ssd.internal": return .drive
        case "TB0T", "TB1T", "TB2T", "battery.gas-gauge": return .battery
        case "TPMP", "pmu.average": return .power
        case "TW0P": return .wireless
        case "Ts0P", "Ts1P": return .trackpad
        case "Tp0V", "cpu.average": return .cpu
        case "gpu.average": return .gpu
        default:
            if label.hasPrefix("CPU ") { return .cpu }
            if label.hasPrefix("GPU ") { return .gpu }
            return .other
        }
    }

    public var displayName: String {
        switch id {
        // On a Mac without a sensor map the average covers every zone, not named cores.
        case "cpu.average": return label == "CPU Average" ? L("CPU Average") : L("CPU Core Average")
        case "gpu.average": return label == "GPU Average" ? L("GPU Average") : L("GPU Clusters Average")
        case "Tp0V": return L("CPU Zone Tp0V")
        case "TB0T": return L("Battery")
        case "TB1T": return L("Battery Sensor 1")
        case "TB2T": return L("Battery Sensor 2")
        case "battery.gas-gauge": return L("Battery Gas Gauge")
        case "pmu.average": return L("Power Manager Die Average")
        case "TPMP": return L("Power Supply Proximity")
        case "TW0P": return L("Airport Proximity")
        case "Ts0P": return L("Trackpad")
        case "Ts1P": return L("Trackpad Actuator")
        default:
            if let number = label.split(separator: " ").last, Int(number) != nil {
                let number = String(number)
                if label.hasPrefix("CPU Efficiency Core ") { return L("CPU Efficiency Core \(number)") }
                if label.hasPrefix("CPU Performance Core ") { return L("CPU Performance Core \(number)") }
                if label.hasPrefix("GPU Cluster ") { return L("GPU Cluster \(number)") }
            }
            return label
        }
    }

    public var temperatureText: String {
        AppPreferences.shared.temperature(celsius)
    }

    public var menuTitle: String {
        let name = "\(displayName) · \(id)"
        return "\(name)    \(temperatureText)"
    }

    public var missing: Self { Self(id: id, label: label, celsius: nil) }
}

public enum ThermalReadings: Equatable, Sendable {
    case values([SensorReading], Date)
    case unsupported
    case waiting
    case stale

}

public enum InternalDriveReading: Sendable {
    case measured(SensorReading), absent, stale

}
