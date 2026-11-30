import AppKit
import SwiftUI
import ServiceManagement

final class TaskbarPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// Erlaubt einer Hintergrund-App, den Mauszeiger zu setzen (so macht es auch das Dock).
@_silgen_name("_CGSDefaultConnection") private func _CGSDefaultConnection() -> Int32
@_silgen_name("CGSSetConnectionProperty")
private func CGSSetConnectionProperty(_ cid: Int32, _ target: Int32, _ key: CFString, _ value: CFTypeRef) -> Int32

enum CursorFix {
    static func enable() {
        let cid = _CGSDefaultConnection()
        _ = CGSSetConnectionProperty(cid, cid, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }
}

/// Hosting-View, die beim Betreten immer den normalen Pfeil zeigt –
/// sonst bleibt z. B. der Doppelpfeil vom Fensterrand hängen.
final class ArrowHostingView<Content: View>: NSHostingView<Content> {
    private var area: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let a = NSTrackingArea(rect: bounds,
                               options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(a)
        area = a
    }
    override func mouseEntered(with event: NSEvent) { super.mouseEntered(with: event); NSCursor.arrow.set() }
    override func mouseMoved(with event: NSEvent) { super.mouseMoved(with: event); NSCursor.arrow.set() }
    override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panel: TaskbarPanel!

    func applicationDidFinishLaunching(_ note: Notification) {
        _ = TaskbarModel.shared
        let settings = Settings.shared

        panel = TaskbarPanel(contentRect: .zero,
                             styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                             backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)))
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.acceptsMouseMovedEvents = true
        panel.contentView = ArrowHostingView(rootView: TaskbarView())
        CursorFix.enable()
        position()
        panel.orderFrontRegardless()

        NotificationCenter.default.addObserver(self, selector: #selector(position),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(position),
                                               name: .taskbarSizeChanged, object: nil)

        Settings.applyTheme(settings.taskbarTheme)
        if settings.hideDock { DockManager.apply(hidden: true) }
        if settings.hideMenuBar { MenuBarManager.apply(hidden: true) }
        WindowGuard.shared.start(prompt: true)

        MaximizeManager.shared.start()
        startAutoHide()

        if UserDefaults.standard.object(forKey: "firstRunDone") == nil {
            UserDefaults.standard.set(true, forKey: "firstRunDone")
            SettingsWindow.show()
        }
    }

    @objc private func position() {
        if !Settings.shared.autoHide { hidden = false }
        panel.setFrame(hidden ? hiddenFrame() : shownFrame(), display: true)
    }

    // MARK: Automatisch ausblenden

    private var hidden = false
    private var hideAt: Date?
    private var autoHideTimer: Timer?

    private func shownFrame() -> NSRect {
        let f = NSScreen.screens.first?.frame ?? .zero
        return NSRect(x: f.minX, y: f.minY, width: f.width, height: taskbarHeight)
    }

    /// Ausgeblendet bleibt (wie bei Windows) eine 2 px dünne Kante sichtbar.
    private func hiddenFrame() -> NSRect { shownFrame().offsetBy(dx: 0, dy: -(taskbarHeight - 2)) }

    private func startAutoHide() {
        autoHideTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in self?.tickAutoHide() }
    }

    /// Taskleiste muss sichtbar bleiben, solange etwas von ihr offen ist.
    private var mustStayVisible: Bool {
        StartMenuController.shared.isOpen || PreviewController.shared.isVisible || PreviewController.shared.menuOpen
            || TaskbarDrag.shared.id != nil
            || NSApp.windows.contains { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }
    }

    private func tickAutoHide() {
        guard Settings.shared.autoHide, let screen = NSScreen.screens.first else {
            if hidden { slide(show: true) }
            return
        }
        let m = NSEvent.mouseLocation, f = screen.frame
        let inX = m.x >= f.minX && m.x <= f.maxX
        if hidden {
            if (inX && m.y <= f.minY + 2) || mustStayVisible { slide(show: true) }
            return
        }
        if (inX && m.y <= f.minY + taskbarHeight + 4) || mustStayVisible {
            hideAt = nil
            return
        }
        if let t = hideAt {
            if Date() >= t { hideAt = nil; slide(show: false) }
        } else {
            hideAt = Date().addingTimeInterval(0.5)
        }
    }

    private func slide(show: Bool) {
        hidden = !show
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: show ? .easeOut : .easeIn)
            panel.animator().setFrame(show ? shownFrame() : hiddenFrame(), display: true)
        }
    }

    func applicationWillTerminate(_ note: Notification) {
        MinimizeManager.shared.restoreAllPositions()
        if Settings.shared.restoreDockOnQuit {
            if Settings.shared.hideDock { DockManager.apply(hidden: false) }
            if Settings.shared.hideMenuBar { MenuBarManager.apply(hidden: false) }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        SettingsWindow.show()
        return true
    }
}

// MARK: - Einstellungsfenster

enum SettingsWindow {
    private static var window: NSWindow?

