import Foundation

public struct PowerReading: Equatable, Sendable {
    public var system: Double?
    public var gpu: Double?
    public var supply: PowerSupply?

    public static let none = PowerReading()

    public init(system: Double? = nil, gpu: Double? = nil, supply: PowerSupply? = nil) {
        self.system = system
        self.gpu = gpu
        self.supply = supply
    }
}

/// Where the power comes from, for the Power widget.
public struct PowerSupply: Equatable, Sendable {
    public var onBattery = false
    /// Rated output of the connected adapter.
    public var adapterWatts: Int?
    public var batteryPercent: Int?
    public var charging = false
    public var charged = false
    /// Time to empty on battery, or to full while charging; nil while macOS is still estimating.
    public var minutesLeft: Int?
    public var lowPowerMode = false

    public init(onBattery: Bool = false, adapterWatts: Int? = nil, batteryPercent: Int? = nil, charging: Bool = false,
                charged: Bool = false, minutesLeft: Int? = nil, lowPowerMode: Bool = false) {
        (self.onBattery, self.adapterWatts, self.batteryPercent) = (onBattery, adapterWatts, batteryPercent)
        (self.charging, self.charged, self.minutesLeft, self.lowPowerMode) = (charging, charged, minutesLeft, lowPowerMode)
    }
}

public struct HeatSource: Equatable, Sendable {
    public let pid: pid_t
    public let name: String
    public let percent: Double

    public init(pid: pid_t, name: String, percent: Double) {
        self.pid = pid
        self.name = name
        self.percent = percent
    }
}
