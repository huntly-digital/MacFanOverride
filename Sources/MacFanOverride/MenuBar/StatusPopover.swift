import CoolingApp
import SwiftUI
import CoolingCore

/// Menu bar popover from the V2 design: temperature, both fans, Adaptive status,
/// a short CPU history, profiles, a timed boost and the app commands.
struct StatusPopover: View {
    @Environment(AppModel.self) private var model
    @Environment(\.shell) private var shell

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            status
            Sparkline(values: model.history + (model.cpu.map { [$0] } ?? []), color: model.cpu.map(Tone.temperature) ?? Tone.text3)
                .frame(height: 30)
                .accessibilityLabel(L("CPU temperature, last few minutes"))
            profiles
            boost
            Rectangle().fill(Tone.separator).frame(height: 1).padding(.horizontal, 4).padding(.top, 2)
            VStack(spacing: 0) {
                command(L("Open MacFanOverride"), "⌘O", key: "o", action: shell.openWindow)
                command(L("Settings…"), "⌘,", key: ",", action: shell.openSettings)
                command(L("Quit"), "⌘Q", key: "q") { NSApp.terminate(nil) }
            }
        }
        .padding(.top, 12).padding(.horizontal, 10).padding(.bottom, 8)
        .frame(width: 320)
        .background(Tone.sidebar)
        .foregroundStyle(Tone.text)
        .font(.ui(13))
        .preferredColorScheme(model.prefs.theme.isLight ? .light : .dark)
        .id("\(model.prefs.language.rawValue)-\(model.prefs.theme.rawValue)")
    }

    private var header: some View {
        let temp = model.cpu
        let perMinute = model.trend
        let angle: Double = perMinute > 0.3 ? -40 : perMinute < -0.3 ? 40 : 0
        let direction = perMinute > 0.3 ? L("Rising") : perMinute < -0.3 ? L("Falling") : L("Steady")
        return HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(L("CPU Core Average")).font(.ui(11)).foregroundStyle(Tone.text2)
                HStack(spacing: 5) {
                    Text(temp.map { displayDegrees($0, digits: 0) + "°" } ?? "—")
                        .font(.system(size: 34, weight: .semibold)).tracking(-1).monospacedDigit()
                        .foregroundStyle(temp.map(Tone.temperature) ?? Tone.text3)
                    Image(systemName: "arrow.right").font(.ui(11, .bold)).foregroundStyle(Tone.text2)
                        .rotationEffect(.degrees(angle))
                        .accessibilityLabel(direction)
                }
            }
            Spacer(minLength: 0)
            fans
        }
        .padding(.horizontal, 4)
    }

    private var fans: some View {
        HStack(spacing: 12) {
            ForEach(Array(model.fans.prefix(2).enumerated()), id: \.offset) { index, fan in
                VStack(spacing: 3) {
                    SpinningFan(rpm: Double(fan.actual ?? 0), size: 36, ringWidth: 4, hub: model.accent)
                    Text(fan.actual.map(groupedRPM) ?? "—").font(.ui(11, .semibold)).monospacedDigit()
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(FanSample.displayName(index: index)) \(fan.actual.map(String.init) ?? "—") RPM")
            }
        }
    }

    private var status: some View {
        let (title, subtitle) = model.forecastText
        let color = model.boost ? Tone.orange : model.selected.isAdaptive ? model.accent : Tone.text3
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: "sparkles").font(.ui(12)).foregroundStyle(color).frame(width: 14).padding(.top, 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.ui(12.5, .semibold)).lineLimit(1).truncationMode(.tail)
                Text(subtitle).font(.ui(11.5)).foregroundStyle(Tone.text2).lineLimit(1).truncationMode(.tail)
                if let stage = model.stageText {
                    Text(stage).font(.ui(11.5)).foregroundStyle(Tone.text2).lineLimit(1).truncationMode(.tail)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8).padding(.horizontal, 10)
        .background(Tone.control, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }

    private var profiles: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(L("PROFILES")).font(.ui(10.5, .semibold)).tracking(0.6).foregroundStyle(Tone.text3)
                .padding(.leading, 8).padding(.bottom, 3)
                .accessibilityAddTraits(.isHeader)
            ForEach(model.presets, id: \.id) { preset in
                let selected = model.selectedID == preset.id
                Button { model.open(profile: preset.id) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: presetSymbol(preset.icon)).font(.ui(12.5))
                            .foregroundStyle(selected ? Color.white : model.accent).frame(width: 15)
                        Text(preset.displayName).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 4)
                        Text(meta(preset, selected: selected)).font(.ui(11)).monospacedDigit()
                            .foregroundStyle(selected ? Color.white.opacity(0.85) : Tone.text2)
                    }
                    .foregroundStyle(selected ? Color.white : Tone.text)
                    .padding(.horizontal, 8).frame(height: 28)
                    .background(selected ? model.accent : .clear, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private func meta(_ preset: CoolingPreset, selected: Bool) -> String {
        guard selected else { return model.activeID == preset.id ? "●" : "" }
        guard model.activeID == preset.id else { return "…" }
        guard let rpm = model.fans.first?.actual else { return "" }
        return String(format: "%.1fk", Double(rpm) / 1000)
    }

    @ViewBuilder private var boost: some View {
        let on = model.boost
        Button(action: model.toggleBoost) {
            HStack(spacing: 6) {
                Image(systemName: "bolt.fill").font(.ui(11.5, .bold))
                if on, let ends = model.boostEnds {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let left = max(0, Int(ends.timeIntervalSince(context.date).rounded(.up)))
                        Text(L("Boosting ") + String(format: "%d:%02d", left / 60, left % 60) + L(" · Stop"))
                    }
                } else {
                    Text(on ? L("Stop boost") : L("Boost for 5 min"))
                }
            }
            .font(.ui(12.5, .semibold)).monospacedDigit()
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(FlatButtonStyle(fill: on ? Tone.orange : Tone.button, foreground: on ? Color(hex: "#1B1B1E") : Tone.text,
                                     height: 28, padding: 0, radius: 7, font: .ui(12.5, .semibold)))
    }

    private func command(_ title: String, _ shortcut: String, key: KeyEquivalent, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                Text(shortcut).font(.ui(12)).foregroundStyle(Tone.text3)
            }
            .padding(.horizontal, 8).frame(height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(HoverRowStyle())
        .keyboardShortcut(key, modifiers: .command)
    }
}

