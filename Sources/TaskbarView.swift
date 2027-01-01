import AppKit
import SwiftUI

extension Notification.Name {
    static let taskbarSizeChanged = Notification.Name("taskbarSizeChanged")
    static let taskbarScreensChanged = Notification.Name("taskbarScreensChanged")
}

/// Höhe der Taskleiste wächst mit der eingestellten Symbolgröße.
/// Windows 7 hat die Originalmaße: 40 hoch, Symbole 32, Schaltflächen 60 breit (größere Symbole skalieren alles mit).
var taskbarHeight: CGFloat {
    let s = CGFloat(Settings.shared.iconSize)
    if Settings.shared.taskbarStyle == .horizon { return Horizon.island + Horizon.margin + 6 }
    return Settings.shared.taskbarStyle == .win7 ? max(40, s + 12) : max(48, s + 18)
}

/// Windows 11: Die Leiste ragt einen Punkt über die Fenster darüber und verdeckt so den hellen Rand,
/// den macOS im dunklen Modus um jedes Fenster zeichnet.
var barOverlap: CGFloat { Settings.shared.taskbarStyle == .win11 ? 1 : 0 }

/// Platz im Fenster über der Leiste für den Schatten der Inseln von „Horizont“
var barHeadroom: CGFloat { Settings.shared.taskbarStyle == .horizon ? 24 : 0 }

/// Symbolgröße in der Leiste
var barIconSize: CGFloat {
    Settings.shared.taskbarStyle == .win7 ? (taskbarHeight * 0.8).rounded() : CGFloat(Settings.shared.iconSize)
}

/// Platz, den Fenster unten freilassen: bei automatisch ausgeblendeter Taskleiste keiner (wie bei Windows).
var reservedHeight: CGFloat { Settings.shared.autoHide ? 0 : taskbarHeight }

// MARK: - Gemeinsame Bausteine

struct VisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = material }
}

/// Start-Symbol im Stil eines macOS-App-Icons: „Squircle“ mit blauem Verlauf und Glanz,
/// darin ein 3 × 3-Raster aus weißen Kacheln („alle Apps“).
struct StartLogo: View {
    var size: CGFloat = 20

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
        let tile = size * 0.15
        let gap = size * 0.075
        ZStack {
            shape.fill(LinearGradient(colors: [Color(red: 0.38, green: 0.70, blue: 1.0),
                                               Color(red: 0.16, green: 0.38, blue: 0.96)],
                                      startPoint: .top, endPoint: .bottom))
            // Glanz oben, wie bei macOS-Icons
            shape.fill(LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0)],
                                      startPoint: .top, endPoint: .center))
            shape.strokeBorder(Color.white.opacity(0.22), lineWidth: max(0.5, size * 0.02))

            VStack(spacing: gap) {
                ForEach(0..<3, id: \.self) { _ in
                    HStack(spacing: gap) {
                        ForEach(0..<3, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: tile * 0.32, style: .continuous)
                                .fill(Color.white)
                                .frame(width: tile, height: tile)
                        }
                    }
                }
            }
            .shadow(color: .black.opacity(0.15), radius: size * 0.02, y: size * 0.01)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.25), radius: size * 0.04, y: size * 0.025)
    }
}

struct HoverButtonStyle: ButtonStyle {
    /// Knöpfe direkt in der Taskleiste folgen dem gewählten Stil (Windows 10, XP, …), Flyouts nicht
    var themed = false
    var width: CGFloat? = 40
    var height: CGFloat = 40
    var active = false
    var running = false
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: width, height: height)
            .padding(.horizontal, width == nil ? 8 : 0)
            .background(background(pressed: configuration.isPressed))
            .scaleEffect(configuration.isPressed && (!themed || Settings.shared.taskbarStyle == .win11) ? 0.88 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }

    @ViewBuilder private func background(pressed: Bool) -> some View {
        if themed {
            StyledButtonBackground(style: Settings.shared.taskbarStyle, hovering: hovering, active: active, pressed: pressed, running: running)
        } else {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(pressed ? 0.06 : (hovering || active ? 0.09 : 0)))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(hovering || active ? 0.07 : 0), lineWidth: 0.5))
        }
    }
}

