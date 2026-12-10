import SwiftUI

// MARK: - Dashboard (V3: fans card and a board of widgets)

struct DashboardView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                DashboardHeader()
                if let toast = model.toast {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark").font(.ui(11, .bold)).foregroundStyle(Tone.green)
                        Text(toast)
                    }
                    .font(.ui(12.5))
                    .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                    .background(Tone.green.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityAddTraits(.updatesFrequently)
                }
                if !model.notice.isEmpty { HelperBanner() }
                FansCard()
                WidgetBoard()
            }
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 16)
        }
    }
}

// MARK: Header

private struct DashboardHeader: View {
    @Environment(AppModel.self) private var model
    @State private var menuOpen = false

    var body: some View {
        let preset = model.selected
        let pill = model.statusPill
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(preset.displayName).font(.ui(17, .bold)).accessibilityAddTraits(.isHeader)
                    HStack(spacing: 5) {
                        Circle().fill(pill.color).frame(width: 6, height: 6)
                        Text(pill.text)
                    }
                    .font(.ui(11, .semibold)).foregroundStyle(Tone.text2)
                    .padding(.horizontal, 8).frame(height: 20)
                    .background(Tone.card2, in: Capsule())
                    .accessibilityElement(children: .combine)
                }
                Text(model.profileSubtitle).font(.ui(11.5)).foregroundStyle(Tone.text2).lineLimit(1)
            }
            Spacer(minLength: 8)
            if model.isAdaptive {
                Button { menuOpen.toggle() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: Scenario.symbol(model.prefs.scenarioID == Scenario.autoID ? Scenario.autoID : model.resolvedScenarioID))
                            .font(.ui(12, .semibold)).foregroundStyle(model.accent)
                        Text(model.scenarioLabel).font(.ui(12.5, .semibold))
                        Image(systemName: "chevron.down").font(.ui(9, .bold))
                    }
                    .padding(.horizontal, 10).frame(height: 30)
                    .background(Tone.card2, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Сценарий: ", "Scenario: ") + model.scenarioLabel)
                .popover(isPresented: $menuOpen, arrowEdge: .bottom) { ScenarioMenu(open: $menuOpen) }
            }
            Button(action: model.onBoost) {
                Label(model.boost ? L("Стоп", "Stop") : "Boost", systemImage: "bolt.fill")
            }
            .buttonStyle(FlatButtonStyle(fill: model.boost ? Color(hex: "#FF9F0A") : Tone.card2,
                                         foreground: model.boost ? Color(hex: "#1B1B1E") : Tone.text,
                                         height: 30, padding: 11, radius: 8, font: .ui(12.5, .semibold)))
            .help(L("Все вентиляторы на максимум на 5 минут", "All fans at full speed for 5 minutes"))
            Button { model.customizing.toggle() } label: {
                Label(model.customizing ? L("Готово", "Done") : L("Настроить", "Customize"), systemImage: "square.grid.2x2")
            }
            .buttonStyle(FlatButtonStyle(fill: model.customizing ? model.accent : Tone.card2,
                                         foreground: model.customizing ? .white : Tone.text,
                                         height: 30, padding: 11, radius: 8, font: .ui(12.5, .semibold)))
            .help(L("Настроить дашборд", "Customize dashboard"))
            .accessibilityAddTraits(model.customizing ? .isSelected : [])
        }
        .frame(minHeight: 40)
    }
}

