import SwiftUI

/// Adaptive AI scenarios: how much the controller trades noise for cooling (V3 design).
struct ScenariosView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let ids = [Scenario.autoID] + model.scenarios.map(\.id)
        let selected = ids.contains(model.scenarioCard) ? model.scenarioCard : Scenario.autoID
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button { model.screen = .dashboard } label: {
                    Image(systemName: "chevron.left").font(.ui(12, .bold))
                        .frame(width: 30, height: 30).background(Tone.card2, in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(L("Назад к дашборду", "Back to dashboard"))
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Сценарии Adaptive AI", "Adaptive AI scenarios")).font(.ui(17, .bold)).accessibilityAddTraits(.isHeader)
                    Text(L("Сценарий задаёт, сколько шума AI готов отдать за охлаждение.",
                           "Each scenario sets how much the AI trades noise for cooling."))
                        .font(.ui(11.5)).foregroundStyle(Tone.text2)
                }
                Spacer()
                HStack(spacing: 6) {
                    Circle().fill(Tone.green).frame(width: 6, height: 6)
                    Text(L("Сейчас: ", "Now: ")).foregroundStyle(Tone.text2)
                        + Text(model.isAdaptive ? model.scenarioLabel : model.selected.displayName).foregroundStyle(Tone.text).fontWeight(.semibold)
                }
                .font(.ui(11.5)).lineLimit(1)
                .padding(.horizontal, 10).frame(height: 24)
                .background(Tone.card2, in: Capsule())
            }
            .frame(minHeight: 40)

            HStack(alignment: .top, spacing: 12) {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(ids, id: \.self) { ScenarioCard(id: $0, selected: $0 == selected) }
                        Button(action: model.addScenario) {
                            Label(L("Новый сценарий", "New scenario"), systemImage: "plus").font(.ui(12.5)).foregroundStyle(Tone.text2)
                                .frame(maxWidth: .infinity, minHeight: 34)
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Tone.track, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .scrollIndicators(.never)
                .frame(width: 214)

                ScrollView {
                    ScenarioDetail(id: selected).padding(.trailing, 2)
                }
                .scrollIndicators(.automatic)
            }
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 16)
    }
}

private struct ScenarioCard: View {
    let id: String
    let selected: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        let badge = self.badge
        Button { model.scenarioCard = id } label: {
            HStack(spacing: 10) {
                Image(systemName: Scenario.symbol(id)).font(.ui(13, .semibold))
                    .foregroundStyle(selected ? Color.white : model.accent)
                    .frame(width: 28, height: 28)
                    .background(selected ? model.accent : Tone.card2, in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(model.scenarioName(id)).font(.ui(13, .semibold)).lineLimit(1)
                        if let badge {
                            Text(badge.text).font(.ui(9.5, .bold)).tracking(0.4)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(badge.color.opacity(0.2), in: RoundedRectangle(cornerRadius: 4))
                                .foregroundStyle(badge.color)
                        }
                    }
                    Text(model.scenarioSummary(id)).font(.ui(11)).foregroundStyle(Tone.text2).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 7).frame(minHeight: 52)
            .background(selected ? Tone.card : .clear, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? model.accent : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            if model.scenario(id)?.isBuiltIn == false {
                Button(L("Удалить сценарий", "Delete scenario"), role: .destructive) { model.deleteScenario(id) }
            }
        }
    }

    private var badge: (text: String, color: Color)? {
        if model.isAdaptive && model.prefs.scenarioID == id { return (L("АКТИВЕН", "IN USE"), Tone.green) }
        if model.isAdaptive && model.prefs.scenarioID == Scenario.autoID && model.autoScenarioID == id { return (L("ЧЕРЕЗ AUTO", "VIA AUTO"), Tone.green) }
        if model.scenario(id)?.tuned == true { return (L("ПОДОБРАН", "TUNED"), model.accent) }
        return nil
    }
}

