import AppKit
import SwiftUI

@MainActor
final class MonitorWindow: NSWindowController, NSWindowDelegate {
    var onClose: (() -> Void)?

    init(model: AppModel) {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 540),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "MacFanOverride"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = NSColor(srgbRed: 0x1B / 255, green: 0x1B / 255, blue: 0x1E / 255, alpha: 1)
        w.contentMinSize = NSSize(width: 880, height: 540)
        w.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: RootView().environment(model))
        host.sizingOptions = [.minSize] // keep the saved frame instead of the SwiftUI ideal size
        w.contentView = host
        super.init(window: w)
        w.delegate = self
        let frameName = "MacFanOverride.V2"
        if !w.setFrameUsingName(frameName) { w.center() }
        w.setFrameAutosaveName(frameName)
    }
    required init?(coder: NSCoder) { nil }

    func windowWillClose(_ notification: Notification) {
        if let window { window.saveFrame(usingName: window.frameAutosaveName) }
        onClose?()
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 0) {
            Sidebar()
            Group {
                switch model.screen {
                case .dashboard: Dashboard()
                case .editor: PresetEditorView()
                case .settings: SettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(minWidth: 880, minHeight: 540)
        .background(Tone.window)
        .foregroundStyle(Tone.text)
        .font(.ui(13))
        .tint(model.accent)
        .ignoresSafeArea()
        .id(model.prefs.language)
    }
}

// MARK: - Sidebar

private struct Sidebar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let custom = model.presets.filter { !$0.isBuiltIn }
        VStack(alignment: .leading, spacing: 1) {
            Color.clear.frame(height: 26) // traffic lights
            HStack {
                Text(L("Профили", "Profiles")).font(.ui(15, .bold))
                Spacer()
                Button(action: model.newPreset) {
                    Image(systemName: "plus").font(.ui(12, .semibold))
                        .frame(width: 26, height: 26)
                        .background(model.screen == .editor && model.editingID == nil ? model.accent : Tone.chip,
                                    in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help(L("Новый пресет", "New preset"))
                .accessibilityLabel(L("Новый пресет", "New preset"))
            }
            .padding(.leading, 8).padding(.trailing, 4).padding(.bottom, 4)

            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    header("Smart", top: 8)
                    rows([CoolingPreset.adaptiveID])
                    header(L("Встроенные", "Built-in"), top: 10)
                    rows([CoolingPreset.system.id, CoolingPreset.silentID, CoolingPreset.turbo.id])
                    if !custom.isEmpty {
                        header(L("Мои пресеты", "My presets"), top: 10)
                        rows(custom.map(\.id))
                    }
                }
            }

            Rectangle().fill(Tone.separator).frame(height: 1).padding(.horizontal, 4).padding(.vertical, 6)
            Button { model.screen = .settings; model.draft = nil; model.editingID = nil } label: {
                HStack(spacing: 8) {
                    Image(systemName: "gearshape").frame(width: 16)
                    Text(L("Настройки", "Settings"))
                    Spacer()
                }
                .foregroundStyle(model.screen == .settings ? Color.white : Tone.text)
                .padding(.horizontal, 8).frame(height: 30)
                .background(model.screen == .settings ? model.accent : .clear, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(model.screen == .settings ? .isSelected : [])
        }
        .padding(.horizontal, 10).padding(.bottom, 10)
        .frame(width: 200)
        .frame(maxHeight: .infinity)
        .background(Tone.sidebar)
        .overlay(alignment: .trailing) { Rectangle().fill(Tone.separator).frame(width: 1) }
    }

    private func header(_ text: String, top: CGFloat) -> some View {
        SectionLabel(text: text).padding(.horizontal, 8).padding(.top, top).padding(.bottom, 3)
    }

    @ViewBuilder private func rows(_ ids: [String]) -> some View {
        ForEach(ids, id: \.self) { id in
            if let preset = model.presets.first(where: { $0.id == id }) { ProfileRow(preset: preset) }
        }
    }
}

private struct ProfileRow: View {
    let preset: CoolingPreset
    @Environment(AppModel.self) private var model

    var body: some View {
        let selected = model.selectedID == preset.id
        let strong = selected && model.screen == .dashboard
        let editing = model.screen == .editor && model.editingID == preset.id
        HStack(spacing: 0) {
            Button { model.onSelect(preset.id) } label: {
                HStack(spacing: 8) {
                    Image(systemName: presetSymbol(preset.icon))
                        .font(.ui(13))
                        .foregroundStyle(strong ? Color.white : model.accent)
                        .frame(width: 16)
                    Text(preset.displayName).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 4)
                    Text(meta(selected)).font(.ui(11)).monospacedDigit()
                        .foregroundStyle(strong ? Color.white.opacity(0.85) : Tone.text2)
                }
                .foregroundStyle(strong ? Color.white : Tone.text)
                .padding(.horizontal, 8).frame(height: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityHint(model.activeID == preset.id ? L("Активный профиль", "Active profile") : "")
            if !preset.isBuiltIn {
                Button { model.edit(preset.id) } label: {
                    Image(systemName: "pencil").font(.ui(11.5, .semibold))
                        .foregroundStyle(strong ? Color.white.opacity(0.85) : Color(hex: "#8E8E93"))
                        .frame(width: 26, height: 26).contentShape(Rectangle())
                }
                .buttonStyle(.plain).padding(.trailing, 2)
                .help(L("Изменить", "Edit"))
                .accessibilityLabel(L("Изменить ", "Edit ") + preset.displayName)
            }
        }
        .background(strong ? model.accent : (selected || editing) ? Tone.track : .clear, in: RoundedRectangle(cornerRadius: 7))
    }

    private func meta(_ selected: Bool) -> String {
        guard selected else { return model.activeID == preset.id ? "●" : "" }
        guard model.activeID == preset.id else { return "…" }
        guard let rpm = model.fans.first?.actual else { return "" }
        return String(format: "%.1fk", Double(rpm) / 1000)
    }
}

// MARK: - Dashboard

private struct Dashboard: View {
    @Environment(AppModel.self) private var model
    @State private var allSensors = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                DashboardHeader()
                if let toast = model.toast {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark").font(.ui(11, .bold)).foregroundStyle(Tone.green)
                        Text(toast)
                    }
                    .font(.ui(12.5)).foregroundStyle(Color(hex: "#D7F5DF"))
                    .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                    .background(Color(hex: "#1F3326"), in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityAddTraits(.updatesFrequently)
                }
                if !model.notice.isEmpty { HelperBanner() }
                FansCard()
                AdaptiveCard()
                SensorsCard(expanded: $allSensors)
            }
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 16)
        }
    }
}

