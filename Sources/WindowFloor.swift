import AppKit
import SwiftUI

/// „Leiste in Fensterfarbe“, nur im Stil „Horizont“: Füllt ein Fenster den ganzen Platz über der Taskleiste, bekommt der Bereich hinter der
/// Leiste genau die Farbe seines Hintergrunds. Fenster und Leiste wirken dann wie eine einzige Fläche.
final class WindowFloor: ObservableObject {
    static let shared = WindowFloor()

    /// Hell oder dunkel je Bildschirm, damit die Schrift der Leiste auf der Farbe lesbar bleibt
    @Published private(set) var schemes: [CGDirectDisplayID: ColorScheme] = [:]
    func scheme(_ display: CGDirectDisplayID?) -> ColorScheme? { (display ?? NSScreen.screens.first?.displayID).flatMap { schemes[$0] } }

    private var strips: [CGDirectDisplayID: FloorStrip] = [:]
    private var timer: Timer?
    private var ticks = 0
    private let queue = DispatchQueue(label: "window.floor", qos: .userInitiated)

    func start() {
        let ws = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification, NSWorkspace.didHideApplicationNotification,
                  NSWorkspace.didUnhideApplicationNotification, NSWorkspace.didWakeNotification] {
            ws.addObserver(forName: n, object: nil, queue: .main) { _ in self.sync() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in self.clear(); self.sync() }
        NotificationCenter.default.addObserver(forName: .taskbarSizeChanged, object: nil, queue: .main) { _ in self.clear(); self.sync() }
        apply()
    }

    func apply() {
        timer?.invalidate(); timer = nil
        guard Settings.shared.enabled, Settings.shared.barWindowColor, Settings.shared.taskbarStyle == .horizon else { clear(); return }
        let t = Timer(timeInterval: 0.1, repeats: true) { _ in self.tick() }
        t.tolerance = 0.03
        RunLoop.main.add(t, forMode: .common)
        timer = t
        sync()
    }

    private func clear() {
        strips.values.forEach { $0.orderOut(nil) }
        strips = [:]
        if !schemes.isEmpty { schemes = [:] }
    }

    private func tick() {
        ticks += 1
        // Wird das Fenster weggezogen oder verkleinert, verschwindet die Fläche sofort
        let moved = strips.values.contains { s in
            guard s.target != 0 else { return false }
            let w = (CGWindowListCopyWindowInfo(.optionIncludingWindow, s.target) as? [[String: Any]])?.first
            return w.flatMap(Self.frame) != s.frameOfTarget
        }
        if moved || ticks % 3 == 0 { sync() }
        for (display, s) in strips where ticks % 5 == 0 || s.pending != nil { sample(s, display) }
    }