private struct ScenarioDetail: View {
    let id: String
    @Environment(AppModel.self) private var model
    @State private var fineTune = false

    var body: some View {
        let inUse = model.isAdaptive && model.prefs.scenarioID == id
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: Scenario.symbol(id)).font(.ui(15, .semibold)).foregroundStyle(.white)
                    .frame(width: 34, height: 34).background(model.accent, in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 1) {
                    if let scenario = model.scenario(id), !scenario.isBuiltIn {
                        TextField(L("Название", "Name"), text: Binding(get: { scenario.name }, set: { name in
                            model.updateScenario(id) { $0.name = String(name.prefix(32)) } }))
                            .textFieldStyle(.plain).font(.ui(15, .bold))
                    } else {
                        Text(model.scenarioName(id)).font(.ui(15, .bold))
                    }
                    Text(Scenario.description(id)).font(.ui(11.5)).foregroundStyle(Tone.text2)
                }
                Spacer()
                Button(inUse ? L("Используется", "In use") : L("Включить", "Use now")) {
                    model.onSelect(CoolingPreset.adaptiveID)
                    model.onScenario(id)
                }
                .buttonStyle(FlatButtonStyle(fill: inUse ? Tone.card2 : model.accent, foreground: inUse ? Tone.text2 : .white,
                                             height: 28, padding: 12, radius: 7, font: .ui(12.5, .semibold)))
                .disabled(inUse)
            }
            if id == Scenario.autoID {
                AutoPane()
            } else if let scenario = model.scenario(id) {
                PriorityCard(scenario: scenario)
                FineTuneCard(scenario: scenario, open: $fineTune)
                TriggersCard(scenario: scenario)
                SweetSpotCard(scenario: scenario)
            }
        }
        .onChange(of: id) { fineTune = false }
    }
}

@MainActor private func panel<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 6) { content() }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
}

// MARK: Auto

private struct AutoPane: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 10) {
            panel {
                Text(L("Выбирает сценарий по тому, чем вы заняты", "Picks a scenario from what you are doing")).font(.ui(12.5, .semibold))
                (Text(L("Сейчас: ", "Right now: ")).foregroundStyle(Tone.text2)
                 + Text((model.autoReason.isEmpty ? "…" : model.autoReason) + " → " + model.scenarioName(model.autoScenarioID)).fontWeight(.semibold))
                    .font(.ui(11.5))
            }
            VStack(spacing: 0) {
                ForEach(Array(AutoCategory.allCases.enumerated()), id: \.element) { index, category in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(category.title).font(.ui(12.5))
                            Text(category.hint).font(.ui(11)).foregroundStyle(Tone.text2)
                        }
                        Spacer()
                        Image(systemName: "arrow.right").font(.ui(11, .semibold)).foregroundStyle(Tone.text2)
                        Picker(L("Сценарий для: ", "Scenario for ") + category.title, selection: Binding(
                            get: { model.prefs.autoMap[category.rawValue] ?? AutoCategory.defaultMap[category.rawValue] ?? "efficient" },
                            set: { value in var map = model.prefs.autoMap; map[category.rawValue] = value; model.pref(\.autoMap).wrappedValue = map })) {
                            ForEach(model.scenarios) { Text($0.displayName).tag($0.id) }
                        }
                        .labelsHidden().frame(width: 130)
                    }
                    .frame(minHeight: 44)
                    .overlay(alignment: .top) { if index > 0 { Rectangle().fill(Tone.separator).frame(height: 1) } }
                }
            }
            .padding(.horizontal, 14)
            .card()
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(L("Учиться на моих переключениях", "Learn from my overrides")).font(.ui(12.5))
                    Text(L("Если вы сменили сценарий вручную, Auto запомнит его для этого приложения",
                           "When you switch scenario by hand, Auto remembers it for that app"))
                        .font(.ui(11)).foregroundStyle(Tone.text2)
                }
                Spacer()
                SwitchToggle(isOn: model.pref(\.learnPerApp), label: L("Учиться на моих переключениях", "Learn from my overrides"))
            }
            .padding(.horizontal, 14).frame(minHeight: 44)
            .card()
        }
    }
}