private struct DashboardHeader: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let preset = model.selected
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(preset.displayName).font(.ui(17, .bold)).accessibilityAddTraits(.isHeader)
                Text(subtitle(preset)).font(.ui(11.5)).foregroundStyle(Tone.text2).lineLimit(1)
            }
            Spacer()
            if preset.id == CoolingPreset.adaptiveID {
                Segmented(options: AdaptiveGoal.allCases.map { ($0, $0.displayName) },
                          selection: model.pref(\.adaptiveGoal), label: L("Цель", "Adaptive goal"))
            }
            Button(action: model.onBoost) {
                Label(model.boost ? L("Стоп буст", "Stop boost") : "Boost", systemImage: "bolt.fill")
                    .font(.ui(12.5, .semibold))
            }
            .buttonStyle(FlatButtonStyle(fill: model.boost ? Tone.orange : Tone.button,
                                         foreground: model.boost ? Tone.window : .white, height: 30, padding: 12, radius: 8))
            .help(L("Оба вентилятора на максимум, пока не остановите", "Both fans at full speed until you stop it"))
        }
        .frame(minHeight: 40)
    }

    private func subtitle(_ p: CoolingPreset) -> String {
        switch p.id {
        case CoolingPreset.adaptiveID:
            return L("Держит \(Int(model.prefs.adaptiveGoal.setpoint))° · предсказывает нагрузку и охлаждает заранее",
                     "Holding \(Int(model.prefs.adaptiveGoal.setpoint))° · predicts load and pre-cools")
        case CoolingPreset.system.id: return L("Вентиляторами управляет macOS", "macOS controls the fans")
        case CoolingPreset.silentID:
            let cap = p.rules.first.flatMap { rule -> Int? in if case let .points(_, pts) = rule { return pts.last?.rpm }; return nil }
            return L("Вентиляторы не выше ", "Fans stay under ") + groupedRPM(cap ?? 2200) + " RPM"
        case CoolingPreset.turbo.id: return L("Оба вентилятора на максимуме", "Both fans at full speed")
        default:
            switch p.rules.first {
            case let .fixed(rpm)?: return L("Фиксированно ", "Fixed ") + groupedRPM(rpm) + " RPM"
            case let .adaptive(_, goal, cap)?: return "Adaptive · " + goal.displayName + L(" · предел ", " · ceiling ") + groupedRPM(cap)
            default: return L("Своя кривая", "Custom curve") + (p.linkedFans ? "" : L(" · вентиляторы раздельно", " · fans separate"))
            }
        }
    }
}