private struct ScenarioMenu: View {
    @Binding var open: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(L("СЦЕНАРИЙ", "SCENARIO")).font(.ui(10.5, .semibold)).tracking(0.6).foregroundStyle(Tone.text3)
                .padding(.horizontal, 8).padding(.top, 6).padding(.bottom, 4)
            ForEach([Scenario.autoID] + model.scenarios.map(\.id), id: \.self) { id in
                let on = model.prefs.scenarioID == id
                Button { model.onScenario(id); open = false } label: {
                    HStack(spacing: 9) {
                        Image(systemName: Scenario.symbol(id)).font(.ui(13)).foregroundStyle(model.accent).frame(width: 16)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(model.scenarioName(id)).font(.ui(13, .semibold))
                            Text(model.scenarioSummary(id)).font(.ui(11)).foregroundStyle(Tone.text2).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "checkmark").font(.ui(12, .bold)).opacity(on ? 1 : 0)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4).frame(minHeight: 40)
                    .background(on ? model.accent.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            Rectangle().fill(Tone.separator).frame(height: 1).padding(.horizontal, 6).padding(.vertical, 4)
            Button {
                open = false
                model.scenarioCard = model.prefs.scenarioID
                model.screen = .scenarios
            } label: {
                Label(L("Настроить сценарии…", "Tune scenarios…"), systemImage: "slider.horizontal.3")
                    .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(5)
        .frame(width: 270)
        .background(Tone.menu)
        .foregroundStyle(Tone.text)
        .font(.ui(13))
    }
}

private struct HelperBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle").font(.ui(14, .semibold)).foregroundStyle(Tone.warn)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.needsHelper ? L("Для управления вентиляторами нужен помощник", "Fan control needs the helper")
                                       : L("Профиль пока не действует", "The profile is not in effect yet"))
                    .font(.ui(12.5, .semibold))
                Text(model.needsHelper && model.isAdaptive
                     ? L("Пока он не установлен, вентиляторами управляет macOS, а Adaptive AI только советует.",
                         "Until it is installed, macOS drives the fans and Adaptive AI only advises.")
                     : model.notice)
                    .font(.ui(11.5)).foregroundStyle(Tone.text2).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let title = model.setupTitle {
                Button(title, action: model.onSetup)
                    .buttonStyle(FlatButtonStyle(fill: model.accent, foreground: .white, height: 28, padding: 12, radius: 7,
                                                 font: .ui(12.5, .semibold)))
            }
        }
        .padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 6).frame(minHeight: 44)
        .background(Tone.warnBackground, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}

// MARK: Fans card

private struct FansCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let count = min(4, model.fans.count)
        let size: CGFloat = [1: 140, 2: 134, 3: 114, 4: 96][count] ?? 134
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach(Array(model.fans.prefix(4).enumerated()), id: \.offset) { index, fan in
                    Spacer(minLength: 0)
                    FanGauge(index: index, fan: fan, size: size)
                }
                Spacer(minLength: 0)
                if model.fans.isEmpty {
                    Text(L("Нет данных о вентиляторах", "No fan readings")).foregroundStyle(Tone.text3)
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity)
            Rectangle().fill(Tone.separator).frame(width: 1).padding(.vertical, 22)
            TemperatureColumn().frame(width: 176, alignment: .leading).padding(.leading, 18)
        }
        .padding(.horizontal, 14)
        .frame(height: 196)
        .card(14)
    }
}

private struct FanGauge: View {
    let index: Int
    let fan: FanSample
    let size: CGFloat
    @Environment(AppModel.self) private var model

    var body: some View {
        let low = Double(fan.minimum ?? 0), high = Double(max((fan.minimum ?? 0) + 1, fan.maximum ?? 1))
        let rpm = Double(fan.actual ?? 0)
        let idle = fan.actual == nil || rpm < low * 0.9
        let fraction = min(1, max(0, rpm / high))
        let percent = Int((min(1, max(0, (rpm - low) / (high - low))) * 100).rounded())
        let arc = idle ? Tone.text3 : model.accent
        let line = 4.5 * size / 108
        VStack(spacing: 6) {
            ZStack {
                Circle().trim(from: 0, to: 0.75)
                    .stroke(Tone.track, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(135))
                Circle().trim(from: 0, to: 0.75 * fraction)
                    .stroke(arc, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(135))
                    .animation(.easeOut(duration: 0.6), value: fraction)
                SpinningFan(rpm: rpm, size: (size * 0.74).rounded(), hub: arc)
            }
            .padding(line / 2)
            .frame(width: size, height: size)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(fan.actual.map(groupedRPM) ?? "—").font(.ui(15, .semibold)).monospacedDigit()
                    .contentTransition(.numericText(value: rpm))
                    .animation(.default, value: fan.actual)
                Text("rpm").font(.ui(11)).foregroundStyle(Tone.text2)
            }
            Text("\(name) · \(idle ? L("Стоит", "Idle") : "\(percent)%")")
                .font(.ui(11)).monospacedDigit().foregroundStyle(idle ? Tone.text2 : Tone.text3)
                .padding(.horizontal, 7).frame(height: 18)
                .background(idle ? Tone.card2 : .clear, in: Capsule())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(FanSample.displayName(index: index))
        .accessibilityValue("\(fan.actual.map(String.init) ?? "—") RPM, \(percent)%")
    }