// MARK: Manual scenario

private struct PriorityCard: View {
    let scenario: Scenario
    @Environment(AppModel.self) private var model

    var body: some View {
        let params = scenario.params(limits: model.limits)
        panel {
            HStack(alignment: .firstTextBaseline) {
                Text(L("Что важнее?", "What matters more?")).font(.ui(12.5, .semibold))
                Spacer()
                Text(scenario.manual ? L("Свои значения", "Custom values") : Scenario.priorityLabel(scenario.priority))
                    .font(.ui(12, .semibold)).foregroundStyle(model.accent)
            }
            Slider(value: Binding(get: { Double(scenario.priority) }, set: { value in
                model.updateScenario(scenario.id) { $0.priority = Int(value.rounded()); $0.manual = false; $0.tuned = false }
            }), in: 0...100)
            .accessibilityLabel(L("Тишина или охлаждение", "Silence or cooling"))
            .accessibilityValue(Scenario.priorityLabel(scenario.priority))
            HStack {
                Label(L("Тишина", "Silence"), systemImage: "leaf")
                Spacer()
                Label(L("Охлаждение", "Cooling"), systemImage: "snowflake").labelStyle(TrailingIcon())
            }
            .font(.ui(11)).foregroundStyle(Tone.text2)
            HStack(spacing: 6) {
                readout(L("Держит", "Holds"), displayDegrees(Double(params.target), digits: 0) + "°")
                readout(L("До", "Up to"), groupedRPM(params.ceiling) + " rpm")
                readout(L("Шум", "Noise"), Scenario.noise(ceiling: params.ceiling, limits: model.limits))
            }
            .padding(.top, 2)
        }
    }

    private func readout(_ label: String, _ value: String) -> some View {
        (Text(label + " ").foregroundStyle(Tone.text2) + Text(value).foregroundStyle(Tone.text).fontWeight(.semibold))
            .font(.ui(11.5)).monospacedDigit()
            .padding(.horizontal, 9).frame(height: 24)
            .background(Tone.card2, in: Capsule())
    }
}

private struct TrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.title; configuration.icon }
    }
}

