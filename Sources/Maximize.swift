import AppKit
import ApplicationServices

/// Grüne Fenstertaste wie unter Windows: 1. Klick = maximieren (kein Vollbild), 2. Klick = wiederherstellen.
/// Mit gedrückter Wahltaste (⌥) bleibt das normale macOS-Verhalten (Vollbild).
@_silgen_name("_CGSDefaultConnection") private func cgsConnection() -> Int32
@_silgen_name("CGSDisableUpdate") private func CGSDisableUpdate(_ cid: Int32) -> Int32
@_silgen_name("CGSReenableUpdate") private func CGSReenableUpdate(_ cid: Int32) -> Int32

final class MaximizeManager {
    static let shared = MaximizeManager()

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var swallowNextUp = false
    private var saved: [Int: CGRect] = [:]
    private let systemWide = AXUIElementCreateSystemWide()
    private let myPID = ProcessInfo.processInfo.processIdentifier

    func start() {
        let s = Settings.shared
        guard s.enabled, s.greenButtonMaximizes || s.minimizeToTaskbar || s.menuBarDelay > 0 || s.closeButtonMode != .normal,
              tap == nil else { return }
        guard AXIsProcessTrusted() else {
            // Erneut versuchen, sobald die Bedienungshilfen-Erlaubnis da ist
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.start() }
            return
        }
        AXUIElementSetMessagingTimeout(systemWide, 0.15)

