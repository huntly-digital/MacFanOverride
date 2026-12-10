import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var askReset = false
    @State private var resetDone = false

    private enum Anchor: String, CaseIterable { case menuBar, ai, general, alerts }

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                HStack {
                    Text(L("Настройки", "Settings")).font(.ui(17, .bold)).accessibilityAddTraits(.isHeader)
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
                            Text("MacFanOverride \(version) · " + L("Настройки сохраняются сразу", "Settings save instantly"))
                            Button(L("О программе…", "About…"), action: model.onAbout).buttonStyle(.plain).foregroundStyle(model.accent)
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
        case .menuBar: return L("Строка меню", "Menu bar")
        case .ai: return "Adaptive AI"
        case .general: return L("Основные", "General")
        case .alerts: return L("Оповещения", "Alerts")
        }
    }

    private func group<Content: View>(_ anchor: Anchor, top: CGFloat, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionLabel(text: anchor == .ai ? "Adaptive AI · " + L("на устройстве", "on-device") : title(anchor))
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

    private var layout: Binding<StatusLayout> { model.pref(\.statusLayout) }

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
        .accessibilityLabel(L("Предпросмотр строки меню", "Menu bar preview"))
        row(L("Значок", "Icon")) {
            Segmented(options: [(StatusIcon.color, L("Цветной", "Color")), (.mono, L("Моно", "Mono")),
                                (.spin, L("Вращается", "Spinning")), (.none, L("Нет", "None"))],
                      selection: layout.icon, height: 28, well: Tone.window, label: L("Стиль значка", "Icon style"))
        }
        row(L("Показывать", "Show")) {
            HStack(spacing: 4) {
                showChip(L("Темп.", "Temp"), model.prefs.statusLayout.sensorID != nil) {
                    layout.wrappedValue.sensorID = $0 ? (model.sensors.contains { $0.id == "cpu.average" } ? "cpu.average" : model.sensors.first?.id) : nil
                }
                showChip("RPM", model.prefs.statusLayout.fan != .none) { layout.wrappedValue.fan = $0 ? .all : .none }
                showChip("%", model.prefs.menuBarPercent) { model.pref(\.menuBarPercent).wrappedValue = $0 }
                showChip(L("Профиль", "Profile"), model.prefs.menuBarProfile) { model.pref(\.menuBarProfile).wrappedValue = $0 }
            }
        }
        row(L("Датчик температуры", "Temperature sensor")) {
            Picker(L("Датчик температуры", "Temperature sensor"), selection: Binding(
                get: { model.prefs.statusLayout.sensorID ?? "" },
                set: { layout.wrappedValue.sensorID = $0.isEmpty ? nil : $0 })) {
                Text(L("Не показывать", "Don’t show")).tag("")
                ForEach(model.sensors, id: \.id) { Text($0.displayName).tag($0.id) }
            }
            .labelsHidden().frame(width: 200)
        }
        toggleRow(L("Стрелка тренда температуры", "Temperature trend arrow"), layout.showsTrend)
        toggleRow(L("Десятые доли градуса", "Show tenths of a degree"), layout.showTenths)
    }

    private func showChip(_ title: String, _ on: Bool, _ set: @escaping (Bool) -> Void) -> some View {
        Chip(title: title, selected: on, fill: on ? model.accent.opacity(0.25) : Tone.chip,
             foreground: on ? Tone.text : Tone.soft, height: 24) { set(!on) }
    }

    // MARK: Adaptive AI

    @ViewBuilder private var adaptive: some View {
        row(L("Сценарии", "Scenarios"), first: true) {
            Button(L("Настроить сценарии…", "Tune scenarios…")) {
                model.scenarioCard = model.prefs.scenarioID
                model.screen = .scenarios
            }
            .buttonStyle(FlatButtonStyle(fill: Tone.card2, height: 26, padding: 10, radius: 6, font: .ui(12.5)))
        }
        sliderRow(L("Прогноз вперёд", "Look-ahead"), value: model.pref(\.lookAheadMinutes), range: 1...5,
                  text: "\(model.prefs.lookAheadMinutes) " + L("мин", "min"))
        toggleRow(L("Учиться на моих переключениях", "Learn from my overrides"), model.pref(\.learnPerApp))
        if model.prefs.learnPerApp {
            let stats = model.prefs.appStats.sorted { $0.value.seconds > $1.value.seconds }.prefix(6)
            if stats.isEmpty {
                Text(L("Пока нет данных. Пики запоминаются, пока приложение активно.", "Nothing learned yet. Peaks are recorded while an app is in front."))
                    .font(.ui(11.5)).foregroundStyle(Tone.text2).frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                    .padding(.leading, 14)
                    .overlay(alignment: .top) { Rectangle().fill(Tone.separator).frame(height: 1) }
            }
            ForEach(Array(stats), id: \.key) { id, stat in appRow(id, stat) }
        }
        HStack(spacing: 8) {
            if askReset {
                Text(L("Стереть все выученные шаблоны?", "Clear all learned patterns?")).font(.ui(12.5))
                Button(L("Оставить", "Keep")) { askReset = false }
                    .buttonStyle(FlatButtonStyle(fill: Tone.chip, height: 24, padding: 9, radius: 6, font: .ui(12)))
                Button(L("Сбросить", "Reset")) { model.onResetLearning(); askReset = false; resetDone = true }
                    .buttonStyle(FlatButtonStyle(fill: Tone.danger, foreground: .white, height: 24, padding: 9, radius: 6, font: .ui(12, .semibold)))
            } else {
                Button(L("Сбросить обучение…", "Reset learning…")) { askReset = true }
                    .buttonStyle(.plain).font(.ui(12.5)).foregroundStyle(Tone.dangerText)
            }
            Spacer()
            if !askReset {
                Text(resetDone ? L("Сброшено — шаблоны соберутся заново", "Reset — patterns rebuild as you work")
                               : L("Ничего не покидает этот Mac", "Nothing leaves this Mac"))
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
        let learned = minutes < 5 ? L("Пока без закономерности", "No pattern yet")
            : L("Пик около \(Int(stat.peak.rounded()))° · \(minutes) мин", "Peaks around \(Int(stat.peak.rounded()))° · \(minutes) min")
        return HStack(spacing: 10) {
            Text(String(stat.name.prefix(1))).font(.ui(11, .bold)).foregroundStyle(.white)
                .frame(width: 20, height: 20).background(tile, in: RoundedRectangle(cornerRadius: 5))
                .accessibilityHidden(true)
            Text(stat.name).font(.ui(12.5)).lineLimit(1).frame(width: 110, alignment: .leading)
            Text(learned).font(.ui(11.5)).foregroundStyle(Tone.text2).lineLimit(1)
            Spacer()
            Picker(L("Сценарий для ", "Scenario for ") + stat.name, selection: Binding(
                get: { model.prefs.appScenarios[id] ?? "" },
                set: { var map = model.prefs.appScenarios; map[id] = $0.isEmpty ? nil : $0; model.pref(\.appScenarios).wrappedValue = map })) {
                Text(L("Решает Auto", "Let Auto decide")).tag("")
                ForEach(model.scenarios) { Text($0.displayName).tag($0.id) }
            }
            .labelsHidden().fixedSize()
        }
        .padding(.leading, 14).frame(minHeight: 36)
        .overlay(alignment: .top) { Rectangle().fill(Tone.separator).frame(height: 1) }
    }

    // MARK: General

    @ViewBuilder private var general: some View {
        row(L("Язык приложения", "App language"), first: true) {
            Picker(L("Язык приложения", "App language"), selection: model.pref(\.language)) {
                Text(L("Как в системе", "System")).tag(AppLanguage.system)
                Text("English").tag(AppLanguage.english)
                Text("Русский").tag(AppLanguage.russian)
            }
            .labelsHidden().frame(width: 160)
        }
        row(L("Единицы температуры", "Temperature units")) {
            Segmented(options: [(TemperatureUnit.celsius, "°C"), (.fahrenheit, "°F")], selection: model.pref(\.unit),
                      height: 28, well: Tone.window, label: L("Единицы температуры", "Temperature units"))
        }
        row(L("Тема", "Theme")) {
            Segmented(options: AppTheme.allCases.map { ($0, $0.name) }, selection: model.pref(\.theme),
                      height: 28, well: Tone.window, label: L("Тема", "Theme"))
        }
        row(L("Цвет акцента", "Accent color")) {
            HStack(spacing: 8) {
                ForEach(AppPreferences.accents, id: \.self) { hex in
                    let on = model.prefs.accentHex == hex
                    Button { model.pref(\.accentHex).wrappedValue = hex } label: {
                        Circle().fill(Color(hex: hex)).frame(width: 18, height: 18)
                            .padding(2).overlay(Circle().strokeBorder(on ? Tone.text : .clear, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(hex)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        toggleRow(L("Десятые в таблице датчиков", "Show tenths in the sensor table"), model.pref(\.preciseTemperatures))
        toggleRow(L("Открывать при входе", "Launch at login"), Binding(get: { model.launchAtLogin }, set: { model.onLaunchAtLogin($0) }))
        toggleRow(L("Показывать в Dock", "Show app in Dock"), model.pref(\.showInDock))
    }

    // MARK: Alerts

    @ViewBuilder private var alerts: some View {
        sliderRow(L("Предупреждать выше", "Warn above"), value: model.pref(\.warnAbove), range: 70...100,
                  text: "\(model.prefs.warnAbove)°", first: true)
        toggleRow(L("Когда пресет включился сам", "When a preset switches on automatically"), model.pref(\.alertAutoSwitch))
        toggleRow(L("Если вентилятор не отвечает", "If a fan stops responding"), model.pref(\.alertFanFailure))
    }
}