private struct FineTuneCard: View {
    let scenario: Scenario
    @Binding var open: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        let limits = model.limits
        let params = scenario.params(limits: limits)
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.snappy(duration: 0.2)) { open.toggle() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right").font(.ui(10, .bold)).rotationEffect(.degrees(open ? 90 : 0))
                    Text(L("Тонкая настройка", "Fine-tune")).font(.ui(12.5, .semibold))
                    Spacer()
                    Text(scenario.manual ? L("свои значения", "custom values") : L("следует за слайдером", "follows the slider"))
                        .font(.ui(11)).foregroundStyle(Tone.text3)
                }
                .padding(.horizontal, 14).frame(height: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(open ? .isSelected : [])
            if open {
                VStack(spacing: 0) {
                    slider(L("Держать температуру", "Hold temperature"), 50...90, step: 1,
                           value: Binding(get: { Double(params.target) }, set: { v in manual { $0.target = Int(v.rounded()) } }),
                           text: displayDegrees(Double(params.target), digits: 0) + "°")
                    slider(L("Предел шума", "Noise ceiling"), Double(limits.lowerBound + 50)...Double(limits.upperBound), step: 50,
                           value: Binding(get: { Double(params.ceiling) }, set: { v in manual { $0.ceiling = Int((v / 50).rounded()) * 50 } }),
                           text: groupedRPM(params.ceiling) + " rpm")
                    row(L("Реакция", "Response")) {
                        Segmented(options: ScenarioResponse.allCases.map { ($0, $0.displayName) },
                                  selection: Binding(get: { params.response }, set: { r in manual { $0.response = r } }),
                                  height: 28, well: Tone.card2, label: L("Реакция", "Response"))
                    }
                    row(L("Охлаждать перед пиками", "Pre-cool before spikes"),
                        sub: L("Разгоняет чуть раньше, когда предсказывает нагрев", "Ramps a little early when it predicts heat")) {
                        SwitchToggle(isOn: Binding(get: { scenario.preCool }, set: { on in model.updateScenario(scenario.id) { $0.preCool = on } }),
                                     label: L("Охлаждать перед пиками", "Pre-cool before spikes"))
                    }
                    if scenario.manual {
                        HStack {
                            Spacer()
                            Button(L("Вернуть к слайдеру", "Reset to the slider")) {
                                model.updateScenario(scenario.id) { $0.manual = false; $0.tuned = false }
                            }
                            .buttonStyle(.plain).font(.ui(12)).foregroundStyle(model.accent)
                        }
                        .padding(.vertical, 6)
                    }
                }
                .padding(.horizontal, 14).padding(.bottom, 6)
            }
        }
        .card()
    }

    private func manual(_ change: @escaping (inout Scenario) -> Void) {
        let limits = model.limits
        model.updateScenario(scenario.id) { s in s.makeManual(limits: limits); change(&s); s.tuned = false }
    }

    private func slider(_ label: String, _ range: ClosedRange<Double>, step: Double, value: Binding<Double>, text: String) -> some View {
        HStack(spacing: 12) {
            Text(label).font(.ui(12.5)).frame(width: 130, alignment: .leading)
            Slider(value: value, in: range, step: step)
                .accessibilityLabel(label)
            Text(text).font(.ui(12)).monospacedDigit().frame(width: 74, alignment: .trailing)
        }
        .frame(minHeight: 38)
        .overlay(alignment: .top) { Rectangle().fill(Tone.separator).frame(height: 1) }
    }

    private func row<Trailing: View>(_ label: String, sub: String? = nil, @ViewBuilder _ trailing: () -> Trailing) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.ui(12.5))
                if let sub { Text(sub).font(.ui(11)).foregroundStyle(Tone.text2) }
            }
            Spacer()
            trailing()
        }
        .frame(minHeight: 38)
        .overlay(alignment: .top) { Rectangle().fill(Tone.separator).frame(height: 1) }
    }
}

private struct TriggersCard: View {
    let scenario: Scenario
    @Environment(AppModel.self) private var model