// MARK: - Taskleiste

struct TaskbarView: View {
    @ObservedObject var model = TaskbarModel.shared
    @ObservedObject var settings = Settings.shared
    @ObservedObject var startMenu = StartMenuController.shared
    @ObservedObject private var windowScreens = WindowScreens.shared
    @Environment(\.taskbarDisplay) private var display
    private var isMain: Bool { display == nil }

    @Environment(\.colorScheme) private var systemScheme
    @ObservedObject private var floor = WindowFloor.shared
    /// Glas lässt die Fensterfarbe durch, also richtet sich die Schrift nach ihr
    private var glassScheme: ColorScheme { floor.scheme(display) ?? systemScheme }
    /// Ältere Stile haben die Symbole immer links
    private var leftAligned: Bool { settings.alignment == .left || settings.taskbarStyle.forcesLeft }

    var body: some View {
        if settings.taskbarStyle == .horizon { HorizonBar(menu: AnyView(menu)).environment(\.colorScheme, glassScheme) } else { windowsBar }
    }

    private var windowsBar: some View {
        ZStack(alignment: .bottom) {
            StyledTaskbarBackground(allowMica: isMain)
            content.environment(\.colorScheme, settings.taskbarStyle.forcedScheme ?? systemScheme).frame(height: taskbarHeight)
        }
        .frame(height: taskbarHeight + barOverlap)
        .contextMenu { menu }
    }

    private var content: some View {
        GeometryReader { g in bar(width: g.size.width).frame(width: g.size.width, height: g.size.height) }
    }

    /// Windows 7: breite Schaltflächen, die nur schmaler werden, wenn der Platz nicht reicht
    private func buttonWidth(in width: CGFloat) -> CGFloat {
        let s = barIconSize
        guard settings.taskbarStyle == .win7 else { return s + 14 }
        var used = taskbarHeight * 1.45 + (settings.showWeather ? 390 : 270)
        if settings.showTaskViewButton { used += s + 16 }
        if let f = settings.search { used += f == .box ? 262 : (f == .label ? 120 : s + 16) }
        let n = CGFloat(max(model.entries(for: display).count, 1))
        return min(taskbarHeight * 1.5, max(s + 6, ((width - used) / n - 3).rounded(.down)))
    }

    private func bar(width: CGFloat) -> some View {
        let win7 = settings.taskbarStyle == .win7
        let centerGroup = centerGroup(buttonWidth: buttonWidth(in: width))
        return ZStack {
            HStack(spacing: 0) {
                if leftAligned { centerGroup.padding(.leading, settings.taskbarStyle == .xp || win7 ? 0 : 8); Spacer() }
                else { Spacer(); centerGroup; Spacer() }
            }
            .padding(.trailing, !leftAligned ? 0 : (settings.showWeather ? 380 : 260))

            if weatherLeft && isMain {
                HStack { WeatherWidget(iconSize: CGFloat(settings.iconSize)).padding(.leading, 6); Spacer() }
            }

            HStack(spacing: 2) {
                Spacer()
                if settings.showWeather && !weatherLeft && isMain {
                    WeatherWidget(iconSize: CGFloat(settings.iconSize)).padding(.trailing, 4)
                }
                TrayView(clockOnly: !isMain)
                    .padding(.leading, settings.taskbarStyle == .xp ? 8 : 0)
                    .background(StyledTrayBackground().padding(.vertical, settings.taskbarStyle == .xp ? 1 : 0))
                ShowDesktopStrip()
            }
        }
    }

    /// Kurz wie in Windows 11, alles Weitere steht in den Einstellungen
    @ViewBuilder private var menu: some View {
        Menu(L("Stil")) {
            Picker(L("Stil"), selection: $settings.taskbarStyle) { ForEach(TaskbarStyle.allCases) { Text($0.label).tag($0) } }
                .pickerStyle(.inline).labelsHidden()
        }
        Button(L("Task-Manager")) {
            if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") { model.launch(u) }
        }
        Button(L("Taskleisteneinstellungen …")) { SettingsWindow.show() }
    }