private struct HelperBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle").foregroundStyle(Tone.text2)
            Text(model.notice).font(.ui(12)).foregroundStyle(Tone.soft).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let title = model.setupTitle {
                Button(title, action: model.onSetup)
                    .buttonStyle(FlatButtonStyle(fill: model.accent, foreground: .white, height: 24, padding: 10, radius: 6, font: .ui(12, .semibold)))
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Tone.control, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }
}

private struct FansCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(model.fans.prefix(2).enumerated()), id: \.offset) { index, fan in
                FanGauge(index: index, fan: fan).frame(maxWidth: .infinity)
            }
            if model.fans.isEmpty {
                Text(L("Нет данных о вентиляторах", "No fan readings")).foregroundStyle(Tone.text3)
                    .frame(maxWidth: .infinity, minHeight: 140)
            }
            TemperatureColumn().frame(maxWidth: .infinity)
        }
        .padding(.vertical, 14).padding(.horizontal, 8)
        .card()
    }
}

private struct FanGauge: View {
    let index: Int
    let fan: FanSample
    @Environment(AppModel.self) private var model

    var body: some View {
        let low = Double(fan.minimum ?? 0), high = Double(max((fan.minimum ?? 0) + 1, fan.maximum ?? 1))
        let fraction = fan.actual.map { min(1, max(0, (Double($0) - low) / (high - low))) } ?? 0
        let side = model.fans.count == 2 ? (index == 0 ? L("Левый", "Left") : L("Правый", "Right")) : FanSample.displayName(index: index)
        VStack(spacing: 4) {
            ZStack {
                Circle().trim(from: 0, to: 0.75)
                    .stroke(Tone.track, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(135))
                Circle().trim(from: 0, to: 0.75 * fraction)
                    .stroke(model.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(135))
                    .animation(.easeOut(duration: 0.6), value: fraction)
                SpinningFan(rpm: Double(fan.actual ?? 0), size: 80, hub: model.accent)
            }
            .frame(width: 100, height: 100).padding(4)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(fan.actual.map(groupedRPM) ?? "—").font(.ui(16, .semibold)).monospacedDigit()
                Text("rpm").font(.ui(11)).foregroundStyle(Tone.text2)
            }
            Text("\(side) · \(Int((fraction * 100).rounded()))%").font(.ui(11)).monospacedDigit().foregroundStyle(Tone.text3)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(FanSample.displayName(index: index))
        .accessibilityValue("\(fan.actual.map(String.init) ?? "—") RPM, \(Int(fraction * 100))%")
    }
}

