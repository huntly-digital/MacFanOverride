import CoolingCore
import Foundation
import IOKit.ps

// Readers call the C telemetry layer (TelemetryBridge.h), so they live in the app, not in CoolingCore.

extension FanSample {
    /// Call once at launch, before the first fan name is shown.
    static func configureSides() {
        // F0 and F1 were matched to physical sides on this chassis by their distinct bounds.
        hasSides = FMIsMac15_7()
    }
}

extension FanReadings {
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
}

extension ThermalReadings {
    /// only: the sensor IDs to read, or nil for all of them.
    static func readHardware(only: Set<String>? = nil) -> Self {
        let count = Int(FMThermalCount())
        guard count > 0 else { return .unsupported }
        var values = [Double](repeating: .nan, count: count)
        if let only {
            let wanted = (0..<count).map { only.contains(String(cString: FMThermalID(Int32($0)))) }
            FMReadThermals(&values, Int32(count), wanted)
        } else {
            FMReadThermals(&values, Int32(count), nil)
        }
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

extension InternalDriveReading {
    static func readHardware() -> Self {
        var model = [CChar](repeating: 0, count: 128)
        var temperature = Double.nan
        guard FMReadInternalDriveTemperature(&model, Int32(model.count), &temperature) else { return .absent }
        return .measured(SensorReading(id: "ssd.internal", label: String(decoding: model.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self),
                                       celsius: temperature.isFinite ? temperature : nil))
    }
}

extension PowerReading {
    static func readHardware() -> PowerReading {
        let system = FMReadSystemWatts(), gpu = FMReadGPUWatts()
        return PowerReading(system: system.isFinite ? system : nil, gpu: gpu.isFinite ? gpu : nil, supply: .read())
    }

    static func readSystemOnly() -> PowerReading {
        let system = FMReadSystemWatts()
        return PowerReading(system: system.isFinite ? system : nil)
    }
}

extension PowerSupply {
    /// nil on a Mac without power-source information.
    static func read() -> PowerSupply? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return nil }
        var s = PowerSupply(lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled)
        s.onBattery = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? == kIOPSBatteryPowerValue
        if !s.onBattery, let adapter = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any] {
            s.adapterWatts = adapter[kIOPSPowerAdapterWattsKey] as? Int
        }
        let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] ?? []
        for source in sources {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            if let now = d[kIOPSCurrentCapacityKey] as? Int, let full = d[kIOPSMaxCapacityKey] as? Int, full > 0 {
                s.batteryPercent = Swift.min(100, now * 100 / full)
            }
            s.charging = d[kIOPSIsChargingKey] as? Bool ?? false
            s.charged = d[kIOPSIsChargedKey] as? Bool ?? false
            // -1 means macOS is still estimating.
            let minutes = (s.onBattery ? d[kIOPSTimeToEmptyKey] : d[kIOPSTimeToFullChargeKey]) as? Int
            s.minutesLeft = minutes.flatMap { $0 > 0 ? $0 : nil }
            break
        }
        return s
    }
}