    /// Links nur, wenn die Symbole mittig sind (sonst stünde das Wetter auf den Symbolen)
    private var weatherLeft: Bool {
        settings.showWeather && settings.weatherPosition == "left" && !leftAligned
    }

    private func centerGroup(buttonWidth: CGFloat) -> some View {
        let s = barIconSize
        let win7 = settings.taskbarStyle == .win7
        let btn = win7 ? taskbarHeight : s + 12
        return HStack(spacing: win7 ? 3 : 4) {
            StyledStartButton(iconSize: s, buttonSize: btn, open: startMenu.isOpen) { startMenu.toggle(on: display) }
                .help(L("Start"))
                .padding(.trailing, settings.taskbarStyle == .xp ? 6 : 0)

            if settings.search != nil {
                SearchControl(iconSize: s, buttonSize: btn)
            }

            if settings.showTaskViewButton {
                Button { SystemActions.missionControl() } label: {
                    SystemGlyph(kind: .taskView, size: s * 0.46)
                }
                .buttonStyle(HoverButtonStyle(themed: true, width: btn, height: btn)).help(L("Aktive Anwendungen (Mission Control)"))
            }

            ForEach(model.entries(for: display)) { entry in
                TaskbarIcon(entry: entry, buttonWidth: buttonWidth, isFront: entry.app?.processIdentifier == model.frontmostPID && entry.app?.isHidden == false
                            && model.showsRunning(entry.app))
            }
        }
        .animation(.easeOut(duration: 0.18), value: model.entries(for: display).map(\.id))
    }
}

/// Zustand beim Verschieben angehefteter Symbole.
final class TaskbarDrag: ObservableObject {
    static let shared = TaskbarDrag()
    @Published var id: String?
    @Published var offset: CGFloat = 0
    var shifted = 0
    var didDrag = false
}

struct TaskbarIcon: View {
    let entry: TaskbarEntry
    let buttonWidth: CGFloat
    let isFront: Bool
    @ObservedObject var model = TaskbarModel.shared
    @ObservedObject var settings = Settings.shared
    @ObservedObject private var drag = TaskbarDrag.shared
    @State private var frame: CGRect = .zero
    @Environment(\.taskbarDisplay) private var display

