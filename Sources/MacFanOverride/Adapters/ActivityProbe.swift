import AppKit
import CoolingCore
import CoreAudio
import IOKit.ps

extension Activity {
    /// `front` is the last app the user worked in other than MacFanOverride.
    @MainActor static func current(front: NSRunningApplication?) -> Activity {
        var a = Activity()
        a.running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        a.appID = front?.bundleIdentifier
        a.appName = front?.localizedName
        if let url = front?.bundleURL, let category = Bundle(url: url)?.infoDictionary?["LSApplicationCategoryType"] as? String {
            a.gameInFront = category.contains("games")
        }
        if let pid = front?.processIdentifier, front?.isActive == true { a.fullScreen = coversScreen(pid: pid) }
        let hour = Calendar.current.component(.hour, from: Date())
        a.night = hour >= 22 || hour < 8
        let source = IOPSCopyPowerSourcesInfo()?.takeRetainedValue()
        a.onBattery = source.flatMap { IOPSGetProvidingPowerSourceType($0)?.takeUnretainedValue() as String? } == kIOPSBatteryPowerValue
        a.microphone = microphoneInUse()
        a.batteryPercent = source.flatMap(batteryPercent)
        return a
    }

    private static func batteryPercent(_ source: CFTypeRef) -> Int? {
        let list = IOPSCopyPowerSourcesList(source)?.takeRetainedValue() as? [CFTypeRef] ?? []
        for item in list {
            guard let d = IOPSGetPowerSourceDescription(source, item)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let now = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            return Swift.min(100, now * 100 / max)
        }
        return nil
    }

    /// A normal-layer window of the app that is as large as a screen. Window bounds need no screen-recording permission.
    @MainActor private static func coversScreen(pid: pid_t) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        let screens = NSScreen.screens.map(\.frame.size)
        return list.contains { info in
            guard info[kCGWindowOwnerPID as String] as? pid_t == pid, info[kCGWindowLayer as String] as? Int == 0,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds) else { return false }
            return screens.contains { $0.width == rect.width && $0.height == rect.height }
        }
    }

    private static func microphoneInUse() -> Bool {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != 0 else { return false }
        var running = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        address.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running) == noErr && running != 0
    }
}
