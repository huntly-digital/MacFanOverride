import CoolingApp
import SwiftUI
import CoolingCore

enum SettingsTab: String, CaseIterable { case menuBar, adaptive, general, alerts }

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.shell) private var shell
    @AppStorage("settingsTab") private var tab: SettingsTab = .menuBar
    @State private var askReset = false
    @State private var resetDone = false

    private var prefs: Bindable<AppPreferences> { Bindable(model.prefs) }

    var body: some View {
        VStack(spacing: 0) {
            // The header is a pinned section header, so it shares the cards' width even when a legacy scroller shows.
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                    Section {
                        VStack(alignment: .leading, spacing: 20) {
                            switch tab {
                            case .menuBar: menuBar
                            case .adaptive: adaptive
                            case .general: general
                            case .alerts: alerts
                            }
                        }
                        .column().padding(.top, 2).padding(.bottom, 20)
                    } header: {
                        HStack(spacing: 12) {
                            Text(L("Settings")).font(.ui(17, .bold)).accessibilityAddTraits(.isHeader)
                            Spacer()
                            Segmented(options: SettingsTab.allCases.map { ($0, title($0)) }, selection: $tab,
                                      height: 28, well: Tone.control, label: L("Settings"))
                        }
                        .column().padding(.top, 14).padding(.bottom, 12)
                        .background(Tone.window)
                    }
                }
            }
            HStack(spacing: 4) {
                Text("MacFanOverride \(version) · " + L("Settings save instantly"))
                Button(L("About…"), action: shell.about).buttonStyle(.plain).foregroundStyle(model.accent)
            }
            .font(.ui(11.5)).foregroundStyle(Tone.text3)
            .frame(maxWidth: .infinity).frame(height: 34)
            .overlay(alignment: .top) { Rectangle().fill(Tone.separator).frame(height: 1) }
        }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }

    private func title(_ tab: SettingsTab) -> String {
        switch tab {
        case .menuBar: return L("Menu bar")
        case .adaptive: return "Adaptive"
        case .general: return L("General")
        case .alerts: return L("Alerts")
        }
    }

    // MARK: Building blocks

    /// A titled card: section label above, rows inside, an optional caption below.
    private func group<Content: View, Accessory: View>(_ title: String, note: String? = nil,
                                                       @ViewBuilder accessory: () -> Accessory,
                                                       @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                SectionLabel(text: title).accessibilityAddTraits(.isHeader)
                Spacer()
                accessory()
            }
            .frame(minHeight: 18).padding(.horizontal, 4)
            VStack(spacing: 0) { content() }
                .padding(.horizontal, 14)
                .card(10)
            if let note {
                Text(note).font(.ui(11.5)).foregroundStyle(Tone.text3).padding(.horizontal, 4)
            }
        }
    }

    private func group<Content: View>(_ title: String, note: String? = nil, @ViewBuilder _ content: () -> Content) -> some View {
        group(title, note: note, accessory: { EmptyView() }, content)
    }

    private func row<Trailing: View>(_ label: String, first: Bool = false, @ViewBuilder _ trailing: () -> Trailing) -> some View {
        HStack(spacing: 10) {
            Text(label).font(.ui(13))
            Spacer()
            trailing()
        }
        .frame(minHeight: 40)
        .separator(!first)
    }

    private func toggleRow(_ label: String, _ isOn: Binding<Bool>, first: Bool = false) -> some View {
        row(label, first: first) { SwitchToggle(isOn: isOn, label: label) }
    }

    /// Label and value on one line, the slider below; no `step:`, so macOS draws no tick marks.
    private func sliderRow(_ label: String, value: Binding<Int>, range: ClosedRange<Int>,
                           format: (Int) -> String, first: Bool = false) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(label).font(.ui(13))
                Spacer()
                Text(format(value.wrappedValue)).font(.ui(13, .semibold)).monospacedDigit()
            }
            HStack(spacing: 10) {
                Text(format(range.lowerBound))
                Slider(value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0.rounded()) }),
                       in: Double(range.lowerBound)...Double(range.upperBound))
                    .tint(model.accent)
                    .accessibilityLabel(label)
                    .accessibilityValue(format(value.wrappedValue))
                Text(format(range.upperBound))
            }
            .font(.ui(11)).monospacedDigit().foregroundStyle(Tone.text3)
        }
        .padding(.vertical, 10)
        .separator(!first)
    }

    // MARK: Menu bar

    private var layout: Binding<StatusLayout> { prefs.statusLayout }

    @ViewBuilder private var menuBar: some View {
        group(L("Appearance")) {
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
            .padding(.horizontal, 10).frame(height: 32)
            .background(Color(hex: "#0E0E10"), in: RoundedRectangle(cornerRadius: 7))
            .padding(.vertical, 12)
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
        }
        group(L("Temperature")) {
            row(L("Temperature sensor"), first: true) {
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
    }

    private func showChip(_ title: String, _ on: Bool, _ set: @escaping (Bool) -> Void) -> some View {
        Chip(title: title, selected: on, fill: on ? model.accent.opacity(0.25) : Tone.chip,
             foreground: on ? Tone.text : Tone.soft, height: 26) { set(!on) }
    }

    // MARK: Adaptive

    @ViewBuilder private var adaptive: some View {
        group(L("Cooling")) {
            sliderRow(L("Target temperature"), value: prefs.adaptiveTarget, range: 60...76,
                      format: { "\($0)°" }, first: true)
            row(L("Scenarios")) {
                Button(L("Tune scenarios…")) {
                    model.scenarioCard = model.prefs.scenarioID
                    model.screen = .scenarios
                }
                .buttonStyle(FlatButtonStyle(fill: Tone.card2, height: 26, padding: 10, radius: 6, font: .ui(12.5)))
            }
        }
        group(L("Forecast")) {
            toggleRow(L("Forecast"), prefs.forecastEnabled, first: true)
            if model.prefs.forecastEnabled {
                sliderRow(L("Look-ahead"), value: prefs.lookAheadMinutes, range: 1...5,
                          format: { "\($0) " + L("min") })
                row(L("Forecast accuracy")) {
                    Text(model.forecastAccuracyText).font(.ui(12.5)).foregroundStyle(Tone.text2)
                }
            }
        }
        group(L("Battery")) {
            sliderRow(L("Low battery threshold"), value: prefs.lowBatteryThreshold, range: 15...40,
                      format: { "\($0) %" }, first: true)
            toggleRow(L("Low Power Mode on low battery"), prefs.lowPowerOnLowBattery)
        }
        group(L("Apps"), note: resetDone ? L("Reset — patterns rebuild as you work") : L("Nothing leaves this Mac")) {
            if askReset {
                Text(L("Clear all learned patterns?")).font(.ui(12))
                Button(L("Keep")) { askReset = false }
                    .buttonStyle(FlatButtonStyle(fill: Tone.chip, height: 22, padding: 9, radius: 6, font: .ui(12)))
                Button(L("Reset")) { model.resetLearning(); askReset = false; resetDone = true }
                    .buttonStyle(FlatButtonStyle(fill: Tone.danger, foreground: .white, height: 22, padding: 9, radius: 6, font: .ui(12, .semibold)))
            } else {
                Button(L("Reset learning…")) { askReset = true }
                    .buttonStyle(.plain).font(.ui(12)).foregroundStyle(Tone.dangerText)
            }
        } _: {
            toggleRow(L("Learn from my overrides"), prefs.learnPerApp, first: true)
            if model.prefs.learnPerApp {
                let stats = model.prefs.appStats.sorted { $0.value.seconds > $1.value.seconds }.prefix(6)
                if stats.isEmpty {
                    Text(L("Nothing learned yet. Peaks are recorded while an app is in front."))
                        .font(.ui(12)).foregroundStyle(Tone.text2)
                        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                        .separator()
                }
                ForEach(Array(stats), id: \.key) { id, stat in appRow(id, stat) }
            }
        }
    }

    private func appRow(_ id: String, _ stat: AppStat) -> some View {
        let palette = ["#147EFB", "#E87D0D", "#2D8CFF", "#1F9BD8", "#BF5AF2", "#30B0C7"]
        let tile = Color(hex: palette[id.unicodeScalars.reduce(0) { $0 + Int($1.value) } % palette.count])
        let minutes = Int(stat.seconds / 60)
        let learned = minutes < 5 ? L("No pattern yet")
            : L("Peaks around \(Int(stat.peak.rounded()))° · \(minutes) min")
        return HStack(spacing: 10) {
            Text(String(stat.name.prefix(1))).font(.ui(11, .bold)).foregroundStyle(.white)
                .frame(width: 22, height: 22).background(tile, in: RoundedRectangle(cornerRadius: 6))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(stat.name).font(.ui(13)).lineLimit(1)
                Text(learned).font(.ui(11)).foregroundStyle(Tone.text2).lineLimit(1)
            }
            Spacer()
            Picker(L("Scenario for \(stat.name)"), selection: Binding(
                get: { model.prefs.appScenarios[id] ?? "" },
                set: { var map = model.prefs.appScenarios; map[id] = $0.isEmpty ? nil : $0; model.prefs.appScenarios = map })) {
                Text(L("Let Auto decide")).tag("")
                ForEach(model.scenarios) { Text($0.displayName).tag($0.id) }
            }
            .labelsHidden().fixedSize()
        }
        .frame(minHeight: 46)
        .separator()
    }

    // MARK: General

    @ViewBuilder private var general: some View {
        group(L("Language and units")) {
            row(L("App language"), first: true) {
                Picker(L("App language"), selection: prefs.language) {
                    Text(L("System")).tag(AppLanguage.system)
                    Text("English").tag(AppLanguage.english)
                    Text("Русский").tag(AppLanguage.russian)
                }
                .labelsHidden().fixedSize()
            }
            row(L("Temperature units")) {
                Segmented(options: [(TemperatureUnit.celsius, "°C"), (.fahrenheit, "°F")], selection: prefs.unit,
                          height: 28, well: Tone.window, label: L("Temperature units"))
            }
        }
        group(L("Appearance")) {
            row(L("Theme"), first: true) {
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
        }
        group(L("System")) {
            toggleRow(L("Launch at login"), Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }), first: true)
            toggleRow(L("Show app in Dock"), prefs.showInDock)
        }
    }

    // MARK: Alerts

    @ViewBuilder private var alerts: some View {
        group(L("Temperature")) {
            sliderRow(L("Warn above"), value: prefs.warnAbove, range: 70...100, format: { "\($0)°" }, first: true)
        }
        group(L("Notifications")) {
            toggleRow(L("When a preset switches on automatically"), prefs.alertAutoSwitch, first: true)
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
}

private extension View {
    /// The settings column: capped width, centred, with side margins.
    func column() -> some View { frame(maxWidth: 680).frame(maxWidth: .infinity).padding(.horizontal, 20) }

    func separator(_ shown: Bool = true) -> some View {
        overlay(alignment: .top) { if shown { Rectangle().fill(Tone.separator).frame(height: 1) } }
    }
}