    var body: some View {
        let s = barIconSize
        let win7 = settings.taskbarStyle == .win7
        let step = buttonWidth + (win7 ? 3 : 4)
        let isDragged = drag.id == entry.id
        return Button {
            guard !drag.didDrag else { return }
            PreviewController.shared.hideNow()
            model.click(entry)
        } label: {
            ZStack(alignment: .bottom) {
                Group {
                    if let url = entry.url {
                        Image(nsImage: IconCache.shared.icon(for: url)).resizable().interpolation(.high)
                    } else if let icon = entry.app?.icon {
                        Image(nsImage: icon).resizable()
                    }
                }
                .frame(width: s, height: s)
                .frame(maxHeight: .infinity)
                .padding(.bottom, win7 ? 0 : 2)

                if model.showsRunning(entry.app) {
                    StyledIndicator(style: settings.taskbarStyle, isFront: isFront, width: buttonWidth)
                }
            }
        }
        .buttonStyle(HoverButtonStyle(themed: true, width: buttonWidth, height: win7 ? taskbarHeight : s + 14, active: isFront || isDragged, running: model.showsRunning(entry.app)))
        .scaleEffect(isDragged ? 1.08 : 1)
        .offset(x: isDragged ? drag.offset : 0)
        .zIndex(isDragged ? 1 : 0)
        .transaction { if isDragged { $0.animation = nil } }
        .background(GeometryReader { g in
            Color.clear
                .onAppear { frame = g.frame(in: .global) }
                .onChange(of: g.frame(in: .global)) { _, f in frame = f }
        })
        .onHover { h in
            if h, drag.id == nil, entry.app != nil {
                PreviewController.shared.hoverIcon(entry, midX: frame.midX, display: display)
            } else if !h {
                PreviewController.shared.leaveIcon()
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 6, coordinateSpace: .global)
                .onChanged { v in
                    if drag.id == nil {
                        drag.id = entry.id; drag.shifted = 0; drag.didDrag = true
                        PreviewController.shared.hideNow()
                    }
                    var raw = (rightToLeft ? -1 : 1) * v.translation.width - CGFloat(drag.shifted) * step
                    if raw > step / 2, model.movePinnedStep(entry.id, 1) {
                        drag.shifted += 1; raw -= step
                    } else if raw < -step / 2, model.movePinnedStep(entry.id, -1) {
                        drag.shifted -= 1; raw += step
                    }
                    drag.offset = raw
                }
                .onEnded { _ in
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { drag.offset = 0 }
                    drag.id = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { drag.didDrag = false }
                },
            including: entry.pinned ? .all : .subviews
        )
        .help(entry.app == nil ? entry.name : "")
        .contextMenu {
            Text(entry.name)
            Divider()
            if let url = entry.url {
                Button(L("Neue Instanz / Fenster öffnen")) { model.launch(url) }
            }
            if let bid = entry.app?.bundleIdentifier ?? (entry.pinned ? entry.id : nil) {
                Button(model.pinnedTaskbar.contains(bid) ? L("Von Taskleiste lösen") : L("An Taskleiste anheften")) {
                    model.toggleTaskbarPin(bid)
                }
            }
            if let url = entry.url {
                Button(L("Im Finder anzeigen")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            if let app = entry.app {
                Divider()
                if app.isHidden { Button(L("Einblenden")) { app.unhide(); app.activate() } }
                else { Button(L("Ausblenden")) { app.hide() } }
                Button(L("Fenster schließen / Beenden")) { app.terminate() }
            }
        }
    }
}

// MARK: - Infobereich

struct TrayView: View {
    var clockOnly = false
    @ObservedObject var settings = Settings.shared
    @State private var now = Date()
    @State private var battery = BatteryInfo.current()
    @State private var showQuick = false
    @State private var showNetwork = false
    @State private var showVolume = false
    @State private var showPower = false
    @State private var showCalendar = false
    @State private var showHidden = false
    @ObservedObject private var net = Connectivity.shared
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 2) {
            if !clockOnly {
            Button { showHidden.toggle() } label: {
                SystemGlyph(kind: .chevron)
                    .rotationEffect(.degrees(showHidden ? 180 : 0))
                    .animation(.easeOut(duration: 0.2), value: showHidden)
            }
            .buttonStyle(HoverButtonStyle(themed: true, width: 28, height: 40, active: showHidden)).help(L("Ausgeblendete Symbole anzeigen"))
            .flyout(isPresented: $showHidden) { HiddenAppsView(isPresented: $showHidden) }

            if settings.taskbarStyle == .win11 {
                Button { showQuick.toggle() } label: {
                    HStack(spacing: 9) { wifiGlyph; volumeGlyph; if let b = battery { SystemGlyph(kind: .battery(b)) } }
                }
                .buttonStyle(HoverButtonStyle(themed: true, width: nil, height: 40, active: showQuick))
                .help(batteryHelp ?? L("Schnelleinstellungen"))
                .flyout(isPresented: $showQuick, align: .right) { QuickSettingsView() }
            } else {
                // Ältere Windows-Versionen und KDE: ein eigenes Menü je Symbol
                Button { showNetwork.toggle() } label: { wifiGlyph }
                    .buttonStyle(HoverButtonStyle(themed: true, width: 30, height: 40, active: showNetwork))
                    .help(net.ssid ?? L("Netzwerk"))
                    .flyout(isPresented: $showNetwork, align: flyoutAlign) { NetworkFlyout() }
                Button { showVolume.toggle() } label: { volumeGlyph }
                    .buttonStyle(HoverButtonStyle(themed: true, width: 30, height: 40, active: showVolume))
                    .help(L("Lautstärke: \(net.muted ? 0 : Int(net.volume)) %"))
                    .flyout(isPresented: $showVolume, align: flyoutAlign) { VolumeFlyout() }
                if let b = battery {
                    Button { showPower.toggle() } label: { SystemGlyph(kind: .battery(b)) }
                        .buttonStyle(HoverButtonStyle(themed: true, width: 34, height: 40, active: showPower))
                        .help(batteryHelp ?? "")
                        .flyout(isPresented: $showPower, align: flyoutAlign) { PowerFlyout(battery: b) }
                }
            }
            }

            Button { showCalendar.toggle() } label: {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(timeString).font(.ui(size: 12, weight: .regular)).monospacedDigit()
                    Text(dateString).font(.ui(size: 12)).monospacedDigit()
                }
                .padding(.leading, 6)
            }
            .buttonStyle(HoverButtonStyle(themed: true, width: nil, height: 40, active: showCalendar))
            .flyout(isPresented: $showCalendar, align: flyoutAlign) { ClockFlyout() }

            if !clockOnly {
                if settings.taskbarStyle == .win10 {
                    // Info-Center mit den Schnelleinstellungen als Kacheln
                    Button { showQuick.toggle() } label: { SystemGlyph(kind: .bell) }
                        .buttonStyle(HoverButtonStyle(themed: true, width: 32, height: 40, active: showQuick)).help(L("Info-Center"))
                        .flyout(isPresented: $showQuick, align: .right) { QuickSettingsView() }
                } else {
                    Button { SystemActions.openSettings("com.apple.Notifications-Settings.extension") } label: { SystemGlyph(kind: .bell) }
                        .buttonStyle(HoverButtonStyle(themed: true, width: 32, height: 40)).help(L("Benachrichtigungen"))
                }
            }
        }
        .onChange(of: showQuick || showNetwork || showVolume) { _, open in if open { net.refreshAll() } }
        .onChange(of: showNetwork) { _, open in if open { net.scan() } }
        .foregroundStyle(.primary)
        .onReceive(NotificationCenter.default.publisher(for: .closeTaskbarPopovers)) { _ in
            FlyoutController.shared.close()
        }
        .onReceive(timer) { t in
            now = t
            if Int(t.timeIntervalSince1970) % 30 == 0 { battery = BatteryInfo.current() }
        }
    }

    private var wifiGlyph: some View { SystemGlyph(kind: .wifi(on: net.wifiOn, connected: net.wifiConnected, level: net.wifiLevel)) }
    private var volumeGlyph: some View { SystemGlyph(kind: .volume(level: net.volume / 100, muted: net.muted)) }
    private var batteryHelp: String? { battery.map { $0.charging ? L("Akku: \($0.percent) % (lädt)") : L("Akku: \($0.percent) %") } }
    private var flyoutAlign: FlyoutAlign { settings.taskbarStyle == .win11 || settings.taskbarStyle == .win10 ? .right : .anchor }

    private var timeString: String {
        localDate(settings.showSeconds ? "jmmss" : "jmm", now)
    }
    private var dateString: String {
        localDate("ddMMyyyy", now)
    }
}