    var body: some View {
        let unused = ScenarioTrigger.allCases.filter { !scenario.triggers.contains($0) }
        panel {
            HStack {
                Text(L("Включается, когда", "Turns on when")).font(.ui(12.5, .semibold))
                Spacer()
                Text(L("в режиме Auto", "in Auto")).font(.ui(11)).foregroundStyle(Tone.text3)
            }
            HStack(spacing: 6) {
                ForEach(scenario.triggers, id: \.self) { trigger in
                    HStack(spacing: 4) {
                        Text(trigger.displayName)
                        Button { model.updateScenario(scenario.id) { $0.triggers.removeAll { $0 == trigger } } } label: {
                            Image(systemName: "xmark").font(.ui(8, .heavy)).frame(width: 20, height: 20).contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L("Убрать ", "Remove ") + trigger.displayName)
                    }
                    .font(.ui(12)).padding(.leading, 10).padding(.trailing, 4).frame(height: 26)
                    .background(model.accent.opacity(0.15), in: Capsule())
                }
                if !unused.isEmpty {
                    Menu {
                        ForEach(unused, id: \.self) { trigger in
                            Button(trigger.displayName) { model.updateScenario(scenario.id) { $0.triggers.append(trigger) } }
                        }
                    } label: {
                        Text("+ " + L("Условие", "Condition")).font(.ui(12)).foregroundStyle(Tone.text2)
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .padding(.horizontal, 10).frame(height: 26)
                    .overlay(Capsule().strokeBorder(Tone.track, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                }
            }
        }
    }
}

// MARK: Sweet spot

private struct SweetSpotCard: View {
    let scenario: Scenario
    @Environment(AppModel.self) private var model

    var body: some View {
        let run = model.tune?.scenarioID == scenario.id ? model.tune : nil
        let busy = model.tune != nil && run == nil
        let sweet = Scenario.sweetSpot(scenario.tune, priority: scenario.priority)
        panel {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.ui(12, .semibold)).foregroundStyle(model.accent)
                Text(L("Найти золотую середину", "Find the sweet spot")).font(.ui(12.5, .semibold))
                Spacer()
                Text(run.map { "\(Int($0.progress * 100))%" } ?? (sweet != nil ? L("готово", "done") : L("~2 мин", "~2 min")))
                    .font(.ui(11)).foregroundStyle(Tone.text3).monospacedDigit()
            }
            if let run {
                Text(run.stepText).font(.ui(12))
                ProgressView(value: run.progress).progressViewStyle(.linear)
                    .accessibilityLabel(L("Подбор", "Tuning"))
                Button(L("Отмена", "Cancel"), action: model.onCancelTune)
                    .buttonStyle(FlatButtonStyle(fill: Tone.card2, height: 26, padding: 10, radius: 7, font: .ui(12)))
            } else if let sweet {
                TuneChart(points: scenario.tune, sweet: sweet, limits: model.limits)
                    .frame(height: 80)
                    .accessibilityElement()
                    .accessibilityLabel(L("Температура CPU по оборотам; золотая середина на \(groupedRPM(sweet.rpm)) rpm",
                                          "CPU temperature by fan speed; sweet spot at \(groupedRPM(sweet.rpm)) rpm"))
                let coolest = scenario.tune.map(\.celsius).min() ?? sweet.celsius
                let gain = max(1, Int((sweet.celsius - coolest).rounded()))
                Text(L("Золотая середина \(groupedRPM(sweet.rpm)) rpm держит около \(Int(sweet.celsius.rounded()))°. Полная скорость дала бы всего на \(gain)° меньше и гораздо громче.",
                       "Sweet spot \(groupedRPM(sweet.rpm)) rpm holds about \(Int(sweet.celsius.rounded()))°. Full speed would be only \(gain)° cooler and much louder."))
                    .font(.ui(12)).fixedSize(horizontal: false, vertical: true)
                let applied = scenario.tuned && scenario.manual && scenario.ceiling == sweet.rpm
                HStack(spacing: 6) {
                    Button(applied ? L("Применено к «\(scenario.displayName)»", "Applied to \(scenario.displayName)")
                                   : L("Применить к «\(scenario.displayName)»", "Apply to \(scenario.displayName)")) {
                        model.updateScenario(scenario.id) {
                            $0.manual = true
                            $0.ceiling = sweet.rpm
                            $0.target = min(90, Int(sweet.celsius.rounded()) + 1)
                            $0.tuned = true
                        }
                    }
                    .buttonStyle(FlatButtonStyle(fill: applied ? Tone.green : model.accent, foreground: .white, height: 28, padding: 12,
                                                 radius: 7, font: .ui(12.5, .semibold)))
                    Button(L("Запустить снова", "Run again")) { model.onRunTune(scenario.id) }
                        .buttonStyle(FlatButtonStyle(fill: Tone.card2, height: 28, padding: 12, radius: 7, font: .ui(12.5)))
                        .disabled(busy || model.needsHelper)
                }
            } else {
                Text(L("Поднимает обороты от минимума до максимума, меряя температуру, и выбирает самую тихую скорость, которая ещё хорошо охлаждает для «\(scenario.displayName)». Около 2 минут; лучше запускать под обычной нагрузкой.",
                       "Steps the fans from low to high while it measures temperature, then picks the quietest speed that still cools well for \(scenario.displayName). Takes about 2 minutes; best run under your usual load."))
                    .font(.ui(11.5)).foregroundStyle(Tone.text2).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button(L("Запустить", "Run tune")) { model.onRunTune(scenario.id) }
                        .buttonStyle(FlatButtonStyle(fill: model.accent, foreground: .white, height: 28, padding: 12, radius: 7,
                                                     font: .ui(12.5, .semibold)))
                        .disabled(busy || model.needsHelper)
                    if model.needsHelper {
                        Text(L("Нужен помощник", "Needs the helper")).font(.ui(11)).foregroundStyle(Tone.warn)
                    }
                }
            }
        }
    }
}