    private var name: String {
        switch model.fans.count {
        case 1: return L("Вентилятор", "Fan")
        case 2: return index == 0 ? L("Левый", "Left") : L("Правый", "Right")
        default: return L("Вентилятор \(index + 1)", "Fan \(index + 1)")
        }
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
                .font(.system(size: 42, weight: .semibold)).tracking(-1.26).monospacedDigit()
                .foregroundStyle(temp.map(Tone.temperature) ?? Tone.text3)
                .contentTransition(.numericText(value: temp ?? 0))
                .animation(.default, value: temp)
            HStack(spacing: 5) {
                Image(systemName: "arrow.right").font(.ui(11, .bold))
                    .rotationEffect(.degrees(perMinute > 0.3 ? -40 : perMinute < -0.3 ? 40 : 0))
                Text(String(format: "%+.1f°/%@", (perMinute * 10).rounded() / 10 + 0, L("мин", "min")))
            }
            .font(.ui(11.5)).monospacedDigit().foregroundStyle(Tone.text2)
            if model.isAdaptive, !model.needsHelper, !model.boost, let target = model.activeParams?.target {
                HStack(spacing: 5) {
                    Line().stroke(Tone.yellow, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2])).frame(width: 10, height: 1)
                    Text(L("Цель ", "Target ") + displayDegrees(Double(target), digits: 0) + "°")
                }
                .font(.ui(11)).foregroundStyle(Tone.text2)
                .padding(.horizontal, 8).frame(height: 20)
                .background(Tone.card2, in: Capsule())
                .padding(.top, 4)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        Path { $0.move(to: CGPoint(x: 0, y: rect.midY)); $0.addLine(to: CGPoint(x: rect.maxX, y: rect.midY)) }
    }
}

// MARK: - Widget board

/// Three equal columns; a widget spans one or two and wraps like CSS grid auto-flow.
private struct SpanGrid: Layout {
    var columns = 3
    var spacing: CGFloat = 10
    var rowHeight: CGFloat = 132

    struct Span: LayoutValueKey { static let defaultValue = 1 }