extension Notification.Name {
    static let closeTaskbarPopovers = Notification.Name("Taskleiste.closePopovers")
}

/// Klicks außerhalb der Taskleiste (irgendwo auf dem Bildschirm) schließen offene Flyouts.
enum OutsideClick {
    private static var monitor: Any?
    static func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { _ in
            NotificationCenter.default.post(name: .closeTaskbarPopovers, object: nil)
        }
    }
}

struct ShowDesktopStrip: View {
    @State private var hovering = false
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(hovering ? 0.12 : 0.001))
            .frame(width: 8)
            .overlay(Rectangle().fill(Color.primary.opacity(0.2)).frame(width: 0.5), alignment: .leading)
            .onHover { hovering = $0 }
            .onTapGesture { SystemActions.showDesktop() }
            .help(L("Desktop anzeigen"))
    }
}

// MARK: - Hell/Dunkel-Schleier

/// Bei fest gewähltem Hell/Dunkel-Modus einen Schleier über das Glas legen,
/// damit die Leiste auch unabhängig vom Material eindeutig hell bzw. dunkel wirkt.
struct ThemeTint: View {
    @ObservedObject private var settings = Settings.shared
    var body: some View {
        switch settings.taskbarTheme {
        case .auto: Color.clear
        case .light: Color.white.opacity(0.55)
        case .dark: Color(white: 0.08).opacity(0.55)
        }
    }
}

// MARK: - Suche wie in Windows 11