        let mask = (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.leftMouseUp.rawValue)
            | (1 << CGEventType.keyDown.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, _ in
            MaximizeManager.shared.handle(type: type, event: event)
        }
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: CGEventMask(mask), callback: callback, userInfo: nil) else { return }
        tap = t
        source = CFMachPortCreateRunLoopSource(nil, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)

        // Mausbewegungen auf Geräteebene abfangen – so sieht macOS die Maus gar nicht erst an der Oberkante
        if s.menuBarDelay > 0 {
            let moveCallback: CGEventTapCallBack = { _, type, event, _ in
                let m = MaximizeManager.shared
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let t = m.moveTap { CGEvent.tapEnable(tap: t, enable: true) }
                    return Unmanaged.passUnretained(event)
                }
                return m.handleMove(event)
            }
            if let mt = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: CGEventMask(1 << CGEventType.mouseMoved.rawValue),
                                          callback: moveCallback, userInfo: nil) {
                moveTap = mt
                moveSource = CFMachPortCreateRunLoopSource(nil, mt, 0)
                CFRunLoopAddSource(CFRunLoopGetMain(), moveSource, .commonModes)
                CGEvent.tapEnable(tap: mt, enable: true)
            }
        }
    }

    func restart() { stop(); start() }

    // MARK: Menüleisten-Bremse

    fileprivate var moveTap: CFMachPort?
    private var moveSource: CFRunLoopSource?
    private var topSince: Date?
    private var lastTopHit = Date.distantPast
    private var topUnlocked = false
    private var menuBarHidden = false
    private var menuBarChecked = Date.distantPast

    /// Hält die Maus knapp unter der oberen Kante fest, damit die ausgeblendete Menüleiste nicht bei
    /// jeder zufälligen Berührung herunterfährt. Erst wer die Maus für die eingestellte Zeit
    /// gegen den Rand drückt, bekommt die Menüleiste.
    fileprivate func handleMove(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        let delay = Settings.shared.menuBarDelay
        guard delay > 0 else { return pass }
        let now = Date()
        if now.timeIntervalSince(menuBarChecked) > 3 {
            menuBarHidden = MenuBarManager.isAutoHidden
            menuBarChecked = now
        }
        guard menuBarHidden else { return pass }

        // Oberkante des Bildschirms, auf dem die Maus ist (CG-Koordinaten: Ursprung oben links)
        let p = event.location
        let H = NSScreen.screens.first?.frame.maxY ?? 0
        var top: CGFloat = 0
        for s in NSScreen.screens {
            let f = s.frame, cgTop = H - f.maxY
            if p.x >= f.minX, p.x < f.maxX, p.y >= cgTop - 2, p.y < cgTop + f.height { top = cgTop; break }
        }
        let dy = p.y - top

        if dy > 40 { topSince = nil; topUnlocked = false; return pass }   // weit weg vom Rand: zurücksetzen
        if topUnlocked { return pass }
        // ⌥ (Wahltaste) gedrückt: Menüleiste sofort freigeben
        if event.flags.contains(.maskAlternate) {
            topUnlocked = true
            return pass
        }

        // macOS blendet die Menüleiste schon in den obersten ~3 px ein (gemessen) – daher bei 5 px festhalten
        let edge: CGFloat = 5
        if dy < edge {
            // Längere Pause seit dem letzten Anstoßen → Zeit neu starten
            if now.timeIntervalSince(lastTopHit) > 0.35 { topSince = now }
            lastTopHit = now
            if let since = topSince, delay < Settings.optionOnly, now.timeIntervalSince(since) >= delay {
                topUnlocked = true
                return pass
            }
            // Nur Y begrenzen – direkt in der Bewegung, ohne den Zeiger zu „springen“ zu lassen.
            // X bleibt unverändert, seitliches Bewegen entlang des Rands bleibt flüssig.
            event.location = CGPoint(x: p.x, y: top + edge)
        }
        return pass
    }

    func stop() {
        if let t = moveTap { CGEvent.tapEnable(tap: t, enable: false) }
        if let s = moveSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        moveTap = nil; moveSource = nil
        if let t = tap { CGEvent.tapEnable(tap: t, enable: false) }
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        tap = nil; source = nil
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let t = tap { CGEvent.tapEnable(tap: t, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        if type == .keyDown {
            return handleKey(event)
        }
        if type == .leftMouseUp {
            if swallowNextUp { swallowNextUp = false; return nil }
            return Unmanaged.passUnretained(event)
        }
        guard type == .leftMouseDown, !event.flags.contains(.maskAlternate) else {
            return Unmanaged.passUnretained(event)
        }

        let p = event.location
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(systemWide, Float(p.x), Float(p.y), &hit) == .success, let el = hit else {
            return Unmanaged.passUnretained(event)
        }
        let subrole = el.string(kAXSubroleAttribute)
        let s = Settings.shared
        let isFull = subrole == "AXFullScreenButton" && s.greenButtonMaximizes
        let isMin = subrole == "AXMinimizeButton" && s.minimizeToTaskbar
        let isClose = subrole == "AXCloseButton" && s.closeButtonMode != .normal
        guard isFull || isMin || isClose else { return Unmanaged.passUnretained(event) }
        var pid: pid_t = 0
        AXUIElementGetPid(el, &pid)
        guard pid != myPID, let winRef = el.attr(kAXWindowAttribute) else { return Unmanaged.passUnretained(event) }

        let window = winRef as! AXUIElement
        if isClose {
            // Roter Knopf → Programm beenden (wie ⌘Q). Finder und Dialoge schließen normal.
            guard let app = NSRunningApplication(processIdentifier: pid),
                  app.bundleIdentifier != "com.apple.finder",
                  window.string(kAXSubroleAttribute) == (kAXStandardWindowSubrole as String) else {
                return Unmanaged.passUnretained(event)
            }
            if s.closeButtonMode == .quitIfLastWindow && Self.openWindowCount(pid) > 1 {
                return Unmanaged.passUnretained(event)
            }
            swallowNextUp = true
            DispatchQueue.main.async { app.terminate() }
            return nil
        }
        swallowNextUp = true
        DispatchQueue.main.async {
            if isMin { MinimizeManager.shared.minimize(window) } else { self.toggle(window) }
        }
        return nil
    }

    /// Anzahl offener Hauptfenster einer App – minimierte (auch geparkte) zählen mit,
    /// denn sie sind ja noch offen.
    static func openWindowCount(_ pid: pid_t) -> Int {
        let el = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(el, 0.15)
        let ws = (el.attr(kAXWindowsAttribute) as? [AXUIElement]) ?? []
        return ws.filter { $0.string(kAXSubroleAttribute) == (kAXStandardWindowSubrole as String) }.count
    }

    /// ⌘M → eigenes Minimieren
    private func handleKey(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        // ⌘-Tab merken: nur dann sollen minimierte Fenster beim App-Wechsel automatisch zurückkommen
        if event.getIntegerValueField(.keyboardEventKeycode) == 48, event.flags.contains(.maskCommand) {
            MinimizeManager.shared.lastCmdTab = Date()
            return pass
        }
        guard Settings.shared.minimizeToTaskbar,
              event.getIntegerValueField(.keyboardEventKeycode) == 46,      // Taste „M“
              event.getIntegerValueField(.keyboardEventAutorepeat) == 0 else { return pass }
        let f = event.flags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl])
        guard f == .maskCommand, let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != myPID else { return pass }
        let appEl = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(appEl, 0.15)
        guard let wRef = appEl.attr(kAXFocusedWindowAttribute) else { return pass }
        let window = wRef as! AXUIElement
        // Nur normale, minimierbare Fenster
        guard window.string(kAXSubroleAttribute) == (kAXStandardWindowSubrole as String),
              window.attr(kAXMinimizeButtonAttribute) != nil else { return pass }
        DispatchQueue.main.async { MinimizeManager.shared.minimize(window) }
        return nil
    }

    // MARK: Maximieren / Wiederherstellen

    /// Neue Fenster, die eine App „maximiert“ öffnet, aber mit Platz für die (ausgeblendete) Menüleiste:
    /// oben bis zum Rand ziehen. Alle anderen Fenster bleiben unverändert.
    func closeTopGap(_ window: AXUIElement) {
        guard Settings.shared.greenButtonMaximizes,
              window.string(kAXSubroleAttribute) == (kAXStandardWindowSubrole as String),
              (window.attr("AXFullScreen") as? Bool) != true,
              !MinimizeManager.shared.isParked(window),
              let f = frame(of: window) else { return }
        let t = maximizedFrame(for: f)
        let screenBottom = NSScreen.screens.first { $0.cgFrame.contains(CGPoint(x: f.midX, y: f.midY)) }?.cgFrame.maxY ?? t.maxY
        let fillsWidth = abs(f.minX - t.minX) < 8 && abs(f.width - t.width) < 12
        let reachesBottom = f.maxY > t.maxY - 12 || abs(f.maxY - screenBottom) < 12
        let gap = f.minY - t.minY
        guard fillsWidth, reachesBottom, gap > 2, gap < 60 else { return }
        set(window, t)
    }

    func toggle(_ window: AXUIElement) {
        guard let frame = frame(of: window) else { return }
        let key = Int(bitPattern: UInt(CFHash(window)))
        let target = maximizedFrame(for: frame)

        if isClose(frame, target) {
            // Wiederherstellen: gespeicherte Größe oder 75 % mittig
            let restore = saved.removeValue(forKey: key) ?? CGRect(
                x: target.minX + target.width * 0.125, y: target.minY + target.height * 0.1,
                width: target.width * 0.75, height: target.height * 0.8)
            animate(window, from: frame, to: restore)
        } else {
            saved[key] = frame
            animate(window, from: frame, to: target)
        }
    }

    /// Größte Fläche: unter der Menüleiste, über der Taskleiste (AX-Koordinaten, Ursprung oben links).
    private func maximizedFrame(for frame: CGRect) -> CGRect {
        let screens = NSScreen.screens
        guard let primary = screens.first else { return frame }
        let H = primary.frame.maxY
        let center = CGPoint(x: frame.midX, y: H - frame.midY)
        let screen = screens.first { $0.frame.contains(center) } ?? primary
        let vf = screen.visibleFrame
        var bottom = vf.minY
        if screen == primary || Settings.shared.taskbarOnAllScreens {
            // Blendet die Taskleiste bei maximierten Fenstern aus, geht das Fenster bis ganz unten
            bottom = Settings.shared.hideWhenTiled ? screen.frame.minY : max(screen.frame.minY + reservedHeight, vf.minY)
        }
        let top = vf.maxY
        return CGRect(x: vf.minX, y: H - top, width: vf.width, height: top - bottom)
    }

    private func isClose(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 12 && abs(a.minY - b.minY) < 12 && abs(a.width - b.width) < 24 && abs(a.height - b.height) < 24
    }

    /// Ohne Animation – das Fenster springt sofort auf die neue Größe.
    private func animate(_ w: AXUIElement, from: CGRect, to: CGRect) {
        set(w, to)
    }

    /// Setzt Position und Größe „in einem Rutsch“: Bildschirmaktualisierung kurz einfrieren,
    /// damit kein Zwischenbild (verschoben, aber noch klein) zu sehen ist.
    private func set(_ w: AXUIElement, _ r: CGRect) {
        var p = r.origin, s = r.size
        var pid: pid_t = 0
        AXUIElementGetPid(w, &pid)
        let appEl = AXUIElementCreateApplication(pid)
        // Manche Apps animieren Größenänderungen, solange „Enhanced UI“ aktiv ist – kurz abschalten
        let enhanced = (appEl.attr("AXEnhancedUserInterface") as? Bool) == true
        if enhanced { AXUIElementSetAttributeValue(appEl, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) }

        let cid = cgsConnection()
        _ = CGSDisableUpdate(cid)
        // Größe → Position → Größe (die zweite Größe falls macOS am alten Ort begrenzt hat)
        if let v = AXValueCreate(.cgSize, &s) { AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, v) }
        if let v = AXValueCreate(.cgPoint, &p) { AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, v) }
        if let v = AXValueCreate(.cgSize, &s) { AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, v) }
        usleep(35_000) // App neu zeichnen lassen, bevor das Ergebnis sichtbar wird
        _ = CGSReenableUpdate(cid)

        if enhanced { AXUIElementSetAttributeValue(appEl, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) }
    }

    private func frame(of w: AXUIElement) -> CGRect? {
        var p = CGPoint.zero, s = CGSize.zero
        guard let pv = w.attr(kAXPositionAttribute), let sv = w.attr(kAXSizeAttribute) else { return nil }
        AXValueGetValue(pv as! AXValue, .cgPoint, &p)
        AXValueGetValue(sv as! AXValue, .cgSize, &s)
        return CGRect(origin: p, size: s)
    }
}

