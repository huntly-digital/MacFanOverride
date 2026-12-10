import AppKit
import SwiftUI

@MainActor
final class MonitorWindow: NSWindowController, NSWindowDelegate {
    var onClose: (() -> Void)?

    init(model: AppModel) {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 600),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "MacFanOverride"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.contentMinSize = NSSize(width: 920, height: 600)
        w.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: RootView().environment(model))
        host.sizingOptions = [.minSize] // keep the saved frame instead of the SwiftUI ideal size
        w.contentView = host
        super.init(window: w)
        applyTheme()
        w.delegate = self
        let frameName = "MacFanOverride.V3"
        if !w.setFrameUsingName(frameName) { w.center() }
        w.setFrameAutosaveName(frameName)
    }
    required init?(coder: NSCoder) { nil }

    func applyTheme() {
        let light = AppPreferences.shared.theme.isLight
        window?.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        window?.backgroundColor = NSColor(Tone.window)
    }

    func windowWillClose(_ notification: Notification) {
        if let window { window.saveFrame(usingName: window.frameAutosaveName) }
        onClose?()
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let theme = model.prefs.theme
        HStack(spacing: 0) {
            Sidebar()
            Group {
                switch model.screen {
                case .dashboard: DashboardView()
                case .scenarios: ScenariosView()
                case .editor: PresetEditorView()
                case .settings: SettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(minWidth: 920, minHeight: 600)
        .background(Tone.window)
        .foregroundStyle(Tone.text)
        .font(.ui(13))
        .tint(model.accent)
        .preferredColorScheme(theme.isLight ? .light : .dark)
        .ignoresSafeArea()
        .id("\(model.prefs.language.rawValue)-\(theme.rawValue)")
    }
}

// MARK: - Sidebar

private struct Sidebar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let custom = model.presets.filter { !$0.isBuiltIn }
        VStack(alignment: .leading, spacing: 1) {
            Color.clear.frame(height: 26) // traffic lights
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 38, height: 38)
                    .padding(-3) // the icon has its own transparent margin
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("MacFanOverride").font(.ui(14, .bold)).tracking(-0.14)
                    Text(MachineInfo.current.short).font(.ui(11)).foregroundStyle(Tone.text3).lineLimit(1)
                }
            }
            .padding(.horizontal, 6).padding(.bottom, 12)

            HStack {
                SectionLabel(text: L("Профили", "Profiles"))
                Spacer()
                Button(action: model.newPreset) {
                    Image(systemName: "plus").font(.ui(11, .bold))
                        .frame(width: 24, height: 24)
                        .background(model.screen == .editor && model.editingID == nil ? model.accent : Tone.card2,
                                    in: RoundedRectangle(cornerRadius: 6))
                        .foregroundStyle(model.screen == .editor && model.editingID == nil ? Color.white : Tone.text)
                }
                .buttonStyle(.plain)
                .help(L("Новый пресет", "New preset"))
                .accessibilityLabel(L("Новый пресет", "New preset"))
            }
            .padding(.leading, 8).padding(.trailing, 4).padding(.top, 4).padding(.bottom, 2)

            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    header("Smart")
                    rows([CoolingPreset.adaptiveID])
                    header(L("Встроенные", "Built-in"))
                    rows([CoolingPreset.system.id, CoolingPreset.silentID, CoolingPreset.turbo.id])
                    if !custom.isEmpty {
                        header(L("Мои", "Mine"))
                        rows(custom.map(\.id))
                    }
                }
            }
            .scrollIndicators(.never)

            HStack(spacing: 8) {
                Text(L("Тема", "Theme")).font(.ui(11.5)).foregroundStyle(Tone.text3)
                Spacer()
                ForEach(AppTheme.allCases, id: \.self) { theme in
                    let on = model.prefs.theme == theme
                    Button { model.pref(\.theme).wrappedValue = theme } label: {
                        Circle().fill(Tone.swatch(theme)).frame(width: 16, height: 16)
                            .overlay(Circle().strokeBorder(theme.isLight ? Color(hex: "#BDBDC4") : .white.opacity(0.25)))
                            .padding(2)
                            .overlay(Circle().strokeBorder(on ? model.accent : .clear, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .help(theme.name)
                    .accessibilityLabel(theme.name)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L("Тема", "Theme"))

            Rectangle().fill(Tone.separator).frame(height: 1).padding(.horizontal, 4).padding(.top, 4).padding(.bottom, 6)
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

    private func header(_ text: String) -> some View {
        Text(text.uppercased()).font(.ui(10, .semibold)).tracking(0.6).foregroundStyle(Tone.text3).opacity(0.85)
            .padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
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
        let tuning = model.screen == .scenarios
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
            if preset.id == CoolingPreset.adaptiveID {
                Button { model.onSelect(preset.id); model.screen = .scenarios; model.scenarioCard = model.resolvedScenarioID } label: {
                    Image(systemName: "slider.horizontal.3").font(.ui(11, .semibold))
                        .foregroundStyle(tuning ? Color.white : strong ? Color.white.opacity(0.9) : Tone.text3)
                        .frame(width: 24, height: 24)
                        .background(tuning ? model.accent : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).padding(.trailing, 3)
                .help(L("Сценарии", "Scenarios"))
                .accessibilityLabel(L("Сценарии Adaptive AI", "Adaptive AI scenarios"))
            } else if !preset.isBuiltIn {
                Button { model.edit(preset.id) } label: {
                    Image(systemName: "pencil").font(.ui(11.5, .semibold))
                        .foregroundStyle(strong ? Color.white.opacity(0.85) : Tone.text3)
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain).padding(.trailing, 3)
                .help(L("Изменить", "Edit"))
                .accessibilityLabel(L("Изменить ", "Edit ") + preset.displayName)
            }
        }
        .background(strong ? model.accent : (selected || editing) ? Tone.segment : .clear, in: RoundedRectangle(cornerRadius: 7))
    }

    private func meta(_ selected: Bool) -> String {
        guard selected else { return model.activeID == preset.id ? "●" : "" }
        if model.needsHelper { return "macOS" }
        guard model.activeID == preset.id else { return "…" }
        guard let rpm = model.fans.first?.actual else { return "" }
        return String(format: "%.1fk", Double(rpm) / 1000)
    }
}
