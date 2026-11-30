import AppKit
import SwiftUI

extension Notification.Name {
    static let taskbarSizeChanged = Notification.Name("taskbarSizeChanged")
}

/// Höhe der Taskleiste wächst mit der eingestellten Symbolgröße.
var taskbarHeight: CGFloat { max(48, CGFloat(Settings.shared.iconSize) + 18) }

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
    var width: CGFloat? = 40
    var height: CGFloat = 40
    var active = false
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: width, height: height)
            .padding(.horizontal, width == nil ? 8 : 0)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.06 : (hovering || active ? 0.09 : 0)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(hovering || active ? 0.07 : 0), lineWidth: 0.5)
            )
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

// MARK: - Taskleiste

struct TaskbarView: View {
    @ObservedObject var model = TaskbarModel.shared
    @ObservedObject var settings = Settings.shared
    @ObservedObject var startMenu = StartMenuController.shared

    var body: some View {
        ZStack {
            TaskbarBackground()
            ThemeTint()
            Rectangle().fill(Color.primary.opacity(0.03))
            VStack { Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 0.5); Spacer() }

            HStack(spacing: 0) {
                if settings.alignment == .left { centerGroup.padding(.leading, 8); Spacer() }
                else { Spacer(); centerGroup; Spacer() }
            }
            .padding(.trailing, settings.alignment == .center ? 0 : 260)

            HStack(spacing: 2) {
                Spacer()
                TrayView()
                ShowDesktopStrip()
            }
        }
        .frame(height: max(48, CGFloat(settings.iconSize) + 18))
        .contextMenu {
            Menu("Suche") {
                Picker("Suche", selection: Binding(
                    get: { settings.showSearchButton ? settings.searchStyle.rawValue : "hidden" },
                    set: { v in
                        if v == "hidden" { settings.showSearchButton = false }
                        else { settings.showSearchButton = true; settings.searchStyle = SearchStyle(rawValue: v) ?? .icon }
                    })) {
                    Text("Ausblenden").tag("hidden")
                    ForEach(SearchStyle.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            Toggle("Taste „Aktive Anwendungen“ anzeigen", isOn: $settings.showTaskViewButton)
            Toggle("Automatisch ausblenden", isOn: $settings.autoHide)
            Divider()
            Button("Taskleisteneinstellungen …") { SettingsWindow.show() }
            Button("Task-Manager (Aktivitätsanzeige)") {
                if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") { model.launch(u) }
            }
            Divider()
            Button("Taskleiste beenden") { NSApp.terminate(nil) }
        }
    }

    private var centerGroup: some View {
        let s = CGFloat(settings.iconSize)
        let btn = s + 12
        return HStack(spacing: 4) {
            Button { startMenu.toggle() } label: { StartLogo(size: s * 0.8) }
                .buttonStyle(HoverButtonStyle(width: btn, height: btn, active: startMenu.isOpen))
                .help("Start")

            if settings.showSearchButton {
                SearchControl(iconSize: s, buttonSize: btn)
            }

            if settings.showTaskViewButton {
                Button { SystemActions.missionControl() } label: {
                    Image(systemName: "rectangle.on.rectangle").font(.system(size: s * 0.46, weight: .medium))
                }
                .buttonStyle(HoverButtonStyle(width: btn, height: btn)).help("Aktive Anwendungen (Mission Control)")
            }

            ForEach(model.entries) { entry in
                TaskbarIcon(entry: entry, isFront: entry.app?.processIdentifier == model.frontmostPID && entry.app?.isHidden == false)
            }
        }
        .animation(.easeOut(duration: 0.18), value: model.entries.map(\.id))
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
    let isFront: Bool
    @ObservedObject var model = TaskbarModel.shared
    @ObservedObject var settings = Settings.shared
    @ObservedObject private var drag = TaskbarDrag.shared
    @State private var frame: CGRect = .zero

    var body: some View {
        let s = CGFloat(settings.iconSize)
        let step = s + 14 + 4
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
                .padding(.bottom, 2)

                if entry.app != nil {
                    Capsule()
                        .fill(isFront ? Color.accentColor : Color.primary.opacity(0.45))
                        .frame(width: isFront ? 16 : 6, height: 3)
                        .padding(.bottom, 2)
                        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isFront)
                }
            }
        }
        .buttonStyle(HoverButtonStyle(width: s + 14, height: s + 14, active: isFront || isDragged))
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
                PreviewController.shared.hoverIcon(entry, midX: frame.midX)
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
                    var raw = v.translation.width - CGFloat(drag.shifted) * step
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
                Button("Neue Instanz / Fenster öffnen") { model.launch(url) }
            }
            if let bid = entry.app?.bundleIdentifier ?? (entry.pinned ? entry.id : nil) {
                Button(model.pinnedTaskbar.contains(bid) ? "Von Taskleiste lösen" : "An Taskleiste anheften") {
                    model.toggleTaskbarPin(bid)
                }
            }
            if let url = entry.url {
                Button("Im Finder anzeigen") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            if let app = entry.app {
                Divider()
                if app.isHidden { Button("Einblenden") { app.unhide(); app.activate() } }
                else { Button("Ausblenden") { app.hide() } }
                Button("Fenster schließen / Beenden") { app.terminate() }
            }
        }
    }
}

// MARK: - Infobereich

