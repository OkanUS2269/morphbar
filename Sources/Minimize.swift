import AppKit
import ApplicationServices

/// Minimieren ohne jede Animation: Das Fenster wird nicht im macOS-Sinn minimiert (das löst immer die
/// Dock-Animation aus), sondern sofort unsichtbar unterhalb des Bildschirms „geparkt“.
/// Beim Wiederherstellen springt es sofort an seine alte Position zurück.
final class MinimizeManager {
    static let shared = MinimizeManager()

    private struct Parked {
        let window: AXUIElement
        let frame: CGRect          // AX-Koordinaten (oben links)
        let pid: pid_t
    }
    private var parked: [Parked] = []
    private var observing = false
    /// Aktivierungen, die die Taskleiste selbst auslöst, sollen keine Fenster zurückholen
    private var ownActivationUntil = Date.distantPast
    /// Zeitpunkt des letzten ⌘-Tab (vom Event-Tap gesetzt)
    var lastCmdTab = Date.distantPast

    private var primaryHeight: CGFloat { NSScreen.screens.first?.frame.maxY ?? 0 }

    // MARK: Minimieren

    func minimize(_ window: AXUIElement) {
        startObserving()
        guard let frame = axFrame(window), !isParked(window) else { return }
        var pid: pid_t = 0
        AXUIElementGetPid(window, &pid)
        parked.append(Parked(window: window, frame: frame, pid: pid))
        setPosition(window, parkingSpot(for: frame.size))
        TaskbarModel.shared.objectWillChange.send()
        focusNext(after: pid)
    }

    /// Wie bei AeroSpace: Das Fenster wird so in eine untere Ecke geschoben, dass nur 1 Pixel auf dem
    /// Bildschirm bleibt (ganz hinaus lässt macOS nicht zu). Das Pixel liegt unsichtbar hinter der Taskleiste.
    /// Liegt an der Ecke ein anderer Monitor, wird die andere Ecke genommen.
    private func parkingSpot(for size: CGSize) -> CGPoint {
        guard let main = NSScreen.screens.first else { return .zero }
        let f = main.frame
        let others = NSScreen.screens.dropFirst().map(\.frame)
        func free(_ p: CGPoint) -> Bool { !others.contains { $0.insetBy(dx: -2, dy: -2).contains(p) } }
        // AX-Koordinaten: y wächst nach unten; unterer Rand des Hauptbildschirms = primaryHeight
        let bottomRight = CGPoint(x: f.maxX - 1, y: primaryHeight - 1)
        let bottomLeft = CGPoint(x: f.minX - size.width + 1, y: primaryHeight - 1)
        // Cocoa-Punkte rechts bzw. links neben dem Hauptbildschirm prüfen
        if free(CGPoint(x: f.maxX + 1, y: f.minY + 1)) { return bottomRight }
        if free(CGPoint(x: f.minX - 1, y: f.minY + 1)) { return bottomLeft }
        return bottomRight
    }

    func isParked(_ window: AXUIElement) -> Bool {
        parked.contains { CFEqual($0.window, window) }
    }

    func hasParked(pid: pid_t) -> Bool { parked.contains { $0.pid == pid } }

