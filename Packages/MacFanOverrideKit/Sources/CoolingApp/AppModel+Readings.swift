import CoolingCore
import Foundation

extension AppModel {
    /// Returns whether the reading differs from the last one.
    @discardableResult
    public func ingest(fans reading: FanReadings) -> Bool {
        guard fanReading != reading else { return false }
        fanReading = reading
        let shown = reading.valuesForDisplay(previousCount: fans.count)
        if fans != shown { fans = shown }
        return true
    }

    public func ingest(thermals reading: ThermalReadings) {
        render(reading, isSample: true)
        recordCPU()
    }

    public func ingest(drive reading: InternalDriveReading) {
        switch reading {
        case .measured(let sensor): driveSensor = sensor
        case .absent: driveSensor = nil
        case .stale: driveSensor = driveSensor?.missing
        }
        recordTemperature(driveSensor?.celsius, sensorID: "ssd.internal")
        render(lastThermalReading, isSample: false)
    }

    public func ingest(power reading: PowerReading) {
        power = reading
        let now = clock.uptime
        wattSamples.removeAll { $0.time < now - 10 }
        if let watts = reading.system { wattSamples.append((now, watts)) }
    }
    public func ingest(heat sources: [HeatSource]) { heat = sources }

    /// The status layout or language may have changed: restart the trend arrow and redraw the notes.
    func preferencesChanged() {
        if armedWarnAbove != prefs.warnAbove {
            armedWarnAbove = prefs.warnAbove
            hotWarned = false
            refreshNotificationPermission(ask: true)
        }
        if forecastSettings != (prefs.forecastEnabled, prefs.lookAheadMinutes) {
            forecastSettings = (prefs.forecastEnabled, prefs.lookAheadMinutes)
            forecast = ForecastTracker()
        }
        let layout = prefs.statusLayout
        if !layout.showsTrend || layout.sensorID != trendSensorID {
            trendSensorID = layout.showsTrend ? layout.sensorID : nil
            previousTemperature = sensors.first { $0.id == trendSensorID }?.celsius
            menuTrend = nil
        }
        render(lastThermalReading, isSample: false)
    }

    public var menuBarReading: MenuBarReading {
        prefs.menuBarReading(fans: fans, sensors: sensors, trend: menuTrend, profile: selected.displayName)
    }

    public var menuPreview: String { menuBarReading.title }

    private func render(_ reading: ThermalReadings, isSample: Bool) {
        lastThermalReading = reading
        sampledAt = nil
        switch reading {
        case let .values(samples, time):
            boardSensors = samples
            if samples.contains(where: { $0.celsius != nil }) { sampledAt = timeFormat.string(from: time) }
            thermalNote = samples.contains(where: { $0.celsius == nil }) || (driveSensor != nil && driveSensor?.celsius == nil)
                ? L("A dash means the reading is unavailable") : nil
        case .waiting:
            thermalNote = L("Reading sensors…")
        case .unsupported:
            boardSensors = []
            thermalNote = driveSensor == nil ? L("No verified sensors for this model") : nil
        case .stale:
            boardSensors = boardSensors.map(\.missing)
            thermalNote = L("Temperature readings are stale · waiting for sensors")
        }
        var shown = boardSensors
        if let driveSensor { shown.append(driveSensor) }
        if sensors != shown { sensors = shown }
        if isSample, let id = prefs.statusLayout.sensorID, id != "ssd.internal" {
            recordTemperature(boardSensors.first { $0.id == id }?.celsius, sensorID: id)
        }
    }

    private func recordTemperature(_ value: Double?, sensorID: String?) {
        guard prefs.statusLayout.showsTrend, let sensorID, sensorID == prefs.statusLayout.sensorID else { return }
        menuTrend = nil
        if let value, let previousTemperature, trendSensorID == sensorID {
            let change = value - previousTemperature
            if abs(change) >= 2 { menuTrend = change > 0 ? "↑" : "↓" }
        }
        previousTemperature = value
        trendSensorID = sensorID
    }
}
