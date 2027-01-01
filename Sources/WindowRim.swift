import AppKit

/// „Heller Fensterrand“: macOS zeichnet im dunklen Modus innen um jedes Fenster eine helle Linie und hat dafür
/// keinen Schalter. Diese Klasse legt über jedes maximierte Fenster ein leeres, klickdurchlässiges Fenster,
/// das nur eine dunkle Linie genau auf diesem Rand zeigt.
final class WindowRim {
    static let shared = WindowRim()

    private var covers: [CGWindowID: RimCover] = [:]
    private var running = false
    private var queued = false
    private var watched = Set<CGWindowID>()
    private var paused = false
    private var timer: Timer?
    private var listening = false
    private let lift = RimLift()

    func start() {
        DistributedNotificationCenter.default().addObserver(forName: .init("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { _ in self.apply() }
        let ws = NSWorkspace.shared.notificationCenter
        // Kommt 20 bis 40 ms, bevor das Fenster der App nach vorn geht
        ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: nil) { n in
            if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication { self.expect(app.processIdentifier) }
        }
        for n in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didLaunchApplicationNotification,
                  NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification, NSWorkspace.didWakeNotification] {
            ws.addObserver(forName: n, object: nil, queue: .main) { _ in self.later() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in self.later() }
        apply()
    }

    /// Im hellen Modus gibt es den hellen Rand nicht
    private var wanted: Bool { Settings.shared.enabled && Settings.shared.hideRim && UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark" }

    func apply() {
        running = wanted
        timer?.invalidate(); timer = nil
        guard running else {
            covers.values.forEach { $0.orderOut(nil) }
            covers = [:]
            lift.update([])
            return
        }
        listen()
        lift.start { WindowRim.shared.later() }
        // Fängt auf, was keine Meldung auslöst
        let t = Timer(timeInterval: 1.5, repeats: true) { _ in WindowRim.shared.sync() }
        t.tolerance = 0.5
        RunLoop.main.add(t, forMode: .common)
        timer = t
        sync()
    }

    // MARK: Meldungen vom Fensterserver

    private func listen() {
        guard !listening else { return }
        listening = true
        for e: UInt32 in [806, 807, 808, 815, 816, 817, 1325, 1326] {
            _ = Sky.register?({ event, data, length, _, _ in
                var id: CGWindowID = 0
                // Bei 1325/1326 steht vorn die Nummer des Schreibtischs
                if event < 1000, let data, length >= 4 { id = data.loadUnaligned(as: UInt32.self) }
                if Thread.isMainThread { WindowRim.shared.event(event, id) } else { DispatchQueue.main.async { WindowRim.shared.event(event, id) } }
            }, e, nil)
        }
    }

    private func event(_ e: UInt32, _ id: CGWindowID) {
        guard running else { return }
        if let c = covers[id] {
            switch e {
            case 806, 807:
                guard let f = Sky.frame(id) else { return }
                c.follow(f)
                if e == 806 { RimChase.shared.follow(id, with: CGWindowID(c.windowNumber), f) } else { later() }
                return
            case 808: if !lift.holds(id) { c.order(.above, relativeTo: Int(id)) }
            default: break
            }
        }
        later()
    }

    /// Gleich kommt ein Fenster dieser App nach vorn (Taskleiste, Vorschau, Alt + Tab). Ohne Nummer das vorderste.
    func expect(_ pid: pid_t, _ id: CGWindowID? = nil) {
        if running { lift.raise { $0.pid == pid && (id == nil || $0.target == id) } }
    }

    private func later() {
        guard running, !queued else { return }
        queued = true
        DispatchQueue.main.async { self.queued = false; self.sync() }
    }

    // MARK: Abgleich

    private func sync() {
        guard running else { return }
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        // In Mission Control (Ebene 18 des Docks) sind die Fenster nur verkleinert: warten, bis es vorbei ist
        if list.contains(where: { $0[kCGWindowLayer as String] as? Int == 18 && $0[kCGWindowOwnerName as String] as? String == "Dock" }) {
            if !paused { paused = true; covers.values.forEach { $0.orderOut(nil) }; covers = [:] }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.later() }
            return
        }
        paused = false
        let mine = Dictionary(uniqueKeysWithValues: covers.map { (CGWindowID($0.value.windowNumber), $0.key) })
        var above: CGWindowID = 0
        var visibleCovers: [CGWindowID: Int] = [:]
        var found: [(id: CGWindowID, pid: pid_t, frame: CGRect, layer: Int, covered: Bool)] = []
        for w in list {
            guard let id = w[kCGWindowNumber as String] as? CGWindowID else { continue }
            defer { above = id }
            let level = w[kCGWindowLayer as String] as? Int
            if let target = mine[id] { visibleCovers[target] = level ?? 0; continue }
            guard let layer = level, [0, 3, 8].contains(layer),
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.9,
                  let b = w[kCGWindowBounds as String] as? NSDictionary, let f = CGRect(dictionaryRepresentation: b),
                  f.width >= 60, f.height >= 40, Self.showsRim(f) else { continue }
            found.append((id, w[kCGWindowOwnerPID as String] as? pid_t ?? 0, f, layer, mine[above] == id))
        }
        let framed = Sky.framed(found.map(\.id))
        found.removeAll { !framed.contains($0.id) }
        // Vor dem Aussortieren: Liegt ein kleines Fenster vorn, darf keine Linie darüber liegen
        let front = found.first { $0.layer == 0 }?.id
        let all = found
        // Nur maximierte Fenster: Bei kleinen hilft der helle Rand, dunkle Fenster auseinanderzuhalten
        found.removeAll { !Self.maximized($0.frame) }
        let ids = Set(found.map(\.id))
        let before = Set(covers.keys)
        for (id, c) in covers where !ids.contains(id) { c.orderOut(nil); covers[id] = nil }
        // Die Linie des vordersten Fensters liegt eine Ebene höher. Sonst stünde das Fenster nach jedem Klick
        // kurz über seiner eigenen Linie, und der helle Rand blitzte auf.
        for w in found {
            // Auf einen anderen Schreibtisch gewandert: dort neu anlegen
            if let c = covers[w.id], visibleCovers[w.id] == nil { c.orderOut(nil); covers[w.id] = nil }
            let c = covers[w.id] ?? RimCover()
            let number = CGWindowID(c.windowNumber), raised = w.id == front || lift.holds(w.id)
            let level = w.layer + (raised ? 1 : 0)
            c.follow(w.frame)
            if covers[w.id] == nil {
                covers[w.id] = c
                c.order(.above, relativeTo: Int(w.id))
                if level != 0 { Sky.level(number, level); if raised { Sky.order(number, above: 0) } else { c.order(.above, relativeTo: Int(w.id)) } }
            } else if visibleCovers[w.id] != level {
                Sky.level(number, level)
                if raised { Sky.order(number, above: 0) } else { c.order(.above, relativeTo: Int(w.id)) }
            } else if !raised, !w.covered {
                c.order(.above, relativeTo: Int(w.id))
            }
        }
        lift.update(all.map { w in RimLift.Entry(target: w.id, cover: covers[w.id].map { CGWindowID($0.windowNumber) } ?? 0, layer: w.layer, pid: w.pid) })
        // Alle Fenster beobachten: Ein kleines kann jederzeit maximiert werden
        let watched = Set(all.map(\.id))
        if watched != self.watched || Set(covers.keys) != before { self.watched = watched; Sky.watch(Array(watched)) }
    }

    /// Füllt den Platz zwischen Menüleiste und Taskleiste (grüner Knopf), auf welchem Bildschirm auch immer
    private static func maximized(_ f: CGRect) -> Bool {
        let top = NSScreen.screens.first?.frame.height ?? 0
        return NSScreen.screens.contains { s in
            let v = s.visibleFrame
            let area = CGRect(x: v.minX, y: top - v.maxY, width: v.width, height: v.height)
            return f.width >= area.width - 4 && f.height >= area.height - reservedHeight - 4
                && abs(f.minX - area.minX) <= 4 && f.minY <= area.minY + 4
        }
    }

    /// Weder geparkt (siehe Minimize) noch im Vollbild
    private static func showsRim(_ f: CGRect) -> Bool {
        let top = NSScreen.screens.first?.frame.height ?? 0
        return NSScreen.screens.contains { s in
            let r = CGRect(x: s.frame.minX, y: top - s.frame.maxY, width: s.frame.width, height: s.frame.height)
            let i = r.intersection(f)
            return !i.isNull && i.width > 4 && i.height > 4 && !f.contains(r)
        }
    }
}

/// Das leere Fenster mit der dunklen Linie
private final class RimCover: NSPanel {
    private let line = CAShapeLayer()

