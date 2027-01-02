import Darwin
import Foundation
import IOKit.ps
import os
import CoolingContract

struct MacCoolingIO: CoolingIO {
    private static func hostValue(_ name: String) -> String? {
        var bytes = [CChar](repeating: 0, count: 64)
        var length = bytes.count
        guard sysctlbyname(name, &bytes, &length, nil, 0) == 0 else { return nil }
        return String(decoding: bytes.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }

    private static let host = hostValue("hw.model").map {
        CheckedMac(model: $0, macOS: ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
    }
    var mac: CheckedMac? { Self.host }
    // Verified on 27.2.1 (26B131). Point updates keep the SMC protocol; each session still checks that fans obey and return to Auto.
    // Any other Mac has to pass the fan check first; the engine writes nothing before it.
    var supportsPairedControl: Bool { mac == CheckedMac(model: "Mac15,7", macOS: 27) }

    func snapshot() throws -> CoolingSnapshot {
        #if !arch(arm64)
        throw CoolingFailure.reason("Fan control needs a Mac with Apple Silicon.")
        #else
        var raw = [MFControlFan](repeating: MFControlFan(), count: 2), flag: Int32 = -1
        let count = Int(MFControlRead(&raw, &flag))
        guard count >= 0 else { throw CoolingFailure.reason("Could not read the full AppleSMC profile.") }
        guard count > 0 else { throw CoolingFailure.reason("This Mac has no fans.") }
        guard count <= raw.count else { throw CoolingFailure.reason("Macs with more than two fans are not supported.") }
        return CoolingSnapshot(fans: raw.prefix(count).enumerated().map { i, f in
            CoolingFan(index: i, mode: Int(f.mode), target: Int(f.target), actual: Int(f.actual),
                       minimum: Int(f.minimum), maximum: Int(f.maximum))
        }, diagnostic: flag == 1, hasFlag: flag >= 0)
        #endif
    }

    func hasCompetitor() -> Bool { MFCompetingApp() }
    func manual(_ i: Int, diagnostic: Bool) -> Bool { MFControlManual(Int32(clamping: i), diagnostic) }
    func target(_ i: Int, _ rpm: Int, diagnostic: Bool) -> Bool {
        MFControlTarget(Int32(clamping: i), Int32(clamping: rpm), diagnostic)
    }
    func auto(_ i: Int, diagnostic: Bool) -> Bool { MFControlAuto(Int32(clamping: i), diagnostic) }
    func setDiagnostic(_ enabled: Bool) -> Bool { MFSetDiagnostic(enabled) }
    func thermalLevel() -> CoolingThermal {
        let sensors: CoolingThermal
        var level = MFThermalLevel()
        if level < 0 {
            // One failed die read ended whole sessions: a second read on a fresh connection decides.
            level = MFThermalLevel()
        }
        switch level {
        case 0: sensors = .normal
        case 1: sensors = .hot
        case 2: sensors = .critical
        default: return .invalid
        }
        switch ProcessInfo.processInfo.thermalState {
        case .nominal, .fair: return sensors
        case .serious: return sensors == .critical ? .critical : .hot
        default: return .critical
        }
    }

    var heat: String {
        var celsius = 0.0
        let zone = String(cString: MFHottestZone(&celsius))
        return zone + " \(Int(celsius.rounded())) °C, macOS thermal state \(ProcessInfo.processInfo.thermalState.rawValue)"
    }

    private static let log = Logger(subsystem: coolingAppID, category: "helper")
    func record(_ event: String) { Self.log.notice("\(event, privacy: .public)") }
}

struct PmsetLowPowerSwitch: LowPowerSwitch {
    var isOn: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }

    var onAdapter: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
        return (source as String) == kIOPSACPowerValue
    }

    // Fixed executable and arguments: nothing from the request reaches the command line.
    func set(_ on: Bool) -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        task.arguments = ["-b", "lowpowermode", on ? "1" : "0"]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        task.terminationHandler = { _ in done.signal() }
        do { try task.run() } catch { return false }
        // A hung pmset must not reach the 7 s watchdog; a failed revert keeps the flag and is retried.
        guard done.wait(timeout: .now() + 2) == .success else { task.terminate(); return false }
        return task.terminationStatus == 0
    }
}