private struct TemperatureColumn: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let temp = model.cpu
        let perMinute = model.trend
        VStack(alignment: .leading, spacing: 6) {
            Text(L("Средняя по ядрам CPU", "CPU Core Average")).font(.ui(11)).foregroundStyle(Tone.text2)
            Text(temp.map { displayDegrees($0, digits: 1) + "°" } ?? "—")
                .font(.system(size: 40, weight: .semibold)).tracking(-1.2).monospacedDigit()
                .foregroundStyle(temp.map(Tone.temperature) ?? Tone.text3)
            HStack(spacing: 5) {
                Image(systemName: "arrow.right").font(.ui(11, .bold))
                    .rotationEffect(.degrees(perMinute > 0.3 ? -40 : perMinute < -0.3 ? 40 : 0))
                Text(String(format: "%+.1f°/%@", (perMinute * 10).rounded() / 10 + 0, L("мин", "min")))
            }
            .font(.ui(11.5)).monospacedDigit().foregroundStyle(Tone.soft)
            GeometryReader { geo in
                let segments: [(CGFloat, Color)] = [(20, Tone.cyan), (18, Tone.soft), (12, Tone.yellow), (10, Tone.orange), (10, Tone.red)]
                let usable = geo.size.width - 8
                HStack(spacing: 2) {
                    ForEach(segments.indices, id: \.self) { i in
                        Rectangle().fill(segments[i].1).frame(width: usable * segments[i].0 / 70)
                    }
                }
                .clipShape(Capsule())
                .frame(height: 5)
                .overlay(alignment: .leading) {
                    if let temp {
                        RoundedRectangle(cornerRadius: 2).fill(.white).frame(width: 3, height: 11)
                            .overlay(RoundedRectangle(cornerRadius: 2).stroke(Tone.card, lineWidth: 2))
                            .offset(x: geo.size.width * min(1, max(0, (temp - 30) / 70)) - 1.5)
                    }
                }
            }
            .frame(height: 11).padding(.top, 4)
        }
        .padding(.horizontal, 12)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Adaptive AI card

private struct AdaptiveCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let preset = model.selected
        let active = preset.isAdaptive
        let setpoint = preset.rules.first.flatMap { rule -> Double? in
            if case let .adaptive(_, goal, _) = rule { return goal.setpoint }; return nil } ?? model.prefs.adaptiveGoal.setpoint
        let forecast = Forecast(history: model.history, now: model.cpu, trend: model.trend,
                                minutes: Double(model.prefs.lookAheadMinutes), setpoint: active && !model.boost ? setpoint : nil)
        let (line, sub) = model.adaptiveSummary
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Label(active || model.boost ? "Adaptive AI" : "Adaptive AI · " + L("пауза", "paused"), systemImage: "sparkles")
                        .font(.ui(12, .semibold))
                        .foregroundStyle(active ? model.accent : Tone.text2)
                    Spacer()
                    if !active && !model.boost {
                        Button(L("Включить", "Switch on")) { model.onSelect(CoolingPreset.adaptiveID) }
                            .buttonStyle(FlatButtonStyle(fill: model.accent, foreground: .white, height: 22, padding: 9, radius: 6, font: .ui(11.5, .semibold)))
                    }
                }
                .frame(minHeight: 22)
                Text(line).font(.ui(13, .medium)).lineLimit(2)
                Text(sub).font(.ui(11.5)).foregroundStyle(Tone.text2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ForecastChart(forecast: forecast, setpoint: active ? setpoint : nil)
                .frame(width: 220, height: 64)
                .accessibilityElement()
                .accessibilityLabel(L("Сейчас ", "Temperature now ") + (model.cpu.map { displayDegrees($0, digits: 1) } ?? "—") +
                                    L("°, прогноз пика ", "°, forecast peak ") + "\(Int(forecast.peak.rounded()))°")
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .card()
    }
}