    /// Fokus wie unter Windows an das nächste sichtbare Fenster weitergeben.
    private func focusNext(after pid: pid_t) {
        if let app = NSRunningApplication(processIdentifier: pid), TaskbarModel.hasVisibleWindow(app) {
            // Die App hat noch andere Fenster: das oberste davon nach vorne
            let el = AXUIElementCreateApplication(pid)
            if let ws = el.attr(kAXWindowsAttribute) as? [AXUIElement],
               let next = ws.first(where: { !isParked($0) && ((($0.attr(kAXMinimizedAttribute) as? Bool) ?? false) == false) }) {
                AXUIElementPerformAction(next, kAXRaiseAction as CFString)
                AXUIElementSetAttributeValue(el, kAXFocusedWindowAttribute as CFString, next)
            }
            return
        }
        // Sonst die App des nächsten wirklich sichtbaren Fensters aktivieren (geparkte Fenster überspringen)
        let me = ProcessInfo.processInfo.processIdentifier
        let limit = primaryHeight - 40
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        ownActivationUntil = Date().addingTimeInterval(0.8)
        for w in list {
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let owner = w[kCGWindowOwnerPID as String] as? pid_t, owner != pid, owner != me,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat], (b["Y"] ?? 0) < limit,
                  (b["Width"] ?? 0) > 60, (b["Height"] ?? 0) > 60,
                  let app = NSRunningApplication(processIdentifier: owner), app.activationPolicy == .regular,
                  TaskbarModel.hasVisibleWindow(app) else { continue }
            app.activate()
            return
        }
        // Kein sichtbares Fenster mehr: wie bei Windows auf den Schreibtisch (Finder)
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.activate()
    }

    // MARK: Wiederherstellen

    /// Holt ein bestimmtes Fenster sofort zurück (aus der Vorschau oder per Klick).
    func restore(_ window: AXUIElement) {
        guard let idx = parked.firstIndex(where: { CFEqual($0.window, window) }) else { return }
        let p = parked.remove(at: idx)
        setPosition(window, p.frame.origin)
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        NSRunningApplication(processIdentifier: p.pid)?.activate()
        TaskbarModel.shared.objectWillChange.send()
    }

    /// Holt das zuletzt geparkte Fenster einer App zurück. Gibt false zurück, wenn es keins gibt.
    @discardableResult
    func restoreLatest(pid: pid_t) -> Bool {
        guard let p = parked.last(where: { $0.pid == pid }) else { return false }
        restore(p.window)
        return true
    }

    /// Für Fenster, die doch einmal klassisch minimiert und zurückgeholt wurden.
    func didDeminiaturize(_ window: AXUIElement) { restore(window) }

    /// Beim Beenden: geparkte Fenster an ihre alte Position zurücksetzen.
    func restoreAllPositions() {
        for p in parked { setPosition(p.window, p.frame.origin) }
        parked.removeAll()
    }

    /// Sicherheitsnetz: Fenster, die (z. B. nach einem Absturz) unterhalb des Bildschirms hängen, zurückholen.
    func rescueIfOffscreen(_ window: AXUIElement) {
        guard !isParked(window), let f = axFrame(window), f.minY > primaryHeight - 40,
              let screen = NSScreen.screens.first else { return }
        let vf = screen.visibleFrame
        let w = min(f.width, vf.width), h = min(f.height, vf.height - reservedHeight)
        let x = vf.midX - w / 2
        let y = (primaryHeight - vf.maxY) + max(0, (vf.height - reservedHeight - h) / 2)
        setPosition(window, CGPoint(x: x, y: y))
    }

    // MARK: App-Wechsel beobachten

    private func startObserving() {
        guard !observing else { return }
        observing = true
        let nc = NSWorkspace.shared.notificationCenter
        // Wechselt man per ⌘-Tab zu einer App, deren Fenster alle geparkt sind → letztes Fenster zurückholen
        nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  Date() > self.ownActivationUntil,
                  Date().timeIntervalSince(self.lastCmdTab) < 8,
                  self.hasParked(pid: app.processIdentifier) else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                guard app.isActive, !TaskbarModel.hasVisibleWindow(app) else { return }
                self.restoreLatest(pid: app.processIdentifier)
            }
        }
        nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.parked.removeAll { $0.pid == app.processIdentifier }
        }
    }

    // MARK: Helfer

    private func setPosition(_ w: AXUIElement, _ p: CGPoint) {
        var p = p
        if let v = AXValueCreate(.cgPoint, &p) { AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, v) }
    }

    private func axFrame(_ w: AXUIElement) -> CGRect? {
        var p = CGPoint.zero, s = CGSize.zero
        guard let pv = w.attr(kAXPositionAttribute), let sv = w.attr(kAXSizeAttribute) else { return nil }
        AXValueGetValue(pv as! AXValue, .cgPoint, &p)
        AXValueGetValue(sv as! AXValue, .cgSize, &s)
        return CGRect(origin: p, size: s)
    }
}