    private func frames(width: CGFloat, subviews: Subviews) -> [CGRect] {
        let unit = (width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
        var column = 0, row = 0
        return subviews.map { view in
            let span = min(columns, max(1, view[Span.self]))
            if column + span > columns { column = 0; row += 1 }
            defer { column += span }
            return CGRect(x: CGFloat(column) * (unit + spacing), y: CGFloat(row) * (rowHeight + spacing),
                          width: unit * CGFloat(span) + spacing * CGFloat(span - 1), height: rowHeight)
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 690
        return CGSize(width: width, height: frames(width: width, subviews: subviews).map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(width: bounds.width, subviews: subviews)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }
}

private struct WidgetBoard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let board = model.prefs.dashboard
        let missing = WidgetKind.allCases.filter { kind in !board.contains { $0.kind == kind } }
        SpanGrid {
            ForEach(Array(board.enumerated()), id: \.element.kind) { index, slot in
                WidgetCard(slot: slot, index: index, count: board.count)
                    .layoutValue(key: SpanGrid.Span.self, value: slot.span)
            }
            if model.customizing {
                VStack(alignment: .leading, spacing: 8) {
                    Label(L("Добавить виджет", "Add widget"), systemImage: "plus")
                        .font(.ui(12, .semibold)).foregroundStyle(Tone.text2)
                    FlowChips(kinds: missing)
                    Spacer(minLength: 0)
                    Text(missing.isEmpty ? L("Все виджеты уже на доске", "All widgets are on the board")
                                         : L("Каждый виджет — отдельный модуль", "Each widget is a separate module"))
                        .font(.ui(11)).foregroundStyle(Tone.text3)
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Tone.track, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
            }
        }
        .animation(.snappy(duration: 0.25), value: board)
        .animation(.snappy(duration: 0.25), value: model.customizing)
    }
}

private struct FlowChips: View {
    let kinds: [WidgetKind]
    @Environment(AppModel.self) private var model

    var body: some View {
        // Two rows are enough for the seven widgets in a one-column tile.
        let rows = stride(from: 0, to: kinds.count, by: 2).map { Array(kinds[$0..<min(kinds.count, $0 + 2)]) }
        VStack(alignment: .leading, spacing: 5) {
            ForEach(rows.indices, id: \.self) { row in
                HStack(spacing: 5) {
                    ForEach(rows[row], id: \.self) { kind in
                        Button { model.setBoard { $0.append(WidgetSlot(kind: kind, span: kind.spans[0])) } } label: {
                            Label(kind.title, systemImage: kind.symbol).font(.ui(12)).lineLimit(1)
                                .padding(.horizontal, 9).frame(height: 26)
                                .background(Tone.card2, in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

private struct WidgetCard: View {
    let slot: WidgetSlot
    let index: Int
    let count: Int
    @Environment(AppModel.self) private var model

    var body: some View {
        let editing = model.customizing
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label {
                    Text(slot.kind.title)
                } icon: {
                    Image(systemName: slot.kind.symbol).foregroundStyle(model.accent)
                }
                .font(.ui(12, .semibold)).foregroundStyle(Tone.text2)
                Spacer(minLength: 4)
                Text(meta).font(.ui(11)).foregroundStyle(Tone.text3).opacity(editing ? 0 : 1)
            }
            .frame(minHeight: 18)
            content
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Tone.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12)
            .strokeBorder(editing ? Tone.track : Tone.separator, style: StrokeStyle(lineWidth: 1, dash: editing ? [4, 3] : [])))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(alignment: .topTrailing) { if editing { controls } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(slot.kind.title)
    }

    private var meta: String {
        switch slot.kind {
        case .forecast: return model.needsHelper ? L("только совет", "advice only") : "+\(model.prefs.lookAheadMinutes) " + L("мин", "min")
        case .sensors: return model.prefs.unit.symbol
        case .history: return L("5 мин", "5 min")
        case .power: return L("система", "system")
        case .heat: return "CPU %"
        case .system, .quick: return ""
        }
    }

    @ViewBuilder private var content: some View {
        switch slot.kind {
        case .forecast: ForecastWidget()
        case .sensors: SensorsWidget(columns: slot.span)
        case .system: SystemWidget(columns: slot.span)
        case .history: HistoryWidget()
        case .power: PowerWidget()
        case .quick: QuickWidget()
        case .heat: HeatWidget()
        }
    }

    private var controls: some View {
        let title = slot.kind.title
        let resizable = slot.kind.spans.count > 1
        return HStack(spacing: 3) {
            iconButton("chevron.left", L("Сдвинуть «\(title)» раньше", "Move \(title) earlier"), enabled: index > 0) { move(-1) }
            iconButton("chevron.right", L("Сдвинуть «\(title)» дальше", "Move \(title) later"), enabled: index < count - 1) { move(1) }
            Button { model.setBoard { $0[index].span = slot.span == 2 ? 1 : 2 } } label: {
                Text(slot.span == 2 ? "2×" : "1×").font(.ui(11, .semibold)).padding(.horizontal, 6).frame(height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(!resizable).opacity(resizable ? 1 : 0.3)
            .accessibilityLabel(resizable ? (slot.span == 2 ? L("Сузить «\(title)»", "Make \(title) narrow") : L("Расширить «\(title)»", "Make \(title) wide"))
                                          : L("У «\(title)» один размер", "\(title) has one size"))
            iconButton("xmark", L("Убрать «\(title)»", "Remove \(title)"), enabled: true, tint: Tone.dangerText) {
                model.setBoard { $0.remove(at: index) }
            }
        }
        .padding(2)
        .background(Tone.card2, in: RoundedRectangle(cornerRadius: 8))
        .shadow(color: .black.opacity(0.25), radius: 5, y: 2)
        .padding(8)
    }

    private func move(_ step: Int) {
        model.setBoard { board in
            let target = index + step
            guard board.indices.contains(target) else { return }
            board.swapAt(index, target)
        }
    }

    private func iconButton(_ symbol: String, _ label: String, enabled: Bool, tint: Color = Tone.text, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.ui(10, .bold)).foregroundStyle(tint).frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.3)
        .accessibilityLabel(label)
    }
}

// MARK: Widgets

private struct ForecastWidget: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let text = model.forecastText
        let setpoint = model.isAdaptive ? model.activeParams.map { Double($0.target) } : nil
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(text.title).font(.ui(13, .semibold)).lineLimit(2)
                Text(text.subtitle).font(.ui(11.5)).foregroundStyle(Tone.text2).lineLimit(3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ForecastChart(forecast: model.forecast, setpoint: setpoint)
                .frame(width: 200, height: 72)
                .accessibilityElement()
                .accessibilityLabel(L("Сейчас ", "Temperature now ") + (model.cpu.map { displayDegrees($0, digits: 1) } ?? "—") +
                                    L("°, прогноз пика ", "°, forecast peak ") + "\(Int(model.forecast.peak.rounded()))°")
        }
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
        future = (0...9).map { i in
            let t = Double(i) / 9 * minutes
            var value = current + trend * t * (1 - Double(i) / 24)
            if let setpoint { value += (setpoint - value) * Double(i) / 9 * 0.55 }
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
        let text = Tone.text, track = Tone.track, card = Tone.card, line = Tone.yellow
        Canvas { context, size in
            let sx = size.width / 200, sy = size.height / 72
            func y(_ t: Double) -> CGFloat { (66 - CGFloat((min(100, max(30, t)) - 30) / 70 * 60)) * sy }
            if let setpoint {
                var sp = Path(); sp.move(to: CGPoint(x: 0, y: y(setpoint))); sp.addLine(to: CGPoint(x: size.width, y: y(setpoint)))
                context.stroke(sp, with: .color(line), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
            }
            var now = Path(); now.move(to: CGPoint(x: 128 * sx, y: 2 * sy)); now.addLine(to: CGPoint(x: 128 * sx, y: 70 * sy))
            context.stroke(now, with: .color(track), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
            var band = Path(), future = Path(), past = Path()
            for (i, f) in forecast.future.enumerated() {
                let x = (128 + Double(i) * 8) * sx
                i == 0 ? future.move(to: CGPoint(x: x, y: y(f))) : future.addLine(to: CGPoint(x: x, y: y(f)))
                let top = CGPoint(x: x, y: y(f + 0.6 + Double(i) * 0.45))
                i == 0 ? band.move(to: top) : band.addLine(to: top)
            }
            for (i, f) in forecast.future.enumerated().reversed() {
                band.addLine(to: CGPoint(x: (128 + Double(i) * 8) * sx, y: y(f - 0.6 - Double(i) * 0.45)))
            }
            band.closeSubpath()
            let n = max(1, forecast.past.count - 1)
            for (i, t) in forecast.past.enumerated() {
                let p = CGPoint(x: CGFloat(i) * 128 / CGFloat(n) * sx, y: y(t))
                i == 0 ? past.move(to: p) : past.addLine(to: p)
            }
            context.fill(band, with: .color(accent.opacity(0.18)))
            context.stroke(past, with: .color(text.opacity(0.85)), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
            context.stroke(future, with: .color(accent), style: StrokeStyle(lineWidth: 1.6, dash: [4, 3]))
            if let last = forecast.past.last {
                let dot = Path(ellipseIn: CGRect(x: 128 * sx - 3.5, y: y(last) - 3.5, width: 7, height: 7))
                context.fill(dot, with: .color(Tone.temperature(last)))
                context.stroke(dot, with: .color(card), lineWidth: 1.5)
            }
        }
    }
}

private struct Bar: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 2.5

    var body: some View {
        GeometryReader { geo in
            Capsule().fill(Tone.track)
                .overlay(alignment: .leading) {
                    Capsule().fill(color).frame(width: geo.size.width * min(1, max(0.02, fraction)))
                }
        }
        .frame(height: height)
    }
}

private struct SensorsWidget: View {
    let columns: Int
    @Environment(AppModel.self) private var model

    var body: some View {
        let tiles = Array(model.sensorSummary.prefix(columns == 2 ? 6 : 3))
        if tiles.isEmpty {
            Text(L("Чтение датчиков…", "Reading sensors…")).font(.ui(11.5)).foregroundStyle(Tone.text3)
        }
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: columns), alignment: .leading, spacing: 7) {
            ForEach(tiles.indices, id: \.self) { i in
                let (name, celsius) = tiles[i]
                let color = celsius.map(Tone.temperature) ?? Tone.text3
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(name).foregroundStyle(Tone.text2).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(celsius.map { displayDegrees($0, digits: model.prefs.preciseTemperatures ? 1 : 0) + "°" } ?? "—")
                            .fontWeight(.semibold).monospacedDigit().foregroundStyle(color)
                    }
                    .font(.ui(11.5))
                    Bar(fraction: ((celsius ?? 20) - 20) / 80, color: color)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct SystemWidget: View {
    let columns: Int
    @Environment(AppModel.self) private var model

    var body: some View {
        let info = MachineInfo.current
        let limits = model.limits
        let rows: [(String, String, Bool)] = [
            (L("Модель", "Model"), info.model, false),
            (L("Чип", "Chip"), info.chip, false),
            ("macOS", info.macOS, false),
            (L("Помощник", "Helper"), model.needsHelper ? L("Не установлен", "Not installed") : L("Установлен", "Installed"), model.needsHelper),
            (L("Память", "Memory"), info.memory, false),
            (L("Вентиляторы", "Fans"), "\(model.fans.count) · " + groupedRPM(limits.lowerBound) + "–" + groupedRPM(limits.upperBound) + " rpm", false),
            (L("Датчики", "Sensors"), L("найдено \(model.sensors.count)", "\(model.sensors.count) found"), false),
            (L("Аптайм", "Uptime"), uptime, false)
        ]
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 18), count: columns), alignment: .leading, spacing: 5) {
            ForEach(Array(rows.prefix(columns == 2 ? 8 : 4).enumerated()), id: \.offset) { _, row in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(row.0).foregroundStyle(Tone.text2).fixedSize()
                    Spacer(minLength: 0)
                    Text(row.1).fontWeight(.medium).foregroundStyle(row.2 ? Tone.warn : Tone.text).lineLimit(1).truncationMode(.tail)
                }
                .font(.ui(11.5)).monospacedDigit()
            }
        }
    }

    private var uptime: String {
        let minutes = Int(ProcessInfo.processInfo.systemUptime / 60)
        let d = minutes / 1440, h = minutes / 60 % 24, m = minutes % 60
        return d > 0 ? L("\(d) д \(h) ч", "\(d) d \(h) h") : L("\(h) ч \(m) мин", "\(h) h \(m) min")
    }
}

private struct HistoryWidget: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let values = model.rpmHistory
        let average = values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(values.isEmpty ? "—" : groupedRPM(Int(average))).font(.ui(20, .semibold))
                    Text(L(" сред.", " avg")).font(.ui(11)).foregroundStyle(Tone.text2)
                }
                Text(L("пик ", "peak ") + (values.max().map { groupedRPM(Int($0)) } ?? "—")).font(.ui(12)).foregroundStyle(Tone.text2)
            }
            .monospacedDigit()
            let accent = model.accent
            let top = Double(model.limits.upperBound), floor = Double(max(0, model.limits.lowerBound - 300))
            Canvas { context, size in
                guard values.count > 1 else { return }
                var line = Path()
                for (i, r) in values.enumerated() {
                    let p = CGPoint(x: CGFloat(i) / CGFloat(values.count - 1) * size.width,
                                    y: size.height - 2 - CGFloat((min(top, max(floor, r)) - floor) / (top - floor)) * (size.height - 4))
                    i == 0 ? line.move(to: p) : line.addLine(to: p)
                }
                var area = line
                area.addLine(to: CGPoint(x: size.width, y: size.height))
                area.addLine(to: CGPoint(x: 0, y: size.height))
                area.closeSubpath()
                context.fill(area, with: .color(accent.opacity(0.16)))
                context.stroke(line, with: .color(accent), style: StrokeStyle(lineWidth: 1.8, lineJoin: .round))
            }
            .frame(height: 44)
            .accessibilityLabel(L("Обороты за 5 минут", "Fan speed, last 5 minutes"))
        }
    }
}

private struct PowerWidget: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let power = model.power
        if let total = power.system {
            let gpu = min(total, power.gpu ?? 0)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(String(format: "%.1f", total)).font(.ui(26, .semibold)).tracking(-0.5)
                    Text(" W").font(.ui(12)).foregroundStyle(Tone.text2)
                }
                .monospacedDigit()
                part("GPU", gpu, total, Tone.cyan, available: power.gpu != nil)
                part(L("Прочее", "Rest"), total - gpu, total, model.accent, available: true)
            }
        } else {
            Text(L("Этот Mac не сообщает мощность", "This Mac does not report power")).font(.ui(11.5)).foregroundStyle(Tone.text3)
        }
    }

    private func part(_ name: String, _ watts: Double, _ total: Double, _ color: Color, available: Bool) -> some View {
        HStack(spacing: 8) {
            Text(name).foregroundStyle(Tone.text2).frame(width: 42, alignment: .leading)
            Bar(fraction: available ? watts / max(1, total) : 0, color: color, height: 5)
            Text(available ? String(format: "%.1f W", watts) : "—").frame(width: 46, alignment: .trailing)
        }
        .font(.ui(11.5)).monospacedDigit()
    }
}