extension AppModel {
    /// One-line status of Adaptive AI for the window card and the menu bar popover.
    var adaptiveSummary: (title: String, subtitle: String) {
        let preset = selected
        let active = preset.isAdaptive
        let setpoint = preset.rules.first.flatMap { rule -> Double? in
            if case let .adaptive(_, goal, _) = rule { return goal.setpoint }; return nil } ?? prefs.adaptiveGoal.setpoint
        let peak = Forecast(history: history, now: cpu, trend: trend, minutes: Double(prefs.lookAheadMinutes),
                            setpoint: active && !boost ? setpoint : nil).peak
        let target = targets.first.flatMap { $0 } ?? fans.first?.actual ?? 0
        let rpm = groupedRPM(target)
        if boost {
            let back = boostReturnName ?? CoolingPreset.system.displayName
            return (L("Буст — оба вентилятора на максимуме", "Boost — both fans at full speed"),
                    L("Затем вернётся «\(back)»", "Then back to \(back)"))
        }
        guard active else {
            return (L("Управляет «\(preset.displayName)»", "\(preset.displayName) is in control"),
                    L("Прогноз продолжает работать для сравнения", "Forecast still runs, so you can compare"))
        }
        let now = cpu ?? setpoint
        if peak > setpoint + 1.5 {
            return (L("Прогноз \(Int(peak.rounded()))° через ~2 мин — заранее до \(rpm)", "Predicted \(Int(peak.rounded()))° in ~2 min — ramping to \(rpm) early"),
                    L("Ранний разгон — меньше шума на пике", "An early ramp means less noise at the peak"))
        }
        if now < setpoint - 6 {
            return (L("Прохладно — снижаем до \(rpm) RPM", "Running cool — easing to \(rpm) RPM"),
                    L("Тишина, пока есть запас", "Quiet first while there is headroom"))
        }
        return (L("Держим \(Int(setpoint))° на \(rpm) RPM", "Holding \(Int(setpoint))° at \(rpm) RPM"),
                L("Нагрузка стабильна, менять нечего", "Load is stable, nothing to change"))
    }
}

struct Forecast {
    let past: [Double]
    let future: [Double]
    let peak: Double

    init(history: [Double], now: Double?, trend: Double, minutes: Double, setpoint: Double?) {
        let current = now ?? history.last ?? 50
        past = Array(history.suffix(30)) + [current]
        // Ten steps across the look-ahead window; trend is in °C per minute.
        future = (0...10).map { i in
            let t = Double(i) / 10 * minutes
            var value = current + trend * t * (1 - Double(i) / 24)
            if let setpoint { value += (setpoint - value) * Double(i) / 10 * 0.55 }
            return value
        }
        peak = future.max() ?? current
    }
}

private struct ForecastChart: View {
    let forecast: Forecast
    let setpoint: Double?
    @Environment(AppModel.self) private var model

