import Foundation

enum SensorGroup: CaseIterable, Sendable {
    case cpu, gpu, battery, power, wireless, trackpad, drive, other

    var displayName: String {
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

    var symbol: String {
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

struct SensorReading: Equatable, Sendable {
    let id: String
    let label: String
    let celsius: Double?

    var group: SensorGroup {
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

    var displayName: String {
        switch id {
        case "cpu.average": return L("CPU Core Average")
        case "gpu.average": return L("GPU Clusters Average")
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

    var temperatureText: String {
        AppPreferences.shared.temperature(celsius)
    }

    var menuTitle: String {
        let name = "\(displayName) · \(id)"
        return "\(name)    \(temperatureText)"
    }

    var missing: Self { Self(id: id, label: label, celsius: nil) }
}

enum ThermalReadings: Equatable, Sendable {
    case values([SensorReading], Date)
    case unsupported
    case waiting
    case stale

    static func readHardware() -> Self {
        let count = Int(FMThermalCount())
        guard count > 0 else { return .unsupported }
        var values = [Double](repeating: .nan, count: count)
        FMReadThermals(&values, Int32(count))
        let sampledAt = Date()
        let sensors = values.enumerated().map { index, value in
            let i = Int32(index)
            let id = String(cString: FMThermalID(i))
            let label = String(cString: FMThermalLabel(i))
            return SensorReading(id: id, label: label, celsius: value.isFinite ? value : nil)
        }
        return .values(sensors, sampledAt)
    }
}

enum InternalDriveReading: Sendable {
    case measured(SensorReading), absent, stale

    static func readHardware() -> Self {
        var model = [CChar](repeating: 0, count: 128)
        var temperature = Double.nan
        guard FMReadInternalDriveTemperature(&model, Int32(model.count), &temperature) else { return .absent }
        return .measured(SensorReading(id: "ssd.internal", label: String(decoding: model.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self),
                                       celsius: temperature.isFinite ? temperature : nil))
    }
}