struct TrayView: View {
    @ObservedObject var settings = Settings.shared
    @State private var now = Date()
    @State private var battery = BatteryInfo.current()
    @State private var showQuick = false
    @State private var showCalendar = false
    @State private var showHidden = false
    @ObservedObject private var net = Connectivity.shared
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 2) {
            Button { showHidden.toggle() } label: {
                Image(systemName: "chevron.up").font(.system(size: 11, weight: .semibold))
                    .rotationEffect(.degrees(showHidden ? 180 : 0))
                    .animation(.easeOut(duration: 0.2), value: showHidden)
            }
            .buttonStyle(HoverButtonStyle(width: 28, height: 40, active: showHidden)).help("Ausgeblendete Symbole anzeigen")
            .popover(isPresented: $showHidden, arrowEdge: .top) { HiddenAppsView(isPresented: $showHidden) }

            Button { showQuick.toggle() } label: {
                HStack(spacing: 9) {
                    if !net.wifiOn {
                        Image(systemName: "wifi.slash")
                    } else if net.wifiConnected {
                        Image(systemName: "wifi", variableValue: net.wifiLevel)
                    } else {
                        Image(systemName: "wifi.exclamationmark")
                    }
                    Image(systemName: net.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", variableValue: net.volume / 100)
                    if let b = battery { Image(systemName: b.symbol) }
                }
                .font(.system(size: 13, weight: .medium))
            }
            .buttonStyle(HoverButtonStyle(width: nil, height: 40, active: showQuick))
            .help(battery.map { "Akku: \($0.percent) %\($0.charging ? " (lädt)" : "")" } ?? "Schnelleinstellungen")
            .popover(isPresented: $showQuick, arrowEdge: .top) { QuickSettingsView() }
            .onChange(of: showQuick) { _, open in if open { net.refreshAll() } }

            Button { showCalendar.toggle() } label: {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(timeString).font(.system(size: 12, weight: .regular)).monospacedDigit()
                    Text(dateString).font(.system(size: 12)).monospacedDigit()
                }
                .padding(.leading, 6)
            }
            .buttonStyle(HoverButtonStyle(width: nil, height: 40, active: showCalendar))
            .popover(isPresented: $showCalendar, arrowEdge: .top) { CalendarPopover() }

            Button { SystemActions.openSettings("com.apple.Notifications-Settings.extension") } label: {
                Image(systemName: "bell").font(.system(size: 13))
            }
            .buttonStyle(HoverButtonStyle(width: 32, height: 40)).help("Benachrichtigungen")
        }
        .foregroundStyle(.primary)
        .onReceive(timer) { t in
            now = t
            if Int(t.timeIntervalSince1970) % 30 == 0 { battery = BatteryInfo.current() }
        }
    }

    private var timeString: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = settings.showSeconds ? "HH:mm:ss" : "HH:mm"
        return f.string(from: now)
    }
    private var dateString: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "dd.MM.yyyy"
        return f.string(from: now)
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
            .help("Desktop anzeigen")
    }
}

struct CalendarPopover: View {
    @State private var date = Date()
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "de_DE"))))
                .font(.headline)
            DatePicker("", selection: $date, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .environment(\.locale, Locale(identifier: "de_DE"))
            Button("Kalender öffnen") {
                if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") { TaskbarModel.shared.launch(u) }
            }
        }
        .padding(14)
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
    @ObservedObject private var settings = Settings.shared
    @ObservedObject private var startMenu = StartMenuController.shared
    @Environment(\.colorScheme) private var scheme
    @State private var hover = false

    private var dark: Bool {
        switch settings.searchBoxTheme {
        case .auto: return scheme == .dark
        case .light: return false
        case .dark: return true
        }
    }

    /// Halbtransparente Füllung wie bei Windows 11 – das Glas der Taskleiste scheint durch.
    /// Passt die Feldfarbe nicht zur Leiste (z. B. dunkles Feld auf heller Leiste), wird sie deckender.
    private var fill: Color {
        let barDark = scheme == .dark
        if dark {
            return barDark ? Color.white.opacity(hover ? 0.12 : 0.07) : Color.black.opacity(hover ? 0.62 : 0.55)
        } else {
            return barDark ? Color.white.opacity(hover ? 0.9 : 0.82) : Color.white.opacity(hover ? 0.8 : 0.6)
        }
    }

    var body: some View {
        switch settings.searchStyle {
        case .icon:
            Button { startMenu.open(focusSearch: true) } label: {
                Image(systemName: "magnifyingglass").font(.system(size: iconSize * 0.5, weight: .medium))
            }
            .buttonStyle(HoverButtonStyle(width: buttonSize, height: buttonSize))
            .help("Suchen")
        case .label, .box:
            let wide = settings.searchStyle == .box
            let h = min(max(iconSize, 26), buttonSize - 4)
            Button { startMenu.open(focusSearch: true) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(dark ? Color.white.opacity(0.9) : Color(white: 0.15))
                    Text("Suchen")
                        .font(.system(size: 13))
                        .foregroundStyle(dark ? Color.white.opacity(0.62) : Color(white: 0.38))
                    if wide { Spacer(minLength: 0) }
                }
                .padding(.leading, 14)
                .padding(.trailing, wide ? 14 : 16)
                .frame(width: wide ? 250 : nil, height: h)
                .background(Capsule(style: .continuous).fill(fill))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(dark ? Color.white.opacity(0.13) : Color.black.opacity(0.08), lineWidth: 1)
                )
                .shadow(color: .black.opacity(dark ? 0 : 0.06), radius: 1, y: 0.5)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            .animation(.easeOut(duration: 0.12), value: hover)
            .padding(.horizontal, 4)
            .help("Suchen")
        }
    }
}
