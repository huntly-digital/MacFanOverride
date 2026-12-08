import SwiftUI

struct PresetEditorView: View {
    @Environment(AppModel.self) private var model
    @State private var side = 0
    @State private var test = 72.0
    @State private var iconsOpen = false
    @State private var askDelete = false
    @State private var error: String?

    var body: some View {
        @Bindable var model = model
        if let draft = Binding($model.draft) {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    titleRow(draft)
                    Segmented(options: [(EditorDraft.Mode.curve, L("Кривая по температуре", "Temperature curve")),
                                        (.fixed, L("Фиксированная скорость", "Fixed speed")), (.ai, "Adaptive AI")],
                              selection: draft.mode, stretch: true, fontSize: 12.5, label: L("Режим", "Mode"))
                    HStack(spacing: 0) {
                        Group {
                            switch draft.wrappedValue.mode {
                            case .curve: curvePane(draft)
                            case .fixed: fixedPane(draft)
                            case .ai: aiPane(draft)
                            }
                        }
                        .padding(.horizontal, 12).padding(.vertical, 10)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        previewPane(draft.wrappedValue)
                    }
                    .frame(height: 252)
                    .card()
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    behaviourRow(draft)
                    triggerRow(draft)
                }
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)
                .frame(maxHeight: .infinity, alignment: .top)
                footer(draft.wrappedValue)
            }
            .onChange(of: draft.wrappedValue) { error = nil }
        }
    }

    // MARK: Title

    private func titleRow(_ draft: Binding<EditorDraft>) -> some View {
        HStack(spacing: 8) {
            Button { iconsOpen.toggle() } label: {
                Image(systemName: presetSymbol(draft.wrappedValue.icon)).font(.ui(15, .medium)).foregroundStyle(.white)
                    .frame(width: 34, height: 34).background(model.accent, in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("Выбрать значок", "Choose icon"))
            .popover(isPresented: $iconsOpen, arrowEdge: .bottom) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(32), spacing: 4), count: 5), spacing: 4) {
                    ForEach(presetIconKeys, id: \.self) { key in
                        let on = draft.wrappedValue.icon == key
                        Button { draft.wrappedValue.icon = key; iconsOpen = false } label: {
                            Image(systemName: presetSymbol(key)).foregroundStyle(on ? Color.white : Tone.soft)
                                .frame(width: 32, height: 32).background(on ? model.accent : .clear, in: RoundedRectangle(cornerRadius: 7))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(key)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(6)
            }
            TextField(L("Название пресета", "Name your preset"), text: draft.name)
                .textFieldStyle(.plain).font(.ui(15, .semibold))
                .padding(.horizontal, 10).frame(height: 34)
                .background(Tone.card, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(nameEmpty(draft.wrappedValue) ? Color(hex: "#5A5A60") : .clear))
                .accessibilityLabel(L("Название пресета", "Preset name"))
            Button {
                draft.wrappedValue.linked.toggle()
                if draft.wrappedValue.linked { draft.wrappedValue.right = draft.wrappedValue.left }
                side = 0
            } label: {
                Label(draft.wrappedValue.linked ? L("Вентиляторы вместе", "Fans linked") : L("Вентиляторы раздельно", "Fans separate"),
                      systemImage: draft.wrappedValue.linked ? "link" : "arrow.triangle.branch")
                    .font(.ui(12.5))
            }
            .buttonStyle(FlatButtonStyle(fill: Tone.control, height: 34, padding: 12, radius: 8))
            .help(L("Одна кривая для обоих вентиляторов", "Link both fans to one curve"))
            .disabled(draft.wrappedValue.mode != .curve)
        }
    }

    // MARK: Curve

    private func curvePane(_ draft: Binding<EditorDraft>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text(L("Начать с", "Start from")).font(.ui(11.5)).foregroundStyle(Tone.text3).padding(.trailing, 2)
                ForEach([(EditorDraft.Shape.quiet, L("Тихо", "Quiet")), (.balanced, L("Баланс", "Balanced")),
                         (.aggressive, L("Агрессивно", "Aggressive"))], id: \.1) { kind, title in
                    Chip(title: title) {
                        let pts = EditorDraft.shape(kind, low: draft.wrappedValue.low, high: draft.wrappedValue.high)
                        if draft.wrappedValue.linked { draft.wrappedValue.left = pts; draft.wrappedValue.right = pts }
                        else if side == 0 { draft.wrappedValue.left = pts } else { draft.wrappedValue.right = pts }
                    }
                }
                Spacer()
                if !draft.wrappedValue.linked {
                    ForEach([(0, L("Левый", "Left"), model.accent), (1, L("Правый", "Right"), Tone.cyan)], id: \.0) { index, title, dot in
                        Button { side = index } label: {
                            HStack(spacing: 5) { Circle().fill(dot).frame(width: 8, height: 8); Text(title) }
                                .font(.ui(11.5)).padding(.horizontal, 8).frame(height: 22)
                                .background(side == index ? Tone.off : Tone.chip, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(side == index ? .isSelected : [])
                    }
                }
            }
            .frame(height: 24)
            CurveChart(draft: draft, side: draft.wrappedValue.linked ? 0 : side, test: test)
                .frame(height: 200)
        }
    }

    // MARK: Fixed

    private func fixedPane(_ draft: Binding<EditorDraft>) -> some View {
        let d = draft.wrappedValue
        let span = d.high - d.low
        return VStack(alignment: .leading, spacing: 12) {
            Spacer()
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(groupedRPM(d.fixed)).font(.system(size: 46, weight: .semibold)).tracking(-1.4).monospacedDigit()
                Text(L("RPM, оба вентилятора", "RPM, both fans")).font(.ui(13)).foregroundStyle(Tone.text2)
            }
            Slider(value: Binding(get: { Double(draft.wrappedValue.fixed) },
                                  set: { draft.wrappedValue.fixed = Int(($0 / 10).rounded()) * 10 }),
                   in: Double(d.low)...Double(d.high))
                .accessibilityLabel(L("Фиксированная скорость", "Fixed speed"))
            HStack(spacing: 6) {
                ForEach([(L("Шёпот", "Whisper"), d.low + span * 9 / 100), (L("Средне", "Medium"), d.low + span * 40 / 100),
                         (L("Максимум", "Max"), d.high)], id: \.0) { title, value in
                    Chip(title: title, height: 24) { draft.wrappedValue.fixed = value }
                }
            }
            Spacer()
        }
        .padding(.horizontal, 8)
    }

    // MARK: Adaptive

    private func aiPane(_ draft: Binding<EditorDraft>) -> some View {
        let d = draft.wrappedValue
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(AdaptiveGoal.allCases, id: \.self) { goal in
                let on = d.goal == goal
                Button { draft.wrappedValue.goal = goal } label: {
                    HStack(spacing: 10) {
                        Circle().strokeBorder(on ? model.accent : Tone.segment, lineWidth: 4).background(Circle().fill(Tone.text))
                            .frame(width: 14, height: 14)
                        Text(goal.displayName).font(.ui(13, .semibold)).frame(width: 78, alignment: .leading)
                        Text(goalDescription(goal)).font(.ui(12)).foregroundStyle(Tone.text2)
                        Spacer()
                    }
                    .padding(.horizontal, 12).frame(height: 40)
                    .background(on ? model.accent.opacity(0.12) : Tone.well, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? model.accent : .clear, lineWidth: 1.5))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            HStack(spacing: 10) {
                Text(L("Предел шума", "Noise ceiling")).font(.ui(12)).foregroundStyle(Tone.soft)
                Slider(value: Binding(get: { Double(draft.wrappedValue.cap) },
                                      set: { draft.wrappedValue.cap = Int(($0 / 50).rounded()) * 50 }),
                       in: Double(min(d.high - 50, max(d.low + 50, 2000)))...Double(d.high))
                    .accessibilityLabel(L("Предел шума", "Noise ceiling"))
                Text(groupedRPM(d.cap) + " rpm").font(.ui(12)).monospacedDigit().frame(width: 70, alignment: .trailing)
            }
            .padding(.top, 6)
            Text(L("Выше 95° предел не действует — охлаждение на полной скорости.", "Above 95° it ignores the ceiling and cools at full speed."))
                .font(.ui(11)).foregroundStyle(Tone.text3)
        }
    }

    private func goalDescription(_ goal: AdaptiveGoal) -> String {
        switch goal {
        case .quiet: return L("Теплее, держит 72°", "Runs warmer, holds 72°")
        case .balanced: return L("Держит 65°, охлаждает до пиков", "Holds 65°, pre-cools before spikes")
        case .cool: return L("Держит 56°, вентиляторы работают больше", "Holds 56°, fans work harder")
        }
    }

    // MARK: Preview

    private func previewPane(_ d: EditorDraft) -> some View {
        let left = d.mode == .ai ? previewAI(d) : d.rpm(side: 0, at: test)
        let right = d.mode == .ai ? left : d.rpm(side: 1, at: test)
        return VStack(spacing: 6) {
            SectionLabel(text: L("Превью", "Preview")).frame(maxWidth: .infinity, alignment: .leading)
            if d.linked || d.mode != .curve {
                SpinningFan(rpm: Double(left), size: 76, hub: model.accent).padding(.top, 6)
                Text(groupedRPM(left)).font(.ui(16, .semibold)).monospacedDigit()
                Text(L("rpm, оба вентилятора", "rpm, both fans")).font(.ui(11)).foregroundStyle(Tone.text3)
            } else {
                HStack(spacing: 8) {
                    previewFan(left, L("Левый", "Left"), model.accent)
                    previewFan(right, L("Правый", "Right"), Tone.cyan)
                }
                .padding(.top, 6)
            }
            Spacer()
            HStack(alignment: .firstTextBaseline) {
                Text(L("Проверить при", "Test at")).font(.ui(11)).foregroundStyle(Tone.text2)
                Spacer()
                Text("\(Int(test))°").font(.ui(13, .semibold)).monospacedDigit().foregroundStyle(Tone.yellow)
            }
            Slider(value: $test, in: 30...100, step: 1).tint(Tone.yellow)
                .accessibilityLabel(L("Проверить при температуре", "Test temperature"))
            Text(L("Применяется после сохранения", "Applies on save")).font(.ui(10.5)).foregroundStyle(Tone.text3)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(width: 140)
        .frame(maxHeight: .infinity)
        .overlay(alignment: .leading) { Rectangle().fill(Tone.separator).frame(width: 1) }
    }

    private func previewAI(_ d: EditorDraft) -> Int {
        FanRule.adaptive(sensorID: "", goal: d.goal, ceiling: d.cap).rpm(at: test, limits: d.low...d.high) ?? d.low
    }

    private func previewFan(_ rpm: Int, _ title: String, _ ring: Color) -> some View {
        VStack(spacing: 4) {
            SpinningFan(rpm: Double(rpm), size: 52, ring: ring, ringWidth: 3)
            Text(groupedRPM(rpm)).font(.ui(12, .semibold)).monospacedDigit()
            Text(title).font(.ui(10.5)).foregroundStyle(Tone.text3)
        }
    }

    // MARK: Behaviour and triggers

    private func behaviourRow(_ draft: Binding<EditorDraft>) -> some View {
        HStack(spacing: 18) {
            HStack {
                Text(L("Разгон", "Ramp up")).font(.ui(12)).foregroundStyle(Tone.soft)
                Spacer()
                Picker(L("Разгон", "Ramp up"), selection: draft.options.ramp) {
                    ForEach(RampSpeed.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .labelsHidden().fixedSize()
            }
            .frame(maxWidth: .infinity)
            HStack(spacing: 4) {
                Text(L("Гистерезис", "Hysteresis")).font(.ui(12)).foregroundStyle(Tone.soft)
                Spacer()
                stepButton("−", L("Меньше гистерезис", "Less hysteresis")) { draft.wrappedValue.options.hysteresis = max(0, draft.wrappedValue.options.hysteresis - 1) }
                Text("±\(draft.wrappedValue.options.hysteresis)°").font(.ui(12.5)).monospacedDigit().frame(width: 32)
                stepButton("+", L("Больше гистерезис", "More hysteresis")) { draft.wrappedValue.options.hysteresis = min(8, draft.wrappedValue.options.hysteresis + 1) }
            }
            .frame(maxWidth: .infinity)
            HStack {
                Text(L("Плавный спад", "Slow spin-down")).font(.ui(12)).foregroundStyle(Tone.soft)
                Spacer()
                SwitchToggle(isOn: draft.options.slowSpinDown, label: L("Плавный спад", "Slow spin-down"))
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 12).frame(height: 40)
        .card(10)
    }

    private func stepButton(_ title: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(FlatButtonStyle(fill: Tone.chip, height: 24, padding: 8, radius: 6, font: .ui(14)))
            .accessibilityLabel(label)
    }

    private func triggerRow(_ draft: Binding<EditorDraft>) -> some View {
        HStack(spacing: 6) {
            Text(L("Включать сам", "Auto-activate")).font(.ui(12)).foregroundStyle(Tone.text2).padding(.trailing, 4)
            ForEach(PresetTrigger.allCases, id: \.self) { trigger in
                let on = draft.wrappedValue.options.triggers.contains(trigger)
                Chip(title: (on ? "✓ " : "+ ") + trigger.displayName, selected: on,
                     fill: on ? model.accent.opacity(0.2) : .clear, foreground: on ? .white : Tone.text2,
                     ring: on ? nil : Tone.off, height: 24) {
                    if on { draft.wrappedValue.options.triggers.removeAll { $0 == trigger } }
                    else { draft.wrappedValue.options.triggers.append(trigger) }
                }
            }
        }
        .frame(minHeight: 26)
    }

    // MARK: Footer

    private func nameEmpty(_ d: EditorDraft) -> Bool { d.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func footer(_ d: EditorDraft) -> some View {
        let editingName = model.presets.first { $0.id == model.editingID }?.name
        return HStack(spacing: 8) {
            if askDelete {
                Text(L("Удалить «\(d.name)»?", "Delete “\(d.name)”?")).font(.ui(12.5))
                Button(L("Оставить", "Keep")) { askDelete = false }
                    .buttonStyle(FlatButtonStyle(fill: Tone.chip, padding: 10))
                Button(L("Удалить", "Delete")) { delete() }
                    .buttonStyle(FlatButtonStyle(fill: Tone.danger, foreground: .white, padding: 10, font: .ui(12.5, .semibold)))
            } else {
                if model.editingID != nil {
                    Button(L("Удалить пресет", "Delete preset")) { askDelete = true }
                        .buttonStyle(FlatButtonStyle(fill: .clear, foreground: Tone.dangerText, padding: 10, font: .ui(12.5)))
                }
                Text(error ?? (nameEmpty(d) ? L("Введите название, чтобы сохранить", "Add a name to save") :
                               editingName.map { L("Изменение «\($0)»", "Editing \($0)") } ?? L("Новый пресет", "New preset")))
                    .font(.ui(11.5)).foregroundStyle(error == nil ? Tone.text3 : Tone.dangerText).lineLimit(2)
            }
            Spacer()
            Button(L("Отмена", "Cancel")) { model.closeEditor() }
                .buttonStyle(FlatButtonStyle())
                .keyboardShortcut(.cancelAction)
            Button(model.editingID == nil ? L("Сохранить и включить", "Save & activate") : L("Сохранить", "Save changes")) { save(d) }
                .buttonStyle(FlatButtonStyle(fill: nameEmpty(d) ? Tone.button : model.accent,
                                             foreground: nameEmpty(d) ? Color(hex: "#8E8E93") : .white, font: .ui(13, .semibold)))
                .disabled(nameEmpty(d))
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 16).frame(height: 50)
        .background(Tone.footer)
        .overlay(alignment: .top) { Rectangle().fill(Tone.separator).frame(height: 1) }
    }

    private func save(_ d: EditorDraft) {
        let preset = d.preset(id: model.editingID, fanCount: model.fans.count, sensors: model.sensors)
        do {
            let saved = try model.onSave(preset, model.editingID)
            model.closeEditor()
            model.showToast(L("«\(saved.name)» сохранён и включён", "“\(saved.name)” saved and active"))
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func delete() {
        guard let id = model.editingID else { return }
        do {
            try model.onDelete(id)
            askDelete = false
            model.closeEditor()
            model.showToast(L("Пресет удалён", "Preset deleted"))
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Curve chart

private struct CurveChart: View {
    @Binding var draft: EditorDraft
    let side: Int
    let test: Double
    @Environment(AppModel.self) private var model
    @State private var selected = 2
    @State private var dragging: Int?
    @FocusState private var focused: Int?

    // Plot rectangle inside the 480×200 design coordinate space.
    private let plot = CGRect(x: 34, y: 6, width: 438, height: 170)

    var body: some View {
        GeometryReader { geo in
            let sx = geo.size.width / 480, sy = geo.size.height / 200
            let points = side == 0 ? draft.left : draft.right
            let ghost = side == 0 ? draft.right : draft.left
            let color = side == 1 ? Tone.cyan : model.accent
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    context.scaleBy(x: sx, y: sy)
                    context.fill(Path(roundedRect: plot, cornerRadius: 5), with: .color(Tone.well))
                    for i in 1...3 {
                        var h = Path(); h.move(to: CGPoint(x: plot.minX, y: plot.minY + plot.height * CGFloat(i) / 4))
                        h.addLine(to: CGPoint(x: plot.maxX, y: plot.minY + plot.height * CGFloat(i) / 4))
                        context.stroke(h, with: .color(Color(hex: "#2F2F34")))
                        let x = px(30 + Double(i) * 20)
                        var v = Path(); v.move(to: CGPoint(x: x, y: plot.minY)); v.addLine(to: CGPoint(x: x, y: plot.maxY))
                        context.stroke(v, with: .color(Color(hex: "#2F2F34")))
                    }
                    let mid = (draft.low + draft.high) / 2
                    for (rpm, y) in [(draft.high, 12.0), (mid, 95.0), (draft.low, 178.0)] {
                        context.draw(axis(String(format: "%.1fk", Double(rpm) / 1000)), at: CGPoint(x: 28, y: y), anchor: .trailing)
                    }
                    for t in [30, 50, 70, 90, 100] {
                        context.draw(axis("\(t)°"), at: CGPoint(x: px(Double(t)), y: 192),
                                     anchor: t == 30 ? .leading : t == 100 ? .trailing : .center)
                    }
                    if !draft.linked {
                        context.stroke(curve(ghost), with: .color(side == 0 ? Tone.cyan : model.accent),
                                       style: StrokeStyle(lineWidth: 1.6, dash: [4, 4]))
                    }
                    var area = curve(points)
                    area.addLine(to: CGPoint(x: plot.maxX, y: plot.maxY)); area.addLine(to: CGPoint(x: plot.minX, y: plot.maxY)); area.closeSubpath()
                    context.fill(area, with: .color(color.opacity(0.13)))
                    context.stroke(curve(points), with: .color(color), style: StrokeStyle(lineWidth: 2.4, lineJoin: .round))
                    var testLine = Path(); testLine.move(to: CGPoint(x: px(test), y: plot.minY)); testLine.addLine(to: CGPoint(x: px(test), y: plot.maxY))
                    context.stroke(testLine, with: .color(Tone.yellow), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    let testRPM = FanRule.points(sensorID: "", points: points).rpm(at: test, limits: draft.low...draft.high) ?? draft.low
                    let dot = Path(ellipseIn: CGRect(x: px(test) - 4, y: py(testRPM) - 4, width: 8, height: 8))
                    context.fill(dot, with: .color(Tone.yellow)); context.stroke(dot, with: .color(Tone.card), lineWidth: 1.5)
                    let sel = points[min(selected, points.count - 1)]
                    let tipY = py(sel.rpm) < 30 ? py(sel.rpm) + 26 : py(sel.rpm) - 14
                    context.draw(Text("\(Int(sel.celsius))° · \(groupedRPM(sel.rpm))").font(.ui(11, .semibold)).foregroundColor(Tone.text),
                                 at: CGPoint(x: min(446, max(60, px(sel.celsius))), y: tipY))
                }
                ForEach(points.indices, id: \.self) { i in
                    let p = points[i]
                    let r: CGFloat = dragging == i ? 8 : selected == i ? 7 : 5.5
                    Circle().fill(Tone.text).overlay(Circle().stroke(color, lineWidth: 2.5))
                        .frame(width: r * 2, height: r * 2)
                        .frame(width: 28, height: 28)
                        .contentShape(Circle())
                        .position(x: px(p.celsius) * sx, y: py(p.rpm) * sy)
                        .focusable()
                        .focused($focused, equals: i)
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("curve"))
                            .onChanged { value in
                                dragging = i; selected = i; focused = i
                                move(i, celsius: 30 + (value.location.x / sx - plot.minX) / plot.width * 70,
                                     rpm: Double(draft.low) + (plot.maxY - value.location.y / sy) / plot.height * Double(draft.high - draft.low))
                            }
                            .onEnded { _ in dragging = nil })
                        .onMoveCommand { direction in
                            selected = i
                            switch direction {
                            case .left: move(i, celsius: p.celsius - 1, rpm: Double(p.rpm))
                            case .right: move(i, celsius: p.celsius + 1, rpm: Double(p.rpm))
                            case .up: move(i, celsius: p.celsius, rpm: Double(p.rpm + 50))
                            case .down: move(i, celsius: p.celsius, rpm: Double(p.rpm - 50))
                            @unknown default: break
                            }
                        }
                        .accessibilityElement()
                        .accessibilityLabel(L("Точка ", "Point ") + "\(i + 1)")
                        .accessibilityValue("\(Int(p.celsius))°, \(p.rpm) RPM")
                        .accessibilityAdjustableAction { direction in
                            move(i, celsius: p.celsius, rpm: Double(p.rpm + (direction == .increment ? 50 : -50)))
                        }
                }
            }
            .coordinateSpace(name: "curve")
        }
    }

    private func axis(_ text: String) -> Text { Text(text).font(.ui(10)).foregroundColor(Tone.text3) }
    private func px(_ t: Double) -> CGFloat { plot.minX + CGFloat((t - 30) / 70) * plot.width }
    private func py(_ rpm: Int) -> CGFloat {
        plot.maxY - CGFloat(Double(rpm - draft.low) / Double(max(1, draft.high - draft.low))) * plot.height
    }

    private func curve(_ points: [CurvePoint]) -> Path {
        var path = Path()
        guard let first = points.first, let last = points.last else { return path }
        path.move(to: CGPoint(x: plot.minX, y: py(first.rpm)))
        for p in points { path.addLine(to: CGPoint(x: px(p.celsius), y: py(p.rpm))) }
        path.addLine(to: CGPoint(x: plot.maxX, y: py(last.rpm)))
        return path
    }

    /// Keeps points ordered: each stays 2° from its neighbours and between their speeds.
    private func move(_ i: Int, celsius: Double, rpm: Double) {
        var pts = side == 0 ? draft.left : draft.right
        let lo = i > 0 ? pts[i - 1].celsius + 2 : 30, hi = i < pts.count - 1 ? pts[i + 1].celsius - 2 : 100
        let rlo = i > 0 ? pts[i - 1].rpm : draft.low, rhi = i < pts.count - 1 ? pts[i + 1].rpm : draft.high
        pts[i] = CurvePoint(celsius: min(hi, max(lo, celsius.rounded())), rpm: min(rhi, max(rlo, Int((rpm / 10).rounded()) * 10)))
        if draft.linked { draft.left = pts; draft.right = pts }
        else if side == 0 { draft.left = pts } else { draft.right = pts }
    }
}