    var body: some View {
        let accent = model.accent
        Canvas { context, size in
            let sx = size.width / 220, sy = size.height / 64
            func y(_ t: Double) -> CGFloat { (60 - CGFloat((min(100, max(30, t)) - 30) / 70 * 56)) * sy }
            if let setpoint {
                var sp = Path(); sp.move(to: CGPoint(x: 0, y: y(setpoint))); sp.addLine(to: CGPoint(x: size.width, y: y(setpoint)))
                context.stroke(sp, with: .color(Tone.yellow), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
            }
            var now = Path(); now.move(to: CGPoint(x: 140 * sx, y: 2)); now.addLine(to: CGPoint(x: 140 * sx, y: size.height - 2))
            context.stroke(now, with: .color(Color(hex: "#4A4A50")), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
            var band = Path(), line = Path(), hist = Path()
            for (i, f) in forecast.future.enumerated() {
                let p = CGPoint(x: (140 + Double(i) * 8) * sx, y: y(f))
                i == 0 ? line.move(to: p) : line.addLine(to: p)
                let top = CGPoint(x: p.x, y: y(f + 0.6 + Double(i) * 0.4))
                i == 0 ? band.move(to: top) : band.addLine(to: top)
            }
            for (i, f) in forecast.future.enumerated().reversed() {
                band.addLine(to: CGPoint(x: (140 + Double(i) * 8) * sx, y: y(f - 0.6 - Double(i) * 0.4)))
            }
            band.closeSubpath()
            let n = max(1, forecast.past.count - 1)
            for (i, t) in forecast.past.enumerated() {
                let p = CGPoint(x: CGFloat(i) * 140 / CGFloat(n) * sx, y: y(t))
                i == 0 ? hist.move(to: p) : hist.addLine(to: p)
            }
            context.fill(band, with: .color(accent.opacity(0.18)))
            context.stroke(hist, with: .color(Tone.light), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
            context.stroke(line, with: .color(accent), style: StrokeStyle(lineWidth: 1.6, dash: [4, 3]))
            if let last = forecast.past.last {
                let dot = Path(ellipseIn: CGRect(x: 140 * sx - 3.5, y: y(last) - 3.5, width: 7, height: 7))
                context.fill(dot, with: .color(Tone.temperature(last)))
                context.stroke(dot, with: .color(Tone.card), lineWidth: 1.5)
            }
            context.draw(Text("+\(model.prefs.lookAheadMinutes) " + L("мин", "min")).font(.ui(9)).foregroundColor(Tone.text3),
                         at: CGPoint(x: size.width - 4, y: 7), anchor: .trailing)
        }
    }
}

// MARK: - Sensors

private struct SensorsCard: View {
    @Binding var expanded: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        let tiles = expanded ? model.sensors.filter { $0.celsius != nil }.map { ($0.displayName, $0.celsius) } : summary
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("Датчики", "Sensors")).font(.ui(12, .semibold)).foregroundStyle(Tone.soft)
                Spacer()
                if model.sensors.count > 6 {
                    Button(expanded ? L("Кратко", "Summary") : L("Все датчики", "All sensors")) { expanded.toggle() }
                        .buttonStyle(.plain).font(.ui(11.5)).foregroundStyle(model.accent)
                }
            }
            if tiles.isEmpty {
                Text(L("Чтение датчиков…", "Reading sensors…")).font(.ui(11.5)).foregroundStyle(Tone.text3)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 18), count: 3), alignment: .leading, spacing: 10) {
                ForEach(tiles.indices, id: \.self) { i in
                    SensorTile(name: tiles[i].0, celsius: tiles[i].1, tenths: model.prefs.preciseTemperatures)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .card()
    }

    private var summary: [(String, Double?)] {
        let s = model.sensors
        func average(_ prefix: String) -> Double? {
            let values = s.filter { $0.label.hasPrefix(prefix) }.compactMap(\.celsius)
            return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }
        func value(_ id: String) -> Double? { s.first { $0.id == id }?.celsius }
        var out: [(String, Double?)] = [
            (L("CPU P-ядра", "CPU P-cores"), average("CPU Performance Core")),
            (L("CPU E-ядра", "CPU E-cores"), average("CPU Efficiency Core")),
            ("GPU", value("gpu.average")),
            ("SSD", value("ssd.internal")),
            (L("Аккумулятор", "Battery"), value("TB0T")),
            (L("Питание", "Power"), value("pmu.average"))
        ].filter { $0.1 != nil }
        for sensor in s where out.count < 6 && sensor.celsius != nil && !out.contains(where: { $0.0 == sensor.displayName }) {
            out.append((sensor.displayName, sensor.celsius))
        }
        return out
    }
}

private struct SensorTile: View {
    let name: String
    let celsius: Double?
    let tenths: Bool

    var body: some View {
        let color = celsius.map(Tone.temperature) ?? Tone.text3
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(name).font(.ui(11.5)).foregroundStyle(Tone.text2).lineLimit(1)
                Spacer(minLength: 4)
                Text(celsius.map { displayDegrees($0, digits: tenths ? 1 : 0) + "°" } ?? "—")
                    .font(.ui(13, .semibold)).monospacedDigit().foregroundStyle(color)
            }
            GeometryReader { geo in
                Capsule().fill(Tone.track)
                    .overlay(alignment: .leading) {
                        Capsule().fill(color).frame(width: geo.size.width * min(1, max(0.02, ((celsius ?? 20) - 20) / 80)))
                    }
            }
            .frame(height: 3)
        }
        .accessibilityElement(children: .combine)
    }
}