private struct QuickWidget: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 4) {
            action(model.boost ? L("Остановить буст", "Stop boost") : L("Буст на 5 мин", "Boost 5 min"), "bolt.fill", on: model.boost, action: model.onBoost)
            ForEach(["gaming", "silent"], id: \.self) { id in
                action(L("Сценарий «\(model.scenarioName(id))»", "\(model.scenarioName(id)) scenario"), Scenario.symbol(id),
                       on: model.isAdaptive && model.prefs.scenarioID == id && !model.boost) {
                    model.onSelect(CoolingPreset.adaptiveID)
                    model.onScenario(id)
                }
            }
        }
    }

    private func action(_ title: String, _ symbol: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.ui(12))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(FlatButtonStyle(fill: on ? model.accent : Tone.card2, foreground: on ? .white : Tone.text,
                                     height: 24, padding: 9, radius: 7, font: .ui(12)))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct HeatWidget: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let palette = ["#147EFB", "#1F9BD8", "#8E8E93", "#BF5AF2", "#E87D0D"]
        if model.heat.isEmpty {
            Text(L("Собираем загрузку процессов…", "Sampling process load…")).font(.ui(11.5)).foregroundStyle(Tone.text3)
        }
        VStack(spacing: 7) {
            ForEach(model.heat, id: \.pid) { source in
                let name = NSRunningApplication(processIdentifier: source.pid)?.localizedName ?? source.name
                HStack(spacing: 8) {
                    Text(String(name.prefix(1)).uppercased()).font(.ui(10, .bold)).foregroundStyle(.white)
                        .frame(width: 18, height: 18)
                        .background(Color(hex: palette[name.unicodeScalars.reduce(0) { $0 + Int($1.value) } % palette.count]), in: RoundedRectangle(cornerRadius: 5))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(name).lineLimit(1)
                        Bar(fraction: source.percent / 100, color: model.accent)
                    }
                    Text("\(Int(source.percent.rounded()))%").foregroundStyle(Tone.text2).frame(width: 40, alignment: .trailing)
                }
                .font(.ui(12)).monospacedDigit()
                .accessibilityElement(children: .combine)
            }
        }
    }
}

