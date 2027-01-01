import AppKit
import CoreBluetooth
import CoreLocation
import SwiftUI

/// Was die Taskleiste von macOS erlaubt bekommen muss
enum Permission: String, CaseIterable, Identifiable {
    case automation, location, bluetooth, accessibility, screen
    var id: String { rawValue }
    enum State { case granted, open, denied }

    var title: String {
        switch self {
        case .automation: return L("Systemereignisse steuern")
        case .location: return L("Standort")
        case .bluetooth: return "Bluetooth"
        case .accessibility: return L("Bedienungshilfen")
        case .screen: return L("Bildschirmaufnahme")
        }
    }
    var reason: String {
        switch self {
        case .automation: return L("Um die Menüleiste auszublenden und den Mac auszuschalten.")
        case .location: return L("Für das Wetter und den Namen deines WLANs.")
        case .bluetooth: return L("Um deine Geräte anzuzeigen und zu verbinden.")
        case .accessibility: return L("Um Fenster zu steuern. Ohne sie geht das meiste nicht.")
        case .screen: return L("Für Fenstervorschauen und die Fensterfarbe hinter der Leiste.")
        }
    }
    var symbol: String {
        switch self {
        case .automation: return "gearshape.2.fill"
        case .location: return "location.fill"
        case .bluetooth: return "dot.radiowaves.left.and.right"
        case .accessibility: return "accessibility"
        case .screen: return "rectangle.dashed.badge.record"
        }
    }
    var color: Color {
        switch self {
        case .automation: return .gray
        case .location: return .blue
        case .bluetooth: return .indigo
        case .accessibility: return .teal
        case .screen: return .red
        }
    }
    var pane: String {
        switch self {
        case .automation: return "com.apple.preference.security?Privacy_Automation"
        case .location: return "com.apple.preference.security?Privacy_LocationServices"
        case .bluetooth: return "com.apple.preference.security?Privacy_Bluetooth"
        case .accessibility: return "com.apple.preference.security?Privacy_Accessibility"
        case .screen: return "com.apple.preference.security?Privacy_ScreenCapture"
        }
    }
}

/// Fragt beim ersten Start alle Berechtigungen nacheinander ab, statt dass macOS sie irgendwann durcheinander stellt
final class Welcome: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = Welcome()

    @Published private(set) var states: [Permission: Permission.State] = [:]
    /// Welche Abfrage gerade offen ist
    @Published private(set) var asking: Permission?
    /// Die Aufnahme gilt oft erst nach einem Neustart der App
    @Published private(set) var screenAsked = false

    private var window: NSWindow?
    private var timer: Timer?
    private var queue: [Permission] = []
    private let location = CLLocationManager()
    private var bluetooth: CBCentralManager?
    private let d = UserDefaults.standard

    /// Solange die Einrichtung läuft, fragt niemand sonst nach Berechtigungen
    private(set) static var active = false
    private static var firstRun: Bool { UserDefaults.standard.object(forKey: "firstRunDone") == nil }

    /// Beim Programmstart, bevor irgendetwas anderes macOS fragt
    static func prepare() { active = firstRun || (Settings.shared.enabled && !AXIsProcessTrusted()) }

    func show() {
        Self.active = true
        refresh()
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 640), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = L("Willkommen")
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.delegate = self
            let host = NSHostingView(rootView: WelcomeView())
            host.sizingOptions = []
            w.contentView = host
            w.setContentSize(NSSize(width: 560, height: 620))
            w.center()
            window = w
        }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: true) { [weak self] _ in self?.tick() }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func finish() { window?.close() }

    func windowWillClose(_ n: Notification) {
        timer?.invalidate(); timer = nil
        queue = []; asking = nil
        d.set(true, forKey: "firstRunDone")
        Self.active = false
        let s = Settings.shared
        if s.enabled, s.hideMenuBar { MenuBarManager.apply(hidden: true) }
        WindowGuard.shared.start(prompt: false)
        WeatherModel.shared.refreshSoon()
    }

    // MARK: Abfragen

    var missing: [Permission] { Permission.allCases.filter { states[$0] != .granted } }

    func askAll() { queue = missing; next() }
    func ask(_ p: Permission) { queue = [p]; next() }
    func skip() { next() }

    private func next() {
        asking = nil
        guard !queue.isEmpty else { refresh(); return }
        let p = queue.removeFirst()
        if states[p] == .granted { next(); return }
        asking = p
        // Einmal abgelehnt fragt macOS nicht noch einmal: dann hilft nur der Schalter in den Systemeinstellungen
        if states[p] == .denied { SystemActions.openSettings(p.pane); return }
        switch p {
        case .automation: askAutomation()
        case .location: location.requestWhenInUseAuthorization()
        case .bluetooth: bluetooth = CBCentralManager(delegate: nil, queue: nil)
        case .accessibility:
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        case .screen:
            screenAsked = true
            d.set(true, forKey: "askedScreenCapture")
            CGRequestScreenCaptureAccess()
        }
    }

    private func tick() {
        let before = asking.flatMap { states[$0] }
        refresh()
        guard let p = asking else { return }
        // Erlaubt, oder gerade eben abgelehnt: weiter mit der nächsten
        if states[p] == .granted || (before == .open && states[p] == .denied) { next() }
    }

    private func refresh() {
        var s: [Permission: Permission.State] = [:]
        s[.accessibility] = AXIsProcessTrusted() ? .granted : .open
        s[.screen] = CGPreflightScreenCaptureAccess() ? .granted : .open
        switch location.authorizationStatus {
        case .notDetermined: s[.location] = .open
        case .denied, .restricted: s[.location] = .denied
        default: s[.location] = .granted
        }
        switch CBManager.authorization {
        case .allowedAlways: s[.bluetooth] = .granted
        case .notDetermined: s[.bluetooth] = .open
        default: s[.bluetooth] = .denied
        }
        s[.automation] = states[.automation] ?? .open
        if s != states { states = s }
        checkAutomation(ask: false)
    }

    private let worker = DispatchQueue(label: "welcome.automation", qos: .userInitiated)
    private var checking = false

    private func askAutomation() {
        // macOS kann nur fragen, wenn „System Events“ läuft
        let c = NSWorkspace.OpenConfiguration()
        c.activates = false; c.hides = true; c.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Library/CoreServices/System Events.app"), configuration: c) { _, _ in
            DispatchQueue.main.async { self.checkAutomation(ask: true) }
        }
    }

    /// Wartet beim Fragen auf die Antwort, deshalb abseits des Hauptthreads
    private func checkAutomation(ask: Bool) {
        guard ask || !checking else { return }
        checking = true
        worker.async {
            let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.systemevents")
            let r = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, ask)
            DispatchQueue.main.async {
                self.checking = false
                let old = self.states[.automation]
                // -600: „System Events“ läuft gerade nicht, dann bleibt der letzte Stand
                let new: Permission.State? = r == noErr ? .granted : r == OSStatus(errAEEventNotPermitted) ? .denied : r == -1744 ? .open : nil
                if let new, new != old { self.states[.automation] = new }
                if ask, self.asking == .automation { self.next() }
            }
        }
    }

    func restartApp() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Wartet, bis diese App beendet ist; der Pfad geht als Argument durch, nicht als Teil des Befehls
        p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; open \"$2\"", "sh", String(getpid()), Bundle.main.bundlePath]
        try? p.run()
        NSApp.terminate(nil)
    }
}