/// Drei Darstellungen: nur Lupe, Lupe + „Suchen“ (kompakt) oder breites Suchfeld.
struct SearchControl: View {
    let iconSize: CGFloat
    let buttonSize: CGFloat
    @Environment(\.taskbarDisplay) private var display
    @ObservedObject private var settings = Settings.shared
    @ObservedObject private var startMenu = StartMenuController.shared
    @Environment(\.colorScheme) private var scheme
    @State private var hover = false

    private var dark: Bool {
        if settings.liquid { return scheme == .dark } // Glas folgt der Leiste
        switch settings.searchBoxTheme {
        case .auto: return scheme == .dark
        case .light: return false
        case .dark: return true
        }
    }

    /// Halbtransparente Füllung wie bei Windows 11 – das Glas der Taskleiste scheint durch.
    /// Passt die Feldfarbe nicht zur Leiste (z. B. dunkles Feld auf heller Leiste), wird sie deckender.
    private var fill: Color {
        if settings.liquid { return .clear }
        let barDark = scheme == .dark
        if dark {
            return barDark ? Color.white.opacity(hover ? 0.12 : 0.07) : Color.black.opacity(hover ? 0.62 : 0.55)
        } else {
            return barDark ? Color.white.opacity(hover ? 0.9 : 0.82) : Color.white.opacity(hover ? 0.8 : 0.6)
        }
    }

    var body: some View {
        switch settings.search ?? .icon {
        case .icon:
            Button { startMenu.open(focusSearch: true, on: display) } label: {
                SystemGlyph(kind: .search, size: iconSize * 0.5)
            }
            .buttonStyle(HoverButtonStyle(themed: true, width: buttonSize, height: buttonSize))
            .help(L("Suchen"))
        case .box where settings.taskbarStyle == .win10:
            win10Box
        case .label, .box:
            let wide = settings.search == .box
            let h = min(max(iconSize, 26), buttonSize - 4)
            Button { startMenu.open(focusSearch: true, on: display) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(dark ? Color.white.opacity(0.9) : Color(white: 0.15))
                    Text(L("Suchen"))
                        .font(.ui(size: 13))
                        .foregroundStyle(dark ? Color.white.opacity(0.62) : Color(white: 0.38))
                    if wide { Spacer(minLength: 0) }
                }
                .padding(.leading, 14)
                .padding(.trailing, wide ? 14 : 16)
                .frame(width: wide ? 250 : nil, height: h)
                .background { if settings.liquid { GlassChip(radius: h / 2, strength: hover ? 0.9 : 0.6) } }
                .background(RoundedRectangle(cornerRadius: settings.taskbarStyle == .win11 ? h / 2 : settings.taskbarStyle.cornerRadius, style: .continuous).fill(fill))
                .overlay(
                    RoundedRectangle(cornerRadius: settings.taskbarStyle == .win11 ? h / 2 : settings.taskbarStyle.cornerRadius, style: .continuous)
                        .strokeBorder(settings.liquid ? Color.clear : dark ? Color.white.opacity(0.13) : Color.black.opacity(0.08), lineWidth: 1)
                )
                .shadow(color: .black.opacity(dark ? 0 : 0.06), radius: 1, y: 0.5)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            .animation(.easeOut(duration: 0.12), value: hover)
            .padding(.horizontal, 4)
            .help(L("Suchen"))
        }
    }

    /// Windows 10: eckiges Feld über die volle Höhe der Taskleiste
    private var win10Box: some View {
        Button { startMenu.open(focusSearch: true, on: display) } label: {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14))
                    .foregroundStyle(dark ? Color.white.opacity(0.85) : Color(white: 0.2))
                Text(L("Zur Suche Text hier eingeben"))
                    .font(.ui(size: 12.5))
                    .foregroundStyle(dark ? Color.white.opacity(0.6) : Color(white: 0.4))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(width: 330, height: taskbarHeight)
            .background(Rectangle().fill(dark ? Color(white: hover ? 0.30 : 0.24).opacity(0.95) : Color.white.opacity(hover ? 1 : 0.94)))
            .overlay(Rectangle().strokeBorder(dark ? Color.white.opacity(0.10) : Color.black.opacity(0.12), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(L("Suchen"))
    }
}