    static func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 420),
                             styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "Taskleisteneinstellungen"
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: SettingsView())
            w.contentView = host
            host.layoutSubtreeIfNeeded()
            let fit = host.fittingSize
            w.setContentSize(fit.width > 100 && fit.height > 100 ? fit : NSSize(width: 460, height: 680))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @ObservedObject var settings = Settings.shared
    @State private var loginItem = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    @State private var axTrusted = AXIsProcessTrusted()
    private let axTimer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    StartLogo(size: 34)
                    VStack(alignment: .leading) {
                        Text("Taskleiste").font(.title2.weight(.semibold))
                        Text("Windows‑11‑Taskleiste für macOS").foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
            Section {
                Toggle("Dock vollständig ausblenden", isOn: $settings.hideDock)
                Toggle("Menüleiste automatisch ausblenden", isOn: $settings.hideMenuBar)
                Picker("Menüleiste erst einblenden nach", selection: $settings.menuBarDelay) {
                    Text("Sofort (macOS-Standard)").tag(0.0)
                    Text("0,3 Sekunden").tag(0.3)
                    Text("0,5 Sekunden").tag(0.5)
                    Text("1 Sekunde").tag(1.0)
                    Text("10 Sekunden (praktisch nie)").tag(10.0)
                }
                if settings.menuBarDelay > 0 {
                    Text("Mit gedrückter ⌥ (Wahltaste) kommt die Menüleiste sofort.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Dock und Menüleiste beim Beenden wiederherstellen", isOn: $settings.restoreDockOnQuit)
                    .disabled(!settings.hideDock && !settings.hideMenuBar)
            } header: {
                Text("macOS‑Dock & Menüleiste")
            } footer: {
                Text("Die Menüleiste enthält die Menüs der Apps und lässt sich daher nicht abschalten – sie erscheint nur noch, wenn du mit der Maus an den oberen Rand fährst.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Fenster") {
                Toggle("Maximierte Fenster über der Taskleiste halten", isOn: $settings.keepWindowsAbove)
                VStack(alignment: .leading, spacing: 2) {
                    Toggle("Grüne Taste maximiert statt Vollbild", isOn: $settings.greenButtonMaximizes)
                    Toggle("Minimieren ohne Animation (sofort)", isOn: $settings.minimizeToTaskbar)
                    Picker("Roter Knopf", selection: $settings.closeButtonMode) {
                        ForEach(CloseButtonMode.allCases) { Text($0.label).tag($0) }
                    }
                    Text("Finder und Dialogfenster schließen immer normal. Mit ⌥ gedrückt: nur das Fenster schließen.")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("Erneut klicken stellt die vorherige Größe wieder her. Mit ⌥ (Wahltaste) gedrückt: normales Vollbild.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if settings.keepWindowsAbove && !axTrusted {
                    HStack {
                        Text("Benötigt Zugriff unter Datenschutz & Sicherheit → Bedienungshilfen.")
                            .font(.caption).foregroundStyle(.orange)
                        Spacer()
                        Button("Öffnen") {
                            WindowGuard.shared.start(prompt: true)
                            SystemActions.openSettings("com.apple.preference.security?Privacy_Accessibility")
                        }
                    }
                }
            }
            Section("Verhalten") {
                Picker("Ausrichtung der Symbole", selection: $settings.alignment) {
                    ForEach(IconAlignment.allCases) { Text($0.label).tag($0) }
                }
                Picker("Taskleiste", selection: $settings.taskbarTheme) {
                    ForEach(ThemeMode.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Suche anzeigen", isOn: $settings.showSearchButton)
                if settings.showSearchButton {
                    Picker("Darstellung der Suche", selection: $settings.searchStyle) {
                        ForEach(SearchStyle.allCases) { Text($0.label).tag($0) }
                    }
                    if settings.searchStyle != .icon {
                        Picker("Farbe des Suchfelds", selection: $settings.searchBoxTheme) {
                            ForEach(ThemeMode.allCases) { Text($0 == .auto ? "Wie Taskleiste" : $0.label).tag($0) }
                        }
                    }
                }
                Toggle("Taste „Aktive Anwendungen“ anzeigen (Mission Control)", isOn: $settings.showTaskViewButton)
                Picker("Symbolgröße", selection: $settings.iconSize) {
                    Text("Klein").tag(28.0)
                    Text("Mittel").tag(32.0)
                    Text("Groß").tag(36.0)
                    Text("Sehr groß").tag(42.0)
                }
                Toggle("Taskleiste automatisch ausblenden", isOn: $settings.autoHide)
                Toggle("Mica-Hintergrund (Hintergrundbild statt Durchsicht)", isOn: $settings.micaBackground)
                Toggle("Sekunden in der Uhr anzeigen", isOn: $settings.showSeconds)
                Toggle("Bei der Anmeldung starten", isOn: $loginItem)
                    .onChange(of: loginItem) { _, on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            loginError = nil
                        } catch {
                            loginError = error.localizedDescription
                        }
                    }
                if let loginError { Text(loginError).font(.caption).foregroundStyle(.red) }
            }
            Section {
                HStack {
                    Text("Tipp: Rechtsklick auf die Taskleiste oder ein Symbol für weitere Optionen.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Beenden") { NSApp.terminate(nil) }
                }
            }
        }
        .formStyle(.grouped)
        .onReceive(axTimer) { _ in axTrusted = AXIsProcessTrusted() }
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