    init() {
        super.init(contentRect: CGRect(x: 0, y: 0, width: 10, height: 10), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
        level = .normal
        collectionBehavior = [.transient, .ignoresCycle, .fullScreenNone]
        setAccessibilityElement(false)
        line.fillRule = .evenOdd
        line.fillColor = CGColor(gray: 0.05, alpha: 1)
        line.actions = ["path": NSNull(), "position": NSNull(), "bounds": NSNull()]
        let v = NSView()
        v.wantsLayer = true
        v.layer?.addSublayer(line)
        contentView = v
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
    override func isAccessibilityElement() -> Bool { false }

    private var shown = CGRect.null

    /// `f` zählt wie beim Fensterserver von oben
    func follow(_ f: CGRect) {
        guard f != shown || Sky.frame(CGWindowID(windowNumber)) != f else { return }
        let sameSize = f.size == shown.size
        shown = f
        // Beim Ziehen zählt jede Millisekunde: AppKit verschiebt erst beim nächsten Bildaufbau, der Fensterserver sofort
        defer { Sky.move(CGWindowID(windowNumber), f.origin) }
        if sameSize { return }
        let top = NSScreen.screens.first?.frame.height ?? 0
        let r = CGRect(x: f.minX, y: top - f.maxY, width: f.width, height: f.height)
        setFrame(r, display: false)
        let box = CGRect(origin: .zero, size: r.size)
        let p = CGMutablePath()
        p.addPath(Self.round(box, 10))
        // Innen etwas runder: In den Ecken ist der helle Rand breiter
        p.addPath(Self.round(box.insetBy(dx: 1, dy: 1), 10.4))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        line.contentsScale = screen?.backingScaleFactor ?? 2
        line.frame = box
        line.path = p
        CATransaction.commit()
        CATransaction.flush()
    }

    private static func round(_ r: CGRect, _ radius: CGFloat) -> CGPath {
        let k = min(radius, r.width / 2, r.height / 2)
        return CGPath(roundedRect: r, cornerWidth: k, cornerHeight: k, transform: nil)
    }
}

/// Holt die Linie schon beim Mausklick nach vorn, bevor die App ihr Fenster nach vorn holt. Läuft abseits des
/// Hauptthreads, weil dazwischen nur wenige Millisekunden liegen.
private final class RimLift {
    private let lock = NSLock()
    struct Entry { let target: CGWindowID, cover: CGWindowID, layer: Int, pid: pid_t }
    private var stack: [Entry] = []
    private var held: [CGWindowID: Date] = [:]
    private var tap: CFMachPort?
    private var done: () -> Void = {}

    func update(_ s: [Entry]) {
        lock.lock(); stack = s; lock.unlock()
    }

    func holds(_ id: CGWindowID) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return (held[id] ?? .distantPast) > Date()
    }

    func start(_ done: @escaping () -> Void) {
        guard tap == nil else { return }
        self.done = done
        // Drücken und Loslassen: Manche Fenster kommen erst beim Loslassen nach vorn
        let mask = CGEventMask(1 << CGEventType.leftMouseDown.rawValue | 1 << CGEventType.leftMouseUp.rawValue | 1 << CGEventType.rightMouseDown.rawValue)
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: mask, callback: { _, type, event, me in
            let l = Unmanaged<RimLift>.fromOpaque(me!).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let t = l.tap { CGEvent.tapEnable(tap: t, enable: true) }
            } else {
                let p = event.location
                l.raise { Sky.frame($0.target)?.contains(p) == true }
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        tap = t
        let thread = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, t, 0), .commonModes)
            CFRunLoopRun()
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    func raise(_ which: (Entry) -> Bool) {
        lock.lock()
        // Das vorderste getroffene Fenster zählt, auch wenn es selbst keine Linie hat
        if let w = stack.first(where: which), w.cover != 0 {
            held = held.filter { $0.value > Date() }
            held[w.target] = Date().addingTimeInterval(0.5)
            Sky.level(w.cover, w.layer + 1)
            Sky.order(w.cover, above: 0)
        }
        lock.unlock()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: done)
    }
}

/// Hält die Linie beim Ziehen mit der Maus am Fenster. Läuft abseits des Hauptthreads, damit sie auch dann
/// nicht nachhängt, wenn die App gerade etwas anderes tut, und hört kurz nach der letzten Bewegung auf.
private final class RimChase {
    static let shared = RimChase()
    private let lock = NSLock()
    private var target: CGWindowID = 0, cover: CGWindowID = 0, frame = CGRect.null
    private var until = Date.distantPast
    private var busy = false