struct DiskCoolingJournal: CoolingJournal {
    private let dir = URL(fileURLWithPath: "/var/db/com.huntlydigital.mac-fan-override", isDirectory: true)
    private var file: URL { dir.appendingPathComponent("lease.json") }
    private var lowPowerFile: URL { dir.appendingPathComponent("lowpower") }
    private var declinedFile: URL { dir.appendingPathComponent("lowpower-declined") }
    private var checkFile: URL { dir.appendingPathComponent("fan-check.json") }

    private func directory(create: Bool) throws -> Bool {
        var info = stat()
        if lstat(dir.path, &info) != 0 {
            guard errno == ENOENT else { throw POSIXError(.EACCES) }
            if !create { return false }
            guard mkdir(dir.path, 0o700) == 0 || errno == EEXIST else { throw POSIXError(.EACCES) }
            guard lstat(dir.path, &info) == 0 else { throw POSIXError(.EACCES) }
        }
        guard (info.st_mode & S_IFMT) == S_IFDIR, info.st_uid == 0,
              (info.st_mode & 0o077) == 0 else { throw POSIXError(.EACCES) }
        return true
    }

    private func read(_ file: URL) throws -> Data? {
        guard try directory(create: false) else { return nil }
        var info = stat()
        guard lstat(file.path, &info) == 0 else {
            if errno == ENOENT { return nil }
            throw POSIXError(.EACCES)
        }
        guard info.st_uid == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size < 64_000 else {
            throw POSIXError(.EACCES)
        }
        return try Data(contentsOf: file)
    }

    private func write(_ data: Data, to file: URL) throws {
        try data.write(to: file, options: .atomic)
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        defer { close(fd) }
        guard fsync(fd) == 0 else { throw POSIXError(.EIO) }
    }

    func load() throws -> [Int: CoolingClaim] {
        try read(file).map { try JSONDecoder().decode([Int: CoolingClaim].self, from: $0) } ?? [:]
    }

    func save(_ records: [Int: CoolingClaim]) throws {
        guard try directory(create: !records.isEmpty) else { return }
        if records.isEmpty {
            guard unlink(file.path) == 0 || errno == ENOENT else { throw POSIXError(.EIO) }
        } else {
            try write(JSONEncoder().encode(records), to: file)
        }
        try syncDirectory()
    }

    // An unreadable record only means that the check has to run again.
    func loadCheck() -> CheckedMac? {
        (try? read(checkFile)).flatMap { try? JSONDecoder().decode(CheckedMac.self, from: $0) }
    }

    func saveCheck(_ mac: CheckedMac) throws {
        guard try directory(create: true) else { return }
        try write(JSONEncoder().encode(mac), to: checkFile)
        try syncDirectory()
    }

    private func syncDirectory() throws {
        let fd = open(dir.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        defer { close(fd) }
        guard fsync(fd) == 0 else { throw POSIXError(.EIO) }
    }

    func loadLowPowerOwned() -> Bool { marker(lowPowerFile) }
    func saveLowPowerOwned(_ owned: Bool) throws { try setMarker(lowPowerFile, owned) }
    func loadLowPowerDeclined() -> Bool { marker(declinedFile) }
    func saveLowPowerDeclined(_ declined: Bool) throws { try setMarker(declinedFile, declined) }

    // The marker's existence is the record; the directory is root-only, so nobody else can plant it.
    private func marker(_ file: URL) -> Bool {
        var info = stat()
        return (try? directory(create: false)) == true && lstat(file.path, &info) == 0
    }

    private func setMarker(_ file: URL, _ present: Bool) throws {
        guard try directory(create: present) else { return }
        if present {
            try Data().write(to: file, options: .atomic)
        } else {
            guard unlink(file.path) == 0 || errno == ENOENT else { throw POSIXError(.EIO) }
        }
        try syncDirectory()
    }
}