private struct HoverRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { HoverRow(configuration: configuration) }

    private struct HoverRow: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false
        var body: some View {
            configuration.label
                .background(hovering || configuration.isPressed ? Tone.control : .clear, in: RoundedRectangle(cornerRadius: 6))
                .onHover { hovering = $0 }
        }
    }
}

/// CPU history line with a soft fill and a dot at the current value; 40–95 °C span.
private struct Sparkline: View {
    let values: [Double]
    let color: Color

    var body: some View {
        Canvas { context, size in
            guard values.count > 1 else { return }
            let y = { (t: Double) in size.height * 0.9 - (min(95, max(40, t)) - 40) / 55 * size.height * 0.8 }
            let step = (size.width - 4) / CGFloat(values.count - 1)
            var line = Path()
            for (i, t) in values.enumerated() {
                let point = CGPoint(x: 2 + CGFloat(i) * step, y: y(t))
                i == 0 ? line.move(to: point) : line.addLine(to: point)
            }
            var area = line
            area.addLine(to: CGPoint(x: size.width - 2, y: size.height))
            area.addLine(to: CGPoint(x: 2, y: size.height))
            area.closeSubpath()
            context.fill(area, with: .color(.white.opacity(0.05)))
            context.stroke(line, with: .color(Tone.light), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            let last = CGPoint(x: size.width - 2, y: y(values[values.count - 1]))
            context.fill(Path(ellipseIn: CGRect(x: last.x - 2.8, y: last.y - 2.8, width: 5.6, height: 5.6)), with: .color(color))
        }
    }
}
