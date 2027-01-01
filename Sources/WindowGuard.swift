import AppKit
import ApplicationServices

/// Sorgt dafür, dass maximierte / „Bildschirm füllen“-Fenster nicht unter die Taskleiste rutschen.
/// Nutzt die Bedienungshilfen-API (Accessibility) – ähnlich wie Windows den Arbeitsbereich reserviert.
final class WindowGuard {
    static let shared = WindowGuard()

    private var observers: [pid_t: AXObserver] = [:]
    private var trustTimer: Timer?
    private let myPID = ProcessInfo.processInfo.processIdentifier

    var isTrusted: Bool { AXIsProcessTrusted() }

    func start(prompt: Bool) {
        guard Settings.shared.enabled, Settings.shared.keepWindowsAbove || Settings.shared.minimizeToTaskbar else { return }
        if AXIsProcessTrusted() {
            setup()
            return
        }
        if prompt {
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        }
        trustTimer?.invalidate()
        trustTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
            if AXIsProcessTrusted() { t.invalidate(); self?.setup() }
        }
    }

    func stop() {
        trustTimer?.invalidate()
        for (_, obs) in observers {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        }
        observers.removeAll()
    }

    private var didSetup = false
    private func setup() {
        guard Settings.shared.enabled else { return }
        if !didSetup {
            didSetup = true
            let nc = NSWorkspace.shared.notificationCenter
            nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
                if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                    // kurz warten, bis die App ihre AX-Schnittstelle bereit hat
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                        self?.observe(app)
                        self?.closeTopGaps(of: app.processIdentifier)
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { self?.closeTopGaps(of: app.processIdentifier) }
                }
            }
            nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
                if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                    self?.forget(app.processIdentifier)
                }
            }
        }
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            observe(app)
            fixAllWindows(of: app.processIdentifier)
        }
    }

    private func forget(_ pid: pid_t) {
        if let obs = observers.removeValue(forKey: pid) {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        }
    }

    private func observe(_ app: NSRunningApplication) {
        let pid = app.processIdentifier
        guard Settings.shared.enabled, pid != myPID, observers[pid] == nil else { return }

        var observer: AXObserver?
        let callback: AXObserverCallback = { _, element, notification, _ in
            WindowGuard.shared.handle(element: element, notification: notification as String)
        }
        guard AXObserverCreate(pid, callback, &observer) == .success, let observer else { return }

        let appEl = AXUIElementCreateApplication(pid)
        for n in [kAXWindowCreatedNotification, kAXWindowResizedNotification, kAXWindowMovedNotification,
                  kAXWindowDeminiaturizedNotification] {
            AXObserverAddNotification(observer, appEl, n as CFString, nil)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        observers[pid] = observer
    }

    private var pending: [Int: DispatchWorkItem] = [:]
    private var lastFix: [Int: Date] = [:]
    private var sawResize: [Int: Bool] = [:]

    /// Ereignisse werden gesammelt: Erst wenn das Fenster ~0,18 s lang ruhig ist (Zoom-Animation vorbei),
    /// wird genau einmal korrigiert. Das verhindert das Hin-und-her-Springen beim Maximieren.
    private func handle(element: AXUIElement, notification: String) {
        if notification == (kAXWindowDeminiaturizedNotification as String) {
            MinimizeManager.shared.didDeminiaturize(element)
            return
        }
        if notification == (kAXWindowCreatedNotification as String) {
            // Neue Fenster, die eine App an ihrer alten (geparkten) Position öffnet, sichtbar machen
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { MinimizeManager.shared.rescueIfOffscreen(element) }
            // Öffnet die App maximiert, aber mit Lücke oben (Platz der Menüleiste) → ganz nach oben ziehen
            for delay in [0.1, 0.4, 0.9] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MaximizeManager.shared.closeTopGap(element) }
            }
        }
        let key = Int(bitPattern: UInt(CFHash(element)))
        // Ereignisse, die durch unsere eigene Korrektur entstehen, ignorieren
        if let t = lastFix[key], Date().timeIntervalSince(t) < 0.5 { return }

        if notification != (kAXWindowMovedNotification as String) { sawResize[key] = true }
        pending[key]?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pending[key] = nil
            let resized = self.sawResize.removeValue(forKey: key) ?? false
            if self.fix(window: element, onlyLarge: !resized) { self.lastFix[key] = Date() }
        }
        pending[key] = item
        let delay = notification == (kAXWindowCreatedNotification as String) ? 0.35 : 0.18
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    /// Beim Start einer App: bereits geöffnete „fast maximierte“ Fenster nach oben ziehen
    func closeTopGaps(of pid: pid_t) {
        let appEl = AXUIElementCreateApplication(pid)
        for w in (appEl.attr(kAXWindowsAttribute) as? [AXUIElement]) ?? [] { MaximizeManager.shared.closeTopGap(w) }
    }

    private func fixAllWindows(of pid: pid_t) {
        let appEl = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return }
        for w in windows {
            MinimizeManager.shared.rescueIfOffscreen(w)
            fix(window: w, onlyLarge: true)
        }
    }

    @discardableResult
    private func fix(window: AXUIElement, onlyLarge: Bool) -> Bool {
        guard Settings.shared.keepWindowsAbove else { return false }

        // Vollbild-Fenster in Ruhe lassen
        var fs: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, "AXFullScreen" as CFString, &fs) == .success, (fs as? Bool) == true { return false }

        // Nur echte Fenster
        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(window, kAXSubroleAttribute as CFString, &role)
        if let r = role as? String, r != (kAXStandardWindowSubrole as String) { return false }

        guard var pos = point(window), var size = size(window) else { return false }

        // Bildschirm, auf dem die Fenstermitte liegt (AX-Koordinaten: Ursprung oben links am Hauptbildschirm)
        let center = CGPoint(x: pos.x + size.width / 2, y: pos.y + min(size.height / 2, 40))
        guard let screen = NSScreen.screens.first(where: { $0.cgFrame.contains(center) }) else { return false }
        // Ohne Taskleiste auf diesem Bildschirm nichts tun
        if screen != NSScreen.screens.first && !Settings.shared.taskbarOnAllScreens { return false }
        // Die Taskleiste macht selbst Platz (blendet aus) – Fenster dürfen bis ganz unten reichen
        if Settings.shared.hideWhenTiled { return false }

        let S = screen.cgFrame
        let limit = S.maxY - reservedHeight
        let bottom = pos.y + size.height
        guard bottom > limit + 1 else { return false }

        let menuBarH = screen.frame.maxY - screen.visibleFrame.maxY
        let top = S.minY + menuBarH
        if onlyLarge {
            // Beim reinen Verschieben nur eingreifen, wenn das Fenster fast die ganze Höhe einnimmt (= maximiert/gekachelt)
            guard size.height >= S.height - menuBarH - reservedHeight - 40 else { return false }
        }

        // Fenster wurde fast komplett nach unten geschoben – nicht verkleinern
        if pos.y >= limit - 120 { return false }

        let movePos = pos.y < top
        if movePos { pos.y = top }
        size.height = limit - pos.y
        // Erst verkleinern, dann ggf. verschieben – vermeidet ein Zwischenbild, das über den Rand ragt
        setSize(window, size)
        if movePos { setPoint(window, pos) }
        return true
    }

    // MARK: AX-Helfer

    private func point(_ el: AXUIElement) -> CGPoint? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &v) == .success, let v else { return nil }
        var p = CGPoint.zero
        AXValueGetValue(v as! AXValue, .cgPoint, &p)
        return p
    }

    private func size(_ el: AXUIElement) -> CGSize? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &v) == .success, let v else { return nil }
        var s = CGSize.zero
        AXValueGetValue(v as! AXValue, .cgSize, &s)
        return s
    }

    private func setPoint(_ el: AXUIElement, _ p: CGPoint) {
        var p = p
        if let v = AXValueCreate(.cgPoint, &p) { AXUIElementSetAttributeValue(el, kAXPositionAttribute as CFString, v) }
    }

    private func setSize(_ el: AXUIElement, _ s: CGSize) {
        var s = s
        if let v = AXValueCreate(.cgSize, &s) { AXUIElementSetAttributeValue(el, kAXSizeAttribute as CFString, v) }
    }
}