// MARK: - Texts shared with the popover

extension AppModel {
    var statusPill: (text: String, color: Color) {
        if needsHelper { return (L("Нужен помощник", "Helper needed"), Tone.warn) }
        if boost { return ("Boost", Color(hex: "#FF9F0A")) }
        if selectedID == CoolingPreset.system.id { return (L("Управляет macOS", "macOS in control"), Tone.text3) }
        if activeID == selectedID { return (L("Управляет", "Controlling"), Tone.green) }
        return (L("Запуск…", "Starting…"), Tone.text3)
    }

    var profileSubtitle: String {
        let preset = selected
        let params = activeParams
        if needsHelper {
            return isAdaptive && params != nil
                ? L("Только советует · \(scenarioLabel) держал бы \(params!.target)°", "Advising only · \(scenarioLabel) would hold \(params!.target)°")
                : L("«\(preset.displayName)» начнёт работу после установки помощника", "\(preset.displayName) starts once the helper is installed")
        }
        if boost { return L("Все вентиляторы на максимуме", "All fans at full speed") }
        switch preset.id {
        case CoolingPreset.adaptiveID:
            guard let params else { return scenarioLabel }
            return L("\(scenarioLabel) · держит \(params.target)° · до \(groupedRPM(params.ceiling)) rpm",
                     "\(scenarioLabel) · holds \(params.target)° · up to \(groupedRPM(params.ceiling)) rpm")
        case CoolingPreset.system.id: return L("Вентиляторы идут по стандартной кривой Apple", "Fans follow the default Apple curve")
        case CoolingPreset.silentID:
            let cap = preset.rules.first.flatMap { rule -> Int? in if case let .points(_, pts) = rule { return pts.last?.rpm }; return nil }
            return L("Вентиляторы не выше ", "Fans stay under ") + groupedRPM(cap ?? 2200) + " RPM"
        case CoolingPreset.turbo.id: return L("Все вентиляторы на максимуме", "All fans at full speed")
        default:
            switch preset.rules.first {
            case let .fixed(rpm)?: return L("Фиксированно ", "Fixed ") + groupedRPM(rpm) + " RPM"
            case let .adaptive(_, goal, cap)?: return "Adaptive · " + goal.displayName + L(" · предел ", " · ceiling ") + groupedRPM(cap)
            default: return L("Своя кривая", "Custom curve") + (preset.linkedFans ? "" : L(" · вентиляторы раздельно", " · fans separate"))
            }
        }
    }

