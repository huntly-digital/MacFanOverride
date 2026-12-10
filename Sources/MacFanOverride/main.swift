import AppKit

let arguments = CommandLine.arguments.dropFirst()
if arguments.elementsEqual(["--helper-status"]) {
    let service = CoolingClient.service
    switch service.status {
    case .notRegistered: print("notRegistered"); exit(2)
    case .requiresApproval: print("requiresApproval"); exit(2)
    case .notFound: print("notFound"); exit(2)
    case .enabled: break
    @unknown default: print("unknown"); exit(2)
    }
    let client = CoolingClient()
    Task {
        do {
            let reply = try await client.status()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            print(String(decoding: try encoder.encode(reply), as: UTF8.self))
            client.disconnect()
            exit(0)
        } catch {
            print(error.localizedDescription)
            exit(1)
        }
    }
    dispatchMain()
}
if arguments.elementsEqual(["--sample"]) {
    let snapshot = FanReadings.readHardware()
    print(snapshot.title(previousCount: 0))
    if case .values(let values) = snapshot, values.allSatisfy({ $0.actual != nil }) { exit(0) }
    exit(1)
}

if arguments.elementsEqual(["--telemetry"]) {
    let fans = FanReadings.readHardware()
    let temperatures = ThermalReadings.readHardware()
    let drive = InternalDriveReading.readHardware()
    print(fans.title(previousCount: 0))
    if case let .values(values) = fans {
        for (index, fan) in values.enumerated() { print(fan.menuTitle(index: index)) }
    }
    if let note = fans.note { print(note) }
    if case let .values(samples, time) = temperatures {
        print(L("Температуры · ", "Temperatures · ") + ISO8601DateFormatter().string(from: time))
        for sensor in samples { print(sensor.menuTitle) }
        if case .measured(let disk) = drive { print(disk.menuTitle) }
        if fans.note == nil, samples.contains(where: { $0.celsius != nil }) { exit(0) }
    } else {
        if case .measured(let disk) = drive { print(disk.menuTitle) }
        else { print(L("Для этой модели пока нет проверенных датчиков", "No verified sensors for this model")) }
    }
    exit(1)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let monitor: Monitor
#if DEBUG
    let thermal = arguments.elementsEqual(["--smoke-thermal"])
    if thermal || arguments.elementsEqual(["--smoke-stall"]) {
        let smoke = SmokeCheck(thermal: thermal)
        monitor = Monitor(reader: { smoke.read() }, thermalReader: { smoke.readThermals() }, driveReader: { .absent },
                          preferences: smoke.preferences)
        smoke.schedule(for: monitor)
    } else {
        monitor = Monitor()
        // Opens the menu bar popover after launch, for visual checks.
        if arguments.elementsEqual(["--show-popover"]) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { MainActor.assumeIsolated { monitor.showStatusPopover() } }
        }
        if arguments.count == 2, arguments.first == "--snapshot", let dir = arguments.last {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                await monitor.saveSnapshots(to: URL(filePath: dir))
                NSApp.terminate(nil)
            }
        }
    }
#else
    monitor = Monitor()
#endif
    app.delegate = monitor
    withExtendedLifetime(monitor) { app.run() }
}