struct WelcomeView: View {
    @ObservedObject private var w = Welcome.shared
    @ObservedObject private var settings = Settings.shared

    var body: some View {
        let missing = w.missing.count
        VStack(spacing: 0) {
            StartLogo(size: 46).padding(.top, 44)
            Text(L("Willkommen bei Morphbar")).font(.system(size: 24, weight: .bold)).padding(.top, 14)
            Text(missing == 0 ? L("Alles ist erlaubt. Es kann losgehen.") : L("macOS fragt gleich nacheinander nach diesen Berechtigungen."))
                .foregroundStyle(.secondary).padding(.top, 4)
            card { ForEach(Permission.allCases) { row($0) } }.padding(.top, 22)
            card {
                option(L("Menüleiste ausblenden"), L("Mit der Option-Taste (⌥) am oberen Rand kommt sie zurück."), first: true, $settings.hideMenuBar)
                option(L("Dock ausblenden"), L("Die Taskleiste ersetzt es."), first: false, $settings.hideDock)
            }
            .padding(.top, 14)
            Spacer(minLength: 16)
            HStack(spacing: 10) {
                if w.screenAsked, w.states[.screen] != .granted {
                    Button(L("App neu starten")) { w.restartApp() }.help(L("Die Bildschirmaufnahme gilt manchmal erst danach"))
                }
                Spacer()
                if let p = w.asking {
                    ProgressView().controlSize(.small)
                    Text(L("Warte auf „\(p.title)“")).foregroundStyle(.secondary).lineLimit(1)
                    Button(L("Überspringen")) { w.skip() }
                } else if missing > 0 {
                    Button(L("Später")) { w.finish() }
                    Button(L("Alle erlauben …")) { w.askAll() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                } else {
                    Button(L("Fertig")) { w.finish() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
            }
            .controlSize(.large)
        }
        .padding(.horizontal, 30).padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .ignoresSafeArea()
    }

    private func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(spacing: 0, content: c)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
    }

    private func line(_ first: Bool) -> some View { Rectangle().fill(Color.primary.opacity(first ? 0 : 0.08)).frame(height: 1).padding(.leading, 14) }

    private func row(_ p: Permission) -> some View {
        HStack(spacing: 12) {
            Image(systemName: p.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 30, height: 30).background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(p.color.gradient))
            VStack(alignment: .leading, spacing: 1) {
                Text(p.title)
                Text(p.reason).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            switch w.states[p] ?? .open {
            case .granted: Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(.green).accessibilityLabel(L("Erlaubt"))
            case .open: Button(L("Erlauben …")) { w.ask(p) }.disabled(w.asking != nil)
            case .denied: Button(L("Einstellungen …")) { SystemActions.openSettings(p.pane) }.help(L("Abgelehnt. In den Systemeinstellungen kannst du es einschalten."))
            }
        }
        .padding(.horizontal, 14).frame(height: 52)
        .background(w.asking == p ? Color.accentColor.opacity(0.10) : .clear)
        .overlay(alignment: .top) { line(p == Permission.allCases.first) }
    }

    private func option(_ title: String, _ detail: String, first: Bool, _ on: Binding<Bool>) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            Toggle(title, isOn: on).toggleStyle(.switch).controlSize(.small).labelsHidden()
        }
        .padding(.horizontal, 14).frame(height: 46)
        .overlay(alignment: .top) { line(first) }
    }
}