    func follow(_ id: CGWindowID, with c: CGWindowID, _ f: CGRect) {
        lock.lock(); defer { lock.unlock() }
        target = id; cover = c; frame = f
        until = Date().addingTimeInterval(0.25)
        guard !busy else { return }
        busy = true
        let t = Thread { self.run() }
        t.qualityOfService = .userInteractive
        t.start()
    }

    private func run() {
        while true {
            lock.lock()
            let now = Date()
            guard now < until else { busy = false; lock.unlock(); return }
            if let f = Sky.frame(target), f.size == frame.size, f.origin != frame.origin {
                Sky.move(cover, f.origin)
                frame = f
                until = now.addingTimeInterval(0.25)
            }
            lock.unlock()
            usleep(400)
        }
    }
}

/// Private Funktionen des Fensterservers. Fehlt eine, läuft der Abgleich nur noch im Takt.
private enum Sky {
    typealias Handler = @convention(c) (UInt32, UnsafeMutableRawPointer?, Int, UnsafeMutableRawPointer?, Int32) -> Void
    private static let lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    private static func f<T>(_ name: String, _ type: T.Type) -> T? {
        guard let lib, let p = dlsym(lib, name) else { return nil }
        return unsafeBitCast(p, to: type)
    }
    private static let cid: Int32 = f("SLSMainConnectionID", (@convention(c) () -> Int32).self)?() ?? 0

