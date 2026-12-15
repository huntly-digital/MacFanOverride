import CoolingApp
import SwiftUI
import CoolingCore

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.shell) private var shell
    @State private var askReset = false
    @State private var resetDone = false

    private var prefs: Bindable<AppPreferences> { Bindable(model.prefs) }

    private enum Anchor: String, CaseIterable { case menuBar, ai, general, alerts }

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                HStack {
                    Text(L("Settings")).font(.ui(17, .bold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    ForEach(Anchor.allCases, id: \.self) { anchor in
                        Chip(title: title(anchor), fill: Tone.control, height: 24) {
                            withAnimation { proxy.scrollTo(anchor, anchor: .top) }
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 8)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        group(.menuBar, top: 6) { menuBar }
                        group(.ai, top: 14) { adaptive }
                        group(.general, top: 14) { general }
                        group(.alerts, top: 14) { alerts }
                        HStack(spacing: 4) {
                            Text("MacFanOverride \(version) · " + L("Settings save instantly"))
                            Button(L("About…"), action: shell.about).buttonStyle(.plain).foregroundStyle(model.accent)
                        }
                        .font(.ui(11.5)).foregroundStyle(Tone.text3).padding(.top, 12).padding(.horizontal, 4)
                    }
                    .padding(.horizontal, 16).padding(.bottom, 16)
                }
            }
        }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }

    private func title(_ anchor: Anchor) -> String {
        switch anchor {
        case .menuBar: return L("Menu bar")
        case .ai: return "Adaptive"
        case .general: return L("General")
        case .alerts: return L("Alerts")
        }
    }

    private func group<Content: View>(_ anchor: Anchor, top: CGFloat, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionLabel(text: anchor == .ai ? "Adaptive · " + L("on-device") : title(anchor))
                .padding(.horizontal, 4).padding(.top, top).padding(.bottom, 6)
            VStack(spacing: 0) { content() }
                .padding(.horizontal, 12)
                .card(10)
        }
        .id(anchor)
    }

    // MARK: Rows

    private func row<Trailing: View>(_ label: String, first: Bool = false, @ViewBuilder _ trailing: () -> Trailing) -> some View {
        HStack(spacing: 10) {
            Text(label).font(.ui(13))
            Spacer()
            trailing()
        }
        .frame(minHeight: 36)
        .overlay(alignment: .top) { if !first { Rectangle().fill(Tone.separator).frame(height: 1) } }
    }

    private func toggleRow(_ label: String, _ isOn: Binding<Bool>, first: Bool = false) -> some View {
        row(label, first: first) { SwitchToggle(isOn: isOn, label: label) }
    }

    private func sliderRow(_ label: String, value: Binding<Int>, range: ClosedRange<Int>, text: String, first: Bool = false) -> some View {
        HStack(spacing: 12) {
            Text(label).font(.ui(13)).frame(width: 150, alignment: .leading)
            Slider(value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0.rounded()) }),
                   in: Double(range.lowerBound)...Double(range.upperBound), step: 1)
                .accessibilityLabel(label)
            Text(text).font(.ui(12.5)).monospacedDigit().frame(width: 64, alignment: .trailing)
        }
        .frame(minHeight: 36)
        .overlay(alignment: .top) { if !first { Rectangle().fill(Tone.separator).frame(height: 1) } }
    }

    // MARK: Menu bar

    private var layout: Binding<StatusLayout> { prefs.statusLayout }

    @ViewBuilder private var menuBar: some View {
        HStack(spacing: 14) {
            Spacer()
            HStack(spacing: 5) {
                if model.prefs.statusLayout.icon != .none || model.menuPreview.isEmpty {
                    Image(systemName: "fanblades.fill").font(.ui(12))
                        .foregroundStyle(model.prefs.statusLayout.icon == .color ? model.accent : Tone.text)
                }
                Text(model.menuPreview).monospacedDigit()
            }
            .font(.ui(12.5, .medium))
            .padding(.horizontal, 7).frame(height: 22)
            .background(Color.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 5))
            .foregroundStyle(Color.white)
            Text(Date.now.formatted(.dateTime.weekday(.abbreviated).hour().minute())).font(.ui(12.5)).foregroundStyle(Color(hex: "#C7C7CC"))
        }
        .padding(.horizontal, 10).frame(height: 30)
        .background(Color(hex: "#0E0E10"), in: RoundedRectangle(cornerRadius: 7))
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L("Menu bar preview"))
        row(L("Icon")) {
            Segmented(options: [(StatusIcon.color, L("Color")), (.mono, L("Mono")),
                                (.spin, L("Spinning")), (.none, L("None"))],
                      selection: layout.icon, height: 28, well: Tone.window, label: L("Icon style"))
        }
        row(L("Show")) {
            HStack(spacing: 4) {
                showChip(L("Temp"), model.prefs.statusLayout.sensorID != nil) {
                    layout.wrappedValue.sensorID = $0 ? (model.sensors.contains { $0.id == "cpu.average" } ? "cpu.average" : model.sensors.first?.id) : nil
                }
                showChip("RPM", model.prefs.statusLayout.fan != .none) { layout.wrappedValue.fan = $0 ? .all : .none }
                showChip("%", model.prefs.menuBarPercent) { model.prefs.menuBarPercent = $0 }
                showChip(L("Profile"), model.prefs.menuBarProfile) { model.prefs.menuBarProfile = $0 }
            }
        }
        row(L("Temperature sensor")) {
            Picker(L("Temperature sensor"), selection: Binding(
                get: { model.prefs.statusLayout.sensorID ?? "" },
                set: { layout.wrappedValue.sensorID = $0.isEmpty ? nil : $0 })) {
                Text(L("Don’t show")).tag("")
                ForEach(model.sensors, id: \.id) { Text($0.displayName).tag($0.id) }
            }
            .labelsHidden().frame(width: 200)
        }
        toggleRow(L("Temperature trend arrow"), layout.showsTrend)
        toggleRow(L("Show tenths of a degree"), layout.showTenths)
    }

    private func showChip(_ title: String, _ on: Bool, _ set: @escaping (Bool) -> Void) -> some View {
        Chip(title: title, selected: on, fill: on ? model.accent.opacity(0.25) : Tone.chip,
             foreground: on ? Tone.text : Tone.soft, height: 24) { set(!on) }
    }

    // MARK: Adaptive

    @ViewBuilder private var adaptive: some View {
        sliderRow(L("Target temperature"), value: prefs.adaptiveTarget, range: 60...76,
                  text: "\(model.prefs.adaptiveTarget)°", first: true)
        row(L("Scenarios")) {
            Button(L("Tune scenarios…")) {
                model.scenarioCard = model.prefs.scenarioID
                model.screen = .scenarios
            }
            .buttonStyle(FlatButtonStyle(fill: Tone.card2, height: 26, padding: 10, radius: 6, font: .ui(12.5)))
        }
        toggleRow(L("Forecast"), prefs.forecastEnabled)
        if model.prefs.forecastEnabled {
            sliderRow(L("Look-ahead"), value: prefs.lookAheadMinutes, range: 1...5,
                      text: "\(model.prefs.lookAheadMinutes) " + L("min"))
            row(L("Forecast accuracy")) {
                Text(model.forecastAccuracyText).font(.ui(12.5)).foregroundStyle(Tone.text2)
            }
        }
        sliderRow(L("Low battery threshold"), value: prefs.lowBatteryThreshold, range: 15...40,
                  text: "\(model.prefs.lowBatteryThreshold) %")
        toggleRow(L("Low Power Mode on low battery"), prefs.lowPowerOnLowBattery)
        toggleRow(L("Learn from my overrides"), prefs.learnPerApp)
        if model.prefs.learnPerApp {
            let stats = model.prefs.appStats.sorted { $0.value.seconds > $1.value.seconds }.prefix(6)
            if stats.isEmpty {
                Text(L("Nothing learned yet. Peaks are recorded while an app is in front."))
                    .font(.ui(11.5)).foregroundStyle(Tone.text2).frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                    .padding(.leading, 14)
                    .overlay(alignment: .top) { Rectangle().fill(Tone.separator).frame(height: 1) }
            }
            ForEach(Array(stats), id: \.key) { id, stat in appRow(id, stat) }
        }
        HStack(spacing: 8) {
            if askReset {
                Text(L("Clear all learned patterns?")).font(.ui(12.5))
                Button(L("Keep")) { askReset = false }
                    .buttonStyle(FlatButtonStyle(fill: Tone.chip, height: 24, padding: 9, radius: 6, font: .ui(12)))
                Button(L("Reset")) { model.resetLearning(); askReset = false; resetDone = true }
                    .buttonStyle(FlatButtonStyle(fill: Tone.danger, foreground: .white, height: 24, padding: 9, radius: 6, font: .ui(12, .semibold)))
            } else {
                Button(L("Reset learning…")) { askReset = true }
                    .buttonStyle(.plain).font(.ui(12.5)).foregroundStyle(Tone.dangerText)
            }
            Spacer()
            if !askReset {
                Text(resetDone ? L("Reset — patterns rebuild as you work")
                               : L("Nothing leaves this Mac"))
                    .font(.ui(11.5)).foregroundStyle(Tone.text3)
            }
        }
        .frame(minHeight: 36)
        .overlay(alignment: .top) { Rectangle().fill(Tone.separator).frame(height: 1) }
    }

    private func appRow(_ id: String, _ stat: AppStat) -> some View {
        let palette = ["#147EFB", "#E87D0D", "#2D8CFF", "#1F9BD8", "#BF5AF2", "#30B0C7"]
        let tile = Color(hex: palette[id.unicodeScalars.reduce(0) { $0 + Int($1.value) } % palette.count])
        let minutes = Int(stat.seconds / 60)
        let learned = minutes < 5 ? L("No pattern yet")
            : L("Peaks around \(Int(stat.peak.rounded()))° · \(minutes) min")
        return HStack(spacing: 10) {
            Text(String(stat.name.prefix(1))).font(.ui(11, .bold)).foregroundStyle(.white)
                .frame(width: 20, height: 20).background(tile, in: RoundedRectangle(cornerRadius: 5))
                .accessibilityHidden(true)
            Text(stat.name).font(.ui(12.5)).lineLimit(1).frame(width: 110, alignment: .leading)
            Text(learned).font(.ui(11.5)).foregroundStyle(Tone.text2).lineLimit(1)
            Spacer()
            Picker(L("Scenario for \(stat.name)"), selection: Binding(
                get: { model.prefs.appScenarios[id] ?? "" },
                set: { var map = model.prefs.appScenarios; map[id] = $0.isEmpty ? nil : $0; model.prefs.appScenarios = map })) {
                Text(L("Let Auto decide")).tag("")
                ForEach(model.scenarios) { Text($0.displayName).tag($0.id) }
            }
            .labelsHidden().fixedSize()
        }
        .padding(.leading, 14).frame(minHeight: 36)
        .overlay(alignment: .top) { Rectangle().fill(Tone.separator).frame(height: 1) }
    }

    // MARK: General

    @ViewBuilder private var general: some View {
        row(L("App language"), first: true) {
            Picker(L("App language"), selection: prefs.language) {
                Text(L("System")).tag(AppLanguage.system)
                Text("English").tag(AppLanguage.english)
                Text("Русский").tag(AppLanguage.russian)
            }
            .labelsHidden().frame(width: 160)
        }
        row(L("Temperature units")) {
            Segmented(options: [(TemperatureUnit.celsius, "°C"), (.fahrenheit, "°F")], selection: prefs.unit,
                      height: 28, well: Tone.window, label: L("Temperature units"))
        }
        row(L("Theme")) {
            Segmented(options: AppTheme.allCases.map { ($0, $0.name) }, selection: prefs.theme,
                      height: 28, well: Tone.window, label: L("Theme"))
        }
        row(L("Accent color")) {
            HStack(spacing: 8) {
                ForEach(AppPreferences.accents, id: \.self) { hex in
                    let on = model.prefs.accentHex == hex
                    Button { model.prefs.accentHex = hex } label: {
                        Circle().fill(Color(hex: hex)).frame(width: 18, height: 18)
                            .padding(2).overlay(Circle().strokeBorder(on ? Tone.text : .clear, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(hex)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        toggleRow(L("Show tenths in the sensor table"), prefs.preciseTemperatures)
        toggleRow(L("Launch at login"), Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
        toggleRow(L("Show app in Dock"), prefs.showInDock)
    }

    // MARK: Alerts

    @ViewBuilder private var alerts: some View {
        sliderRow(L("Warn above"), value: prefs.warnAbove, range: 70...100,
                  text: "\(model.prefs.warnAbove)°", first: true)
        toggleRow(L("When a preset switches on automatically"), prefs.alertAutoSwitch)
        toggleRow(L("If a fan stops responding"), prefs.alertFanFailure)
        if model.notificationsBlocked {
            row(L("Notifications are off for MacFanOverride in System Settings")) {
                Button(L("Turn On")) {
                    let id = Bundle.main.bundleIdentifier ?? ""
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)")!)
                }
                .buttonStyle(FlatButtonStyle(fill: Tone.chip, height: 24, padding: 9, radius: 6, font: .ui(12)))
            }
        }
    }
}
