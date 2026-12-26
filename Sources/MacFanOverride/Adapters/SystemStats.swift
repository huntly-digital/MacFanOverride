import AppKit
import Darwin
import CoolingCore

/// Static facts for the "This Mac" widget.
struct MachineInfo: Equatable {
    let model: String
    /// Apple's identifier, such as "Mac15,7".
    let identifier: String
    let chip: String
    let memory: String
    let macOS: String
    /// Battery capacity against new, in percent, and charge cycles; nil without a battery.
    let batteryHealth: Int?
    let batteryCycles: Int?

    static let current: MachineInfo = {
        func sysctl(_ name: String) -> String? {
            var size = 0
            guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
            var buffer = [CChar](repeating: 0, count: size)
            guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
            return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }
        var cores: Int32 = 0
        var size = MemoryLayout<Int32>.size
        sysctlbyname("hw.ncpu", &cores, &size, nil, 0)
        // Apple silicon publishes the marketing name in the device tree.
        let product = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        defer { IOObjectRelease(product) }
        let name = (IORegistryEntryCreateCFProperty(product, "product-name" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Data).map { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let os = "\(version.majorVersion).\(version.minorVersion)" + (version.patchVersion > 0 ? ".\(version.patchVersion)" : "")
        let identifier = sysctl("hw.model") ?? "Mac"
        return MachineInfo(model: name ?? identifier, identifier: identifier,
                           chip: (sysctl("machdep.cpu.brand_string") ?? "—") + (cores > 0 ? " · \(cores)-core" : ""),
                           memory: "\(ProcessInfo.processInfo.physicalMemory / 1_073_741_824) GB",
                           macOS: os, batteryHealth: battery.health, batteryCycles: battery.cycles)
    }()

    private static var battery: (health: Int?, cycles: Int?) {
        let entry = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard entry != 0 else { return (nil, nil) }
        defer { IOObjectRelease(entry) }
        func int(_ key: String) -> Int? {
            IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int
        }
        let cycles = int("CycleCount")
        // On Apple silicon MaxCapacity is a percentage; the mAh values sit in BatteryData.
        let data = IORegistryEntryCreateCFProperty(entry, "BatteryData" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? [String: Any]
        let health = (data?["NominalChargeCapacity"] as? Int).flatMap { now in
            (data?["DesignCapacity"] as? Int).map { now * 100 / max(1, $0) }
        }
        return (health.map { min(100, $0) }, cycles)
    }

    /// "MacBook Pro · M3 Pro" for the sidebar.
    var short: String {
        let family = model.split(separator: "(").first?.trimmingCharacters(in: .whitespaces) ?? model
        let core = chip.replacingOccurrences(of: "Apple ", with: "").components(separatedBy: " · ").first ?? chip
        return family + " · " + core
    }
}

/// CPU share per process since the previous sample, from proc_pidinfo. Processes of
/// other users (WindowServer, kernel_task) are not readable without root and are skipped.
final class HeatSampler: @unchecked Sendable {
    // Touched only on the poller's serial queue.
    private var previous: [pid_t: UInt64] = [:]
    private var previousTime: UInt64 = 0
    private let timebase: (numer: UInt64, denom: UInt64) = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return (UInt64(info.numer), UInt64(max(1, info.denom)))
    }()

    func read() -> [HeatSource] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 32)
        let found = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        let now = mach_absolute_time()
        var times: [pid_t: UInt64] = [:]
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        for pid in pids.prefix(max(0, found)) where pid > 0 {
            guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size else { continue }
            // Mach ticks on Apple silicon; the timebase makes them nanoseconds.
            times[pid] = (info.pti_total_user + info.pti_total_system) * timebase.numer / timebase.denom
        }
        defer { previous = times; previousTime = now }
        let elapsed = Double((now - previousTime) * timebase.numer / timebase.denom)
        guard previousTime > 0, elapsed > 0 else { return [] }
        let busy = times.compactMap { pid, total -> (pid_t, Double)? in
            guard let before = previous[pid], total > before else { return nil }
            return (pid, Double(total - before) / elapsed * 100)
        }
        return busy.sorted { $0.1 > $1.1 }.prefix(3).map { pid, percent in
            var name = [CChar](repeating: 0, count: 256)
            proc_name(pid, &name, UInt32(name.count))
            return HeatSource(pid: pid, name: String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self),
                              percent: percent)
        }
    }
}