    private static func frame(_ w: [String: Any]) -> CGRect? { (w[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }

    private func sync() {
        guard timer != nil else { return }
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        // In Mission Control sind die Fenster nur verkleinert
        let overview = list.contains { $0[kCGWindowLayer as String] as? Int == 18 && $0[kCGWindowOwnerName as String] as? String == "Dock" }
        let me = getpid()
        for screen in NSScreen.screens {
            let S = screen.cgFrame, display = screen.displayID
            var target: (id: CGWindowID, frame: CGRect)?
            var front = true, between = false, stripAt: Int?, above = false
            let mine = strips[display].map { CGWindowID($0.windowNumber) }
            if !overview, reservedHeight > 0, display == NSScreen.screens.first?.displayID || Settings.shared.taskbarOnAllScreens {
                for w in list {
                    guard let id = w[kCGWindowNumber as String] as? CGWindowID, let layer = w[kCGWindowLayer as String] as? Int else { continue }
                    if id == mine { stripAt = layer; above = true; between = false; continue }
                    guard layer == 0, w[kCGWindowOwnerPID as String] as? pid_t != me, (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.9,
                          let f = Self.frame(w), f.width >= 60, f.height >= 40, f.intersects(S) else { continue }
                    if Self.fills(f, screen) { target = (id, f); break }
                    front = false; between = true
                }
            }
            guard let target else { hide(display); continue }
            let strip = strips[display] ?? FloorStrip()
            strips[display] = strip
            strip.place(under: target.frame, screen: screen)
            if strip.target != target.id { strip.target = target.id; strip.color = nil; strip.pending = nil }
            strip.frameOfTarget = target.frame
            guard strip.color != nil else { sample(strip, display); continue }
            // Direkt über dem Fenster, damit dessen Schatten nicht auf die Fläche fällt. Liegt es ganz vorn, eine
            // Ebene höher: So bleibt die Fläche auch beim Anklicken des Fensters davor.
            let level = front ? 2 : 0
            if stripAt != level || !above || (!front && between) {
                if stripAt == nil { strip.orderOut(nil) }   // auf einem anderen Schreibtisch
                strip.level = NSWindow.Level(rawValue: level)
                if front { strip.orderFrontRegardless() } else { strip.order(.above, relativeTo: Int(target.id)) }
            }
        }
    }

    private func hide(_ display: CGDirectDisplayID) {
        if let s = strips.removeValue(forKey: display) { s.orderOut(nil) }
        if schemes[display] != nil { withAnimation(.easeOut(duration: 0.2)) { schemes[display] = nil } }
    }

    /// Reicht von Rand zu Rand und unten bis an die Taskleiste
    private static func fills(_ f: CGRect, _ screen: NSScreen) -> Bool {
        let S = screen.cgFrame, gap = S.maxY - f.maxY
        return abs(f.minX - S.minX) <= 4 && abs(f.maxX - S.maxX) <= 4 && f.height > S.height * 0.6 && gap > 4 && gap <= reservedHeight + 12
    }

    // MARK: Farbe

    private func sample(_ strip: FloorStrip, _ display: CGDirectDisplayID) {
        guard !strip.busy, CGPreflightScreenCaptureAccess() else { return }
        strip.busy = true
        let id = strip.target, f = strip.frameOfTarget, old = strip.color
        queue.async {
            let c = Self.pageColor(id, f, old)
            DispatchQueue.main.async {
                strip.busy = false
                guard let c, strip.target == id, self.strips[display] === strip else { return }
                if c == strip.color { strip.pending = nil; return }
                let first = strip.color == nil
                // Erst wechseln, wenn die neue Farbe zweimal hintereinander gewinnt: Was nur vorbeiscrollt, zählt nicht
                if !first, strip.pending != c { strip.pending = c; return }
                strip.pending = nil
                strip.show(c, animated: !first)
                let scheme: ColorScheme = Self.luminance(c) > 0.5 ? .light : .dark
                if self.schemes[display] != scheme { withAnimation(.easeOut(duration: 0.2)) { self.schemes[display] = scheme } }
                if first { self.sync() }
            }
        }
    }

    static func luminance(_ c: CGColor) -> CGFloat {
        guard let p = c.components, p.count >= 3 else { return 1 }
        return 0.299 * p[0] + 0.587 * p[1] + 0.114 * p[2]
    }

    private typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    /// Seit macOS 15 nicht mehr im SDK, für einen schmalen Streifen eines einzelnen Fensters aber am sparsamsten
    private static let capture = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage").map { unsafeBitCast($0, to: Capture.self) }

    /// Die Hintergrundfarbe des Fensters. Ein Hintergrund besteht aus sehr vielen Pixeln mit exakt demselben Wert, Bilder
    /// und Videos aus lauter verschiedenen; gezählt wird deshalb in der ganzen unteren Hälfte und nicht nur am Rand.
    /// Bleibt im Farbraum des Bildschirms, damit sie genau gleich aussieht.
    static func pageColor(_ id: CGWindowID, _ f: CGRect, _ old: CGColor?) -> CGColor? {
        // Ohne die runden Ecken und ohne die helle Linie ganz außen
        let half = (f.height / 2).rounded()
        let r = CGRect(x: f.minX + 14, y: f.maxY - 3 - half, width: f.width - 28, height: half)
        let options = CGWindowImageOption.boundsIgnoreFraming.rawValue | CGWindowImageOption.nominalResolution.rawValue
        guard let img = capture?(r, CGWindowListOption.optionIncludingWindow.rawValue, id, options)?.takeRetainedValue(),
              let space = img.colorSpace, space.model == .rgb, img.width > 0, img.height > 0 else { return nil }
        let w = img.width, h = img.height
        var px = [UInt32](repeating: 0, count: w * h)
        let ok = px.withUnsafeMutableBytes { b -> Bool in
            guard let g = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            g.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        var count: [UInt32: Int] = [:], total = 0, sum = (0, 0, 0)
        for y in stride(from: 0, to: h, by: 4) {
            for x in stride(from: 0, to: w, by: 3) {
                let p = px[y * w + x]
                guard p >> 24 > 250 else { continue }
                count[p, default: 0] += 1; total += 1
                sum.0 += Int(p & 0xFF); sum.1 += Int(p >> 8 & 0xFF); sum.2 += Int(p >> 16 & 0xFF)
            }
        }
        guard total > 0, let top = count.max(by: { $0.value < $1.value }) else { return nil }
        func color(_ r: Int, _ g: Int, _ b: Int) -> CGColor? { CGColor(colorSpace: space, components: [CGFloat(r) / 255, CGFloat(g) / 255, CGFloat(b) / 255, 1]) }
        func color(_ p: UInt32) -> CGColor? { color(Int(p & 0xFF), Int(p >> 8 & 0xFF), Int(p >> 16 & 0xFF)) }
        // Der Rand selbst ist fast einfarbig und die Farbe kommt auch sonst oft vor (z. B. ein breiter Fußbereich)
        var edge: [UInt32: Int] = [:]
        for y in max(0, h - 6)..<h { for x in stride(from: 0, to: w, by: 2) { edge[px[y * w + x], default: 0] += 1 } }
        let all = edge.values.reduce(0, +)
        if let e = edge.max(by: { $0.value < $1.value }), e.key >> 24 > 250, e.value * 100 > all * 85, count[e.key, default: 0] * 100 > total * 8 { return color(e.key) }
        // Die bisherige Farbe bleibt, solange sie noch gut vertreten ist
        if let o = old?.components, o.count >= 3, old?.colorSpace == space {
            let q = UInt32((o[0] * 255).rounded()) | UInt32((o[1] * 255).rounded()) << 8 | UInt32((o[2] * 255).rounded()) << 16 | 0xFF00_0000
            if count[q, default: 0] * 2 >= top.value { return old }
        }
        if top.value * 100 >= total * 4 { return color(top.key) }
        // Nur Bild oder Video zu sehen: nichts ändern, beim ersten Mal der Durchschnitt
        return old ?? color(sum.0 / total, sum.1 / total, sum.2 / total)
    }
}

/// Die farbige Fläche unter dem Fenster, dazu die beiden Zwickel an seinen runden Ecken
private final class FloorStrip: NSPanel {
    var target: CGWindowID = 0
    var frameOfTarget = CGRect.null
    var busy = false
    var color: CGColor?
    /// Neue Farbe, die sich noch bestätigen muss
    var pending: CGColor?
    private let fill = CAShapeLayer()
    /// Lässt die Farbe zum Bildschirmrand hin auslaufen, dort ist das Hintergrundbild zu sehen
    private let fade = CAGradientLayer()
    private static let radius: CGFloat = 10.5
    /// So weit liegt die Fläche über der Unterkante, damit keine Trennlinie bleibt
    private static let lap: CGFloat = 1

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
        collectionBehavior = [.transient, .ignoresCycle, .fullScreenNone]
        setAccessibilityElement(false)
        fill.fillRule = .evenOdd
        fade.startPoint = CGPoint(x: 0.5, y: 0); fade.endPoint = CGPoint(x: 0.5, y: 1)
        fill.mask = fade
        let v = NSView()
        v.wantsLayer = true
        v.layer?.addSublayer(fill)
        contentView = v
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
    override func isAccessibilityElement() -> Bool { false }

    func place(under f: CGRect, screen: NSScreen) {
        let s = screen.frame, gap = screen.cgFrame.maxY - f.maxY, k = Self.radius
        let r = CGRect(x: s.minX, y: s.minY, width: s.width, height: gap + k)
        guard r != frame || fill.path == nil else { return }
        setFrame(r, display: false)
        let p = CGMutablePath()
        p.addRect(CGRect(x: 0, y: 0, width: r.width, height: gap + Self.lap))
        // Zwickel: Quadrat in der Ecke ohne den Viertelkreis des Fensters
        let l = max(0, f.minX - s.minX), e = min(r.width, f.maxX - s.minX), y = gap + Self.lap, top = gap + k
        // Etwas kleinerer Kreis: deckt auch die feine Linie ab, die macOS innen um das Fenster zeichnet
        let q = k - 1, a = asin(min(1, (k - Self.lap) / q)), dx = q * cos(a)
        p.move(to: CGPoint(x: l, y: y)); p.addLine(to: CGPoint(x: l, y: top))
        p.addArc(center: CGPoint(x: l + k, y: top), radius: q, startAngle: .pi, endAngle: .pi + a, clockwise: false)
        p.addLine(to: CGPoint(x: l + k - dx, y: y)); p.closeSubpath()
        p.move(to: CGPoint(x: e, y: y)); p.addLine(to: CGPoint(x: e, y: top))
        p.addArc(center: CGPoint(x: e - k, y: top), radius: q, startAngle: 0, endAngle: -a, clockwise: true)
        p.addLine(to: CGPoint(x: e - k + dx, y: y)); p.closeSubpath()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.contentsScale = screen.backingScaleFactor
        fill.frame = CGRect(origin: .zero, size: r.size)
        fill.path = p
        // Unten durchsichtig, an der Fensterkante deckend; sanft an beiden Enden, damit kein Streifen entsteht
        let n = 16
        fade.frame = fill.bounds
        fade.colors = (0...n).map { i in let t = CGFloat(i) / CGFloat(n); return CGColor(gray: 0, alpha: t * t * (3 - 2 * t)) }
        fade.locations = (0...n).map { NSNumber(value: Double(CGFloat($0) / CGFloat(n) * gap * 0.72 / r.height)) }
        CATransaction.commit()
    }

    func show(_ c: CGColor, animated: Bool) {
        color = c
        CATransaction.begin()
        if animated { CATransaction.setAnimationDuration(0.18) } else { CATransaction.setDisableActions(true) }
        fill.fillColor = c
        CATransaction.commit()
    }
}