private struct TuneChart: View {
    let points: [TunePoint]
    let sweet: TunePoint
    let limits: ClosedRange<Int>
    @Environment(AppModel.self) private var model

    var body: some View {
        let sorted = points.sorted { $0.rpm < $1.rpm }
        let hot = (sorted.map(\.celsius).max() ?? 80) + 2, cold = (sorted.map(\.celsius).min() ?? 50) - 2
        let accent = model.accent, text = Tone.text, track = Tone.track, card = Tone.card, muted = Tone.text3
        Canvas { context, size in
            let left: CGFloat = 30, bottom = size.height - 14
            func x(_ rpm: Int) -> CGFloat { left + CGFloat(rpm - limits.lowerBound) / CGFloat(max(1, limits.upperBound - limits.lowerBound)) * (size.width - left - 6) }
            func y(_ t: Double) -> CGFloat { 8 + CGFloat((hot - t) / max(1, hot - cold)) * (bottom - 8) }
            var axis = Path(); axis.move(to: CGPoint(x: left, y: bottom)); axis.addLine(to: CGPoint(x: size.width - 6, y: bottom))
            context.stroke(axis, with: .color(track))
            var curve = Path()
            for (i, p) in sorted.enumerated() {
                i == 0 ? curve.move(to: CGPoint(x: x(p.rpm), y: y(p.celsius))) : curve.addLine(to: CGPoint(x: x(p.rpm), y: y(p.celsius)))
            }
            context.stroke(curve, with: .color(text.opacity(0.8)), style: StrokeStyle(lineWidth: 1.8, lineJoin: .round))
            var marker = Path(); marker.move(to: CGPoint(x: x(sweet.rpm), y: 8)); marker.addLine(to: CGPoint(x: x(sweet.rpm), y: bottom))
            context.stroke(marker, with: .color(accent), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            let dot = Path(ellipseIn: CGRect(x: x(sweet.rpm) - 5, y: y(sweet.celsius) - 5, width: 10, height: 10))
            context.fill(dot, with: .color(accent))
            context.stroke(dot, with: .color(card), lineWidth: 2)
            let font = Font.ui(10)
            context.draw(Text("\(Int(hot.rounded()))°").font(font).foregroundColor(muted), at: CGPoint(x: left - 4, y: 10), anchor: .trailing)
            context.draw(Text("\(Int(cold.rounded()))°").font(font).foregroundColor(muted), at: CGPoint(x: left - 4, y: bottom), anchor: .trailing)
            context.draw(Text(groupedRPM(limits.lowerBound) + " rpm").font(font).foregroundColor(muted), at: CGPoint(x: left, y: size.height), anchor: .bottomLeading)
            context.draw(Text(groupedRPM(limits.upperBound) + " rpm").font(font).foregroundColor(muted), at: CGPoint(x: size.width - 6, y: size.height), anchor: .bottomTrailing)
            let flip = x(sweet.rpm) > size.width * 0.75
            context.draw(Text(L("середина", "sweet spot")).font(.ui(11, .bold)).foregroundColor(accent),
                         at: CGPoint(x: x(sweet.rpm) + (flip ? -8 : 8), y: y(sweet.celsius) - 8), anchor: flip ? .bottomTrailing : .bottomLeading)
        }
    }
}