    func scenarioSummary(_ id: String) -> String {
        if id == Scenario.autoID { return L("Сейчас ", "Now ") + scenarioName(autoScenarioID) }
        guard let p = scenario(id)?.params(limits: limits) else { return "" }
        return L("держит \(p.target)° · ≤ \(groupedRPM(p.ceiling)) rpm", "holds \(p.target)° · ≤ \(groupedRPM(p.ceiling)) rpm")
    }

    var forecast: Forecast {
        let setpoint = isAdaptive && !boost && !needsHelper ? activeParams.map { Double($0.target) } : nil
        return Forecast(history: history, now: cpu, trend: trend, minutes: Double(prefs.lookAheadMinutes), setpoint: setpoint)
    }

    /// Forecast widget and popover status, as in the design.
    var forecastText: (title: String, subtitle: String) {
        let peak = Int(forecast.peak.rounded())
        let target = targets.first.flatMap { $0 } ?? fans.first?.actual ?? 0
        let rpm = groupedRPM(target)
        let minutes = prefs.lookAheadMinutes
        if needsHelper {
            return (L("Поднял бы до \(rpm) RPM сейчас", "Would ramp to \(rpm) RPM now"),
                    L("Прогноз \(peak)° через ~\(minutes) мин. Установите помощника, чтобы он действовал.",
                      "Predicted \(peak)° in ~\(minutes) min. Install the helper to let it act."))
        }
        if boost {
            let back = boostReturnName ?? CoolingPreset.system.displayName
            return (L("Буст — полная скорость", "Boost — full speed"), L("Затем вернётся «\(back)»", "Then back to \(back)"))
        }
        guard isAdaptive, let setpoint = activeParams?.target else {
            return (L("Управляет «\(selected.displayName)»", "\(selected.displayName) is in control"),
                    L("Прогноз продолжает работать для сравнения", "Forecast keeps running so you can compare"))
        }
        let why = prefs.scenarioID == Scenario.autoID && !autoReason.isEmpty
            ? L("Auto выбрал «\(scenarioName(autoScenarioID))»: \(autoReason). ", "Auto chose \(scenarioName(autoScenarioID)): \(autoReason). ") : ""
        if Double(peak) > Double(setpoint) + 1.5 {
            return (L("Прогноз \(peak)° через ~\(minutes) мин", "Predicted \(peak)° in ~\(minutes) min"),
                    why + L("Заранее поднимаем до \(rpm) rpm.", "Ramping to \(rpm) rpm early."))
        }
        if let now = cpu, now < Double(setpoint) - 6 {
            return (L("Прохладно", "Running cool"), why + L("Снижаем до \(rpm) rpm.", "Easing to \(rpm) rpm."))
        }
        return (L("Держим \(setpoint)°", "Holding \(setpoint)°"), why + L("Ровно на \(rpm) rpm.", "Steady at \(rpm) rpm."))
    }

    /// Six headline sensors: P- and E-core averages, GPU, SSD, battery, then whatever else is read.
    var sensorSummary: [(String, Double?)] {
        let s = sensors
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