    static let register = f("SLSRegisterNotifyProc", (@convention(c) (Handler, UInt32, UnsafeMutableRawPointer?) -> Int32).self)
    private static let request = f("SLSRequestNotificationsForWindows", (@convention(c) (Int32, UnsafePointer<UInt32>, Int32) -> Int32).self)
    private static let bounds = f("SLSGetWindowBounds", (@convention(c) (Int32, UInt32, UnsafeMutablePointer<CGRect>) -> Int32).self)

    private static let place = f("SLSMoveWindow", (@convention(c) (Int32, UInt32, UnsafePointer<CGPoint>) -> Int32).self)

    static func move(_ id: CGWindowID, _ p: CGPoint) { var p = p; _ = place?(cid, id, &p) }

    private static let stackOrder = f("SLSOrderWindow", (@convention(c) (Int32, UInt32, Int32, UInt32) -> Int32).self)
    private static let setLevel = f("SLSSetWindowLevel", (@convention(c) (Int32, UInt32, Int32) -> Int32).self)

    /// 0 heißt: ganz nach vorn in der eigenen Ebene
    static func order(_ id: CGWindowID, above other: CGWindowID) { _ = stackOrder?(cid, id, 1, other) }
    static func level(_ id: CGWindowID, _ l: Int) { _ = setLevel?(cid, id, Int32(l)) }

    static func watch(_ ids: [CGWindowID]) { _ = request?(cid, ids, Int32(ids.count)) }

    static func frame(_ id: CGWindowID) -> CGRect? {
        var r = CGRect.zero
        guard let bounds, bounds(cid, id, &r) == 0 else { return nil }
        return r
    }

    private typealias Copy = @convention(c) (CFTypeRef) -> Unmanaged<CFTypeRef>?
    private static let query = f("SLSWindowQueryWindows", (@convention(c) (Int32, CFArray, Int32) -> Unmanaged<CFTypeRef>?).self)
    private static let result = f("SLSWindowQueryResultCopyWindows", Copy.self)
    private static let advance = f("SLSWindowIteratorAdvance", (@convention(c) (CFTypeRef) -> Bool).self)
    private static let number = f("SLSWindowIteratorGetWindowID", (@convention(c) (CFTypeRef) -> UInt32).self)
    private static let tags = f("SLSWindowIteratorGetTags", (@convention(c) (CFTypeRef) -> UInt64).self)

    /// Nur echte Fenster mit Schatten: unsichtbare Hilfsfenster mancher Apps haben keinen und auch keinen hellen Rand
    static func framed(_ ids: [CGWindowID]) -> Set<CGWindowID> {
        guard !ids.isEmpty else { return [] }
        guard let query, let result, let advance, let number, let tags,
              let q = query(cid, ids.map { NSNumber(value: $0) } as CFArray, Int32(ids.count))?.takeRetainedValue(),
              let it = result(q)?.takeRetainedValue() else { return Set(ids) }
        var out = Set<CGWindowID>()
        while advance(it) {
            let t = tags(it)
            if t & 0x8 == 0, t & 0x3 != 0 { out.insert(number(it)) }
        }
        return out
    }
}
