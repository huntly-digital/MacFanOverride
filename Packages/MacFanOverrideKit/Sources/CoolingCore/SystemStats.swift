import Foundation

public struct PowerReading: Equatable, Sendable {
    public var system: Double?
    public var gpu: Double?

    public static let none = PowerReading()

    public init(system: Double? = nil, gpu: Double? = nil) {
        self.system = system
        self.gpu = gpu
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
