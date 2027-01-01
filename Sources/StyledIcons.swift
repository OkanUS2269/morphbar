import AppKit
import SwiftUI

// MARK: - App-Icons je Stil

/// Passt App-Icons an den gewählten Stil an: eigene Zeichnungen für typische Mac-Apps,
/// alle übrigen Icons bekommen nur eine andere Form. Liegen private Original-Icons bereit, haben sie Vorrang.
enum StyledAppIcon {
    enum Kind: String, CaseIterable {
        case folder, mail, browser, settings, calculator, notes, document, photos, music, store, calendar, terminal, monitor, messages
    }

    private static let kinds: [String: Kind] = [
        "com.apple.finder": .folder, "com.apple.mail": .mail, "com.apple.Safari": .browser,
        "com.apple.systempreferences": .settings, "com.apple.calculator": .calculator, "com.apple.Notes": .notes,
        "com.apple.TextEdit": .document, "com.apple.Photos": .photos, "com.apple.Music": .music,
        "com.apple.AppStore": .store, "com.apple.iCal": .calendar, "com.apple.Terminal": .terminal,
        "com.apple.ActivityMonitor": .monitor, "com.apple.MobileSMS": .messages,
    ]

    static func make(for url: URL, original: NSImage, style: TaskbarStyle, originals: Bool) -> NSImage {
        let id = Bundle(url: url)?.bundleIdentifier ?? ""
        if style == .horizon { return sharp(original) }
        if id == "com.obsproject.obs-studio", let disc = circle(original) { return disc }
        if let kind = kinds[id] {
            return (originals ? originalFile(kind, style: style) : nil) ?? draw(kind, style: style)
        }
        return cutOut(original) ?? reshape(original, style: style)
    }

    /// Unverändert, aber nur eine Fassung in 256 Pixeln: bleibt auch groß in der App-Übersicht scharf
    private static func sharp(_ img: NSImage) -> NSImage {
        let n = 256
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0), let g = NSGraphicsContext(bitmapImageRep: rep) else { return img }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = g
        g.imageInterpolation = .high
        img.draw(in: NSRect(x: 0, y: 0, width: n, height: n), from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        rep.size = NSSize(width: 64, height: 64)
        let out = NSImage(size: rep.size)
        out.addRepresentation(rep)
        return out
    }

    /// Original-Icon aus „Logos/apps/<Stil>/<Art>.png|svg“ (nur privat, nicht im Git) – nil, wenn es fehlt
    static func originalFile(_ kind: Kind, style: TaskbarStyle) -> NSImage? {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("AppIcons/\(style.rawValue)") else { return nil }
        for ext in ["png", "svg", "ico"] {
            guard let img = NSImage(contentsOf: dir.appendingPathComponent("\(kind.rawValue).\(ext)")) else { continue }
            return raster {
                img.draw(in: NSRect(x: 3, y: 3, width: 94, height: 94), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
        }
        return nil
    }

    /// Das Icon, das macOS heute für diese App zeigt
    static func current(_ kind: Kind) -> NSImage? {
        kinds.first { $0.value == kind }.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.key) }.map { NSWorkspace.shared.icon(forFile: $0.path) }
    }

    // MARK: Zeichenfläche

    private static let px = 192
    /// Größe der angepassten Mac-Icons in Prozent der Icon-Fläche
    private static let motif: CGFloat = 78
    private static var motifRect: NSRect { NSRect(x: (100 - motif) / 2, y: (100 - motif) / 2, width: motif, height: motif) }

    /// Zeichnet in eine Bitmap; Koordinaten 0…100, Ursprung oben links
    private static func raster(_ body: () -> Void) -> NSImage {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let base = NSGraphicsContext(bitmapImageRep: rep) else { return NSImage() }
        let cg = base.cgContext
        cg.translateBy(x: 0, y: CGFloat(px))
        cg.scaleBy(x: CGFloat(px) / 100, y: -CGFloat(px) / 100)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
        NSGraphicsContext.current?.imageInterpolation = .high
        body()
        NSGraphicsContext.restoreGraphicsState()
        rep.size = NSSize(width: 64, height: 64)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        return img
    }

    // MARK: Freistellen

    /// Runder Ausschnitt aus der Kachel (OBS: das Logo selbst ist rund, der Grund hat einen Farbrand)
    private static func circle(_ icon: NSImage) -> NSImage? {
        let flat = raster { icon.draw(in: NSRect(x: 0, y: 0, width: 100, height: 100), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil) }
        guard let rep = flat.representations.first as? NSBitmapImageRep, let box = tileBounds(rep) else { return nil }
        let k = motif / (box.width * 0.90)
        return raster {
            NSBezierPath(ovalIn: motifRect).addClip()
            flat.draw(in: NSRect(x: 50 - box.midX * k, y: 50 - box.midY * k, width: 100 * k, height: 100 * k),
                      from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }

    /// Entfernt die macOS-Kachel und lässt nur das Motiv übrig, wie bei Windows-Icons.
    /// nil, wenn es keine Kachel gibt oder ihr Hintergrund nicht gleichmäßig genug ist.
    static func cutOut(_ icon: NSImage) -> NSImage? {
        let flat = raster { icon.draw(in: NSRect(x: 0, y: 0, width: 100, height: 100), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil) }
        guard let rep = flat.representations.first as? NSBitmapImageRep, let box = tileBounds(rep), let data = rep.bitmapData else { return nil }
        let n = px, row = rep.bytesPerRow
        typealias C = SIMD3<Float>
        var col = [C](repeating: .zero, count: n * n)
        for y in 0..<n { for x in 0..<n {
            let q = data + y * row + x * 4, a = max(Float(q[3]), 1)
            col[y * n + x] = C(Float(q[0]), Float(q[1]), Float(q[2])) / a
        } }
        func len(_ v: C) -> Float { (v * v).sum().squareRoot() }

        // Innenfläche der Kachel: etwas nach innen versetzt, damit Rand und Schatten wegfallen
        let u = Float(n) / 100
        let cx = Float(box.midX) * u, cy = Float(box.midY) * u, half = Float(box.width) * u / 2 * 0.93, r = half * 0.46
        func inside(_ x: Int, _ y: Int, _ inset: Float = 0) -> Bool {
            let h = half - inset, dx = max(abs(Float(x) + 0.5 - cx) - (h - r), 0), dy = max(abs(Float(y) + 0.5 - cy) - (h - r), 0)
            return (dx * dx + dy * dy).squareRoot() <= r
        }
        var ring: [(Int, Int)] = []
        for y in 0..<n { for x in 0..<n where inside(x, y) && !inside(x, y, 2) { ring.append((x, y)) } }

        // Hintergrund als Farbverlauf (Ebene je Farbkanal) an den Rand anpassen, Ausreißer verwerfen
        func fit(_ pts: [(Int, Int)]) -> (C, C, C) {
            var m = C.zero, sx: Float = 0, sy: Float = 0
            for (x, y) in pts { m += col[y * n + x]; sx += Float(x); sy += Float(y) }
            let k = Float(pts.count); m /= k; sx /= k; sy /= k
            var xx: Float = 0, yy: Float = 0, xy: Float = 0, vx = C.zero, vy = C.zero
            for (x, y) in pts {
                let dx = Float(x) - sx, dy = Float(y) - sy, d = col[y * n + x] - m
                xx += dx * dx; yy += dy * dy; xy += dx * dy; vx += d * dx; vy += d * dy
            }
            let det = max(xx * yy - xy * xy, 1)
            let gx = (vx * yy - vy * xy) / det, gy = (vy * xx - vx * xy) / det
            return (m - gx * sx - gy * sy, gx, gy)
        }
        guard ring.count > 50 else { return nil }
        var model = fit(ring)
        func bg(_ x: Int, _ y: Int) -> C { (model.0 + model.1 * Float(x) + model.2 * Float(y)).clamped(lowerBound: .zero, upperBound: .one) }
        func dist(_ x: Int, _ y: Int) -> Float { len(col[y * n + x] - bg(x, y)) }
        var good = ring
        for limit in [0.35, 0.2, 0.12] as [Float] {
            good = ring.filter { dist($0.0, $0.1) < limit }
            guard good.count * 10 > ring.count * 7 else { return nil }
            model = fit(good)
        }
        let tol: Float = 0.11
        guard ring.filter({ dist($0.0, $0.1) < tol }).count * 100 > ring.count * 82 else { return nil }

        // Vom Rand her fluten: alles Zusammenhängende in Hintergrundfarbe fällt weg
        var gone = [Bool](repeating: false, count: n * n), stack: [(Int, Int)] = []
        for y in 0..<n { for x in 0..<n where !inside(x, y) { gone[y * n + x] = true } }
        for (x, y) in ring where dist(x, y) < tol { gone[y * n + x] = true; stack.append((x, y)) }
        while let (x, y) = stack.popLast() {
            for (a, b) in [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)] where a >= 0 && b >= 0 && a < n && b < n && !gone[b * n + a] && dist(a, b) < tol {
                gone[b * n + a] = true; stack.append((a, b))
            }
        }

        // Auf heller Kachel auch den grauen Schlagschatten des Motivs entfernen
        let mid = bg(n / 2, n / 2)
        if mid.min() > 0.82 {
            let before = gone, kept = gone.lazy.filter { !$0 }.count
            for y in 1..<(n - 1) { for x in 1..<(n - 1) where gone[y * n + x] && inside(x, y) { stack.append((x, y)) } }
            while let (x, y) = stack.popLast() {
                for (a, b) in [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)] where a >= 0 && b >= 0 && a < n && b < n && !gone[b * n + a] {
                    let c = col[b * n + a]
                    // sanfter Übergang: kaum Farbe, noch recht hell, kein harter Sprung zum Nachbarn
                    if c.max() - c.min() < 0.12, c.min() > 0.66, len(c - col[y * n + x]) < 0.07 { gone[b * n + a] = true; stack.append((a, b)) }
                }
            }
            // Fiele zu viel weg, war es kein Schatten, sondern ein graues Motiv
            if gone.lazy.filter({ !$0 }).count * 100 < kept * 70 { gone = before }
        }

        /// Ersatz, wenn Freistellen nicht taugt: rund ausschneiden, sofern außerhalb des Kreises nur Hintergrund liegt
        func round() -> NSImage? {
            let full = half / 0.93, rad = full * 0.97
            for y in 0..<n { for x in 0..<n where inside(x, y) {
                let dx = Float(x) + 0.5 - cx, dy = Float(y) + 0.5 - cy
                if (dx * dx + dy * dy).squareRoot() > rad, dist(x, y) > tol * 1.4 { return nil }
            } }
            let k = motif / CGFloat(rad * 2 / u)
            return raster {
                NSBezierPath(ovalIn: motifRect).addClip()
                flat.draw(in: NSRect(x: 50 - CGFloat(cx / u) * k, y: 50 - CGFloat(cy / u) * k, width: 100 * k, height: 100 * k),
                          from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
        }

        // Krümel entfernen; sind es viele, ist der Hintergrund zu unruhig zum Freistellen
        var seen = gone, crumbs = 0
        for start in 0..<(n * n) where !seen[start] {
            var part = [start], i = 0
            seen[start] = true
            while i < part.count {
                let q = part[i], x = q % n, y = q / n
                i += 1
                for (a, b) in [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)] where a >= 0 && b >= 0 && a < n && b < n && !seen[b * n + a] {
                    seen[b * n + a] = true; part.append(b * n + a)
                }
            }
            if part.count < n / 8 { crumbs += 1; for q in part { gone[q] = true } }
        }
        if crumbs > 70 { return round() }

        // Nur Motiv behalten; weiche Kanten aus dem Hintergrund herausrechnen
        var alpha = [Float](repeating: 0, count: n * n), out = col
        var minX = n, minY = n, maxX = 0, maxY = 0, count = 0, pale = 0, dark = 0
        for y in 3..<(n - 3) { for x in 3..<(n - 3) where !gone[y * n + x] {
            var edge = false, far: Float = 0
            for b in -3...3 { for a in -3...3 {
                if gone[(y + b) * n + x + a] { edge = true } else { far = max(far, dist(x + a, y + b)) }
            } }
            var al: Float = 1
            if edge {
                al = min(1, dist(x, y) / max(far * 0.92, 0.01))
                if al < 1 { out[y * n + x] = ((col[y * n + x] - bg(x, y) * (1 - al)) / max(al, 0.05)).clamped(lowerBound: .zero, upperBound: .one) }
            }
            alpha[y * n + x] = al
            if al > 0.5 {
                count += 1
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                let c = out[y * n + x]
                if c.min() > 0.82 { pale += 1 }
                if c.max() < 0.28 { dark += 1 }
            }
        } }
        let tile = half * half * 4
        guard Float(count) > tile * 0.05, Float(count) < tile * 0.93, maxX - minX > n / 6 || maxY - minY > n / 6 else { return round() }
        // Überwiegend schwarze Motive wären auf dunkler Leiste unsichtbar
        if dark * 100 > count * 60 { return round() }

        // Weißes Zeichen auf farbiger Kachel: in der Kachelfarbe zeigen, sonst wäre es nur ein weißer Umriss
        if pale * 100 > count * 88 {
            let c = bg(n / 2, n / 2)
            guard c.max() > 0.45, c.max() - c.min() > 0.22 else { return round() }
            for y in 0..<n { for x in 0..<n where alpha[y * n + x] > 0 { out[y * n + x] = bg(x, y) } }
        }

        guard let res = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: n * 4, bitsPerPixel: 32),
              let o = res.bitmapData else { return nil }
        for i in 0..<(n * n) {
            let a = alpha[i], c = out[i] * a * 255
            o[i * 4] = UInt8(c.x); o[i * 4 + 1] = UInt8(c.y); o[i * 4 + 2] = UInt8(c.z); o[i * 4 + 3] = UInt8(a * 255)
        }
        let cut = NSImage(size: NSSize(width: 100, height: 100))
        cut.addRepresentation(res); res.size = cut.size
        // Motiv auf die volle Größe bringen
        let w = CGFloat(maxX - minX + 1) / CGFloat(u), h = CGFloat(maxY - minY + 1) / CGFloat(u)
        let k = motif / max(w, h), mx = CGFloat(minX + maxX + 1) / 2 / CGFloat(u), my = CGFloat(minY + maxY + 1) / 2 / CGFloat(u)
        return raster {
            cut.draw(in: NSRect(x: 50 - mx * k, y: 50 - my * k, width: 100 * k, height: 100 * k), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }

    // MARK: Form der übrigen Icons

    /// Nur die typische macOS-Kachel wird umgeformt; frei geformte Icons bleiben, wie sie sind.
    private static func reshape(_ icon: NSImage, style: TaskbarStyle) -> NSImage {
        let full = NSRect(x: 0, y: 0, width: 100, height: 100)
        let flat = raster { icon.draw(in: full, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil) }
        let scale = motif / 100
        let side = 100 * scale, o = (100 - side) / 2
        guard let rep = flat.representations.first as? NSBitmapImageRep, let box = tileBounds(rep) else {
            return raster { icon.draw(in: motifRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil) }
        }
        let radius: CGFloat = side * 0.25
        return raster {
            let target = NSRect(x: o, y: o, width: side, height: side)
            let clip = NSBezierPath(roundedRect: target, xRadius: radius, yRadius: radius)
            NSGraphicsContext.saveGraphicsState()
            clip.addClip()
            // Runde Ecken der macOS-Kachel mit der jeweiligen Randfarbe auffüllen
            let inset = box.width * 0.09, u = CGFloat(px) / 100
            for (right, bottom) in [(false, false), (true, false), (false, true), (true, true)] {
                let x = right ? box.maxX - inset : box.minX + inset, y = bottom ? box.maxY - inset : box.minY + inset
                (rep.colorAt(x: Int(x * u), y: Int(y * u))?.withAlphaComponent(1) ?? .white).setFill()
                NSRect(x: right ? 50 : o, y: bottom ? 50 : o, width: side / 2, height: side / 2).fill()
            }
            let k = side * 1.03 / box.width
            let w = 100 * k
            icon.draw(in: NSRect(x: 50 - box.midX * k, y: 50 - box.midY * k, width: w, height: w),
                      from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            if style == .win7 || style == .xp { gloss(target, strength: style == .xp ? 0.42 : 0.34) }
            NSGraphicsContext.restoreGraphicsState()
            if style == .win7 || style == .xp {
                let edge = NSBezierPath(roundedRect: target.insetBy(dx: 1, dy: 1), xRadius: radius - 1, yRadius: radius - 1)
                edge.lineWidth = 2
                (style == .xp ? NSColor(white: 0, alpha: 0.40) : NSColor(white: 1, alpha: 0.45)).setStroke()
                edge.stroke()
            }
        }
    }

    /// Umriss der macOS-Kachel (0…100) – nil, wenn das Icon rund oder frei geformt ist
    private static func tileBounds(_ rep: NSBitmapImageRep) -> NSRect? {
        func alpha(_ x: Int, _ y: Int) -> CGFloat {
            rep.colorAt(x: min(max(x, 0), px - 1), y: min(max(y, 0), px - 1))?.alphaComponent ?? 0
        }
        let mid = px / 2
        guard let l = (0..<mid).first(where: { alpha($0, mid) > 0.9 }), let r = (mid..<px).last(where: { alpha($0, mid) > 0.9 }),
              let t = (0..<mid).first(where: { alpha(mid, $0) > 0.9 }), let b = (mid..<px).last(where: { alpha(mid, $0) > 0.9 }) else { return nil }
        let w = r - l + 1, h = b - t + 1
        guard w > px / 2, abs(w - h) <= px / 40 else { return nil }
        let i = w / 10
        for (x, y) in [(l + i, t + i), (r - i, t + i), (l + i, b - i), (r - i, b - i)] where alpha(x, y) < 0.9 { return nil }
        let u = 100 / CGFloat(px)
        return NSRect(x: CGFloat(l) * u, y: CGFloat(t) * u, width: CGFloat(w) * u, height: CGFloat(h) * u)
    }

    private static func gloss(_ r: NSRect, strength: CGFloat) {
        let p = NSBezierPath(ovalIn: NSRect(x: r.minX - r.width * 0.3, y: r.minY - r.height * 0.55, width: r.width * 1.6, height: r.height))
        NSGradient(starting: NSColor(white: 1, alpha: strength), ending: NSColor(white: 1, alpha: strength * 0.25))?.draw(in: p, angle: 90)
    }

    // MARK: Eigene Zeichnungen

    private static func rgb(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
    private static func mix(_ c: NSColor, _ o: NSColor, _ f: CGFloat) -> NSColor { c.blended(withFraction: f, of: o) ?? c }

    private static func rr(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat = 0) -> NSBezierPath {
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
    }
    private static func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSBezierPath {
        NSBezierPath(ovalIn: NSRect(x: x, y: y, width: w, height: h))
    }
    private static func poly(_ pts: [(CGFloat, CGFloat)]) -> NSBezierPath {
        let p = NSBezierPath()
        for (i, q) in pts.enumerated() { i == 0 ? p.move(to: NSPoint(x: q.0, y: q.1)) : p.line(to: NSPoint(x: q.0, y: q.1)) }
        p.close()
        return p
    }

    /// Vorschau aller Zeichnungen
    static func draw(_ kind: Kind, style: TaskbarStyle) -> NSImage {
        let classic = style == .xp || style == .win7
        let r: CGFloat = style == .win10 ? 0 : (style == .win11 ? 9 : 5)

        /// Füllt eine Fläche in der Machart des Stils: flach, sanfter Verlauf oder plastisch mit Kontur
        func fill(_ p: NSBezierPath, _ hex: Int, outline: Bool = true) {
            let c = rgb(hex)
            switch style {
            case .win10: c.setFill(); p.fill()
            case .linux: NSGradient(starting: mix(c, .white, 0.10), ending: mix(c, .black, 0.06))?.draw(in: p, angle: 90)
            case .win11, .horizon: NSGradient(starting: mix(c, .white, 0.28), ending: mix(c, .black, 0.08))?.draw(in: p, angle: 90)
            case .win7, .xp:
                NSGradient(starting: mix(c, .white, style == .xp ? 0.50 : 0.42), ending: mix(c, .black, style == .xp ? 0.12 : 0.18))?.draw(in: p, angle: 90)
                if outline {
                    NSGraphicsContext.saveGraphicsState()
                    p.addClip()
                    p.lineWidth = style == .xp ? 5 : 3.5
                    mix(c, .black, style == .xp ? 0.48 : 0.38).setStroke()
                    p.stroke()
                    NSGraphicsContext.restoreGraphicsState()
                }
            }
        }
        func line(_ pts: [(CGFloat, CGFloat)], _ hex: Int, _ w: CGFloat) {
            let p = NSBezierPath()
            for (i, q) in pts.enumerated() { i == 0 ? p.move(to: NSPoint(x: q.0, y: q.1)) : p.line(to: NSPoint(x: q.0, y: q.1)) }
            p.lineWidth = w
            p.lineCapStyle = style == .win10 ? .butt : .round
            p.lineJoinStyle = style == .win10 ? .miter : .round
            rgb(hex).setStroke()
            p.stroke()
        }
        func shine(_ p: NSBezierPath) {
            guard classic else { return }
            NSGraphicsContext.saveGraphicsState()
            p.addClip()
            gloss(p.bounds, strength: 0.45)
            NSGraphicsContext.restoreGraphicsState()
        }

        return raster {
            if classic {
                let sh = NSShadow()
                sh.shadowColor = NSColor(white: 0, alpha: 0.45); sh.shadowBlurRadius = 5; sh.shadowOffset = NSSize(width: 2, height: -3)
                sh.set()
                NSGraphicsContext.current?.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
            }
            switch kind {
            case .folder:
                fill(poly([(8, 20), (38, 20), (46, 29), (92, 29), (92, 70), (8, 70)]), style == .linux ? 0x2A8BC0 : 0xE0A22B)
                if style != .win10 && style != .linux { fill(rr(17, 25, 66, 40, 2), 0xF6F6F2) }
                let front = classic ? poly([(4, 42), (96, 42), (90, 84), (10, 84)]) : rr(8, 38, 84, 45, r)
                fill(front, style == .linux ? 0x3DAEE9 : 0xFFCF4B)
                if !classic { fill(rr(32, 69, 36, 14, style == .win10 ? 0 : 4), style == .linux ? 0x1D7FB5 : 0x2D8CDB) }
                shine(front)
            case .mail:
                let env = rr(7, 22, 86, 58, r)
                fill(env, classic ? 0xF4EBCB : 0x1683D8)
                line([(10, 27), (50, 57), (90, 27)], classic ? 0xA08A4A : 0xFFFFFF, classic ? 4 : 6)
                if classic {
                    line([(10, 77), (38, 49)], 0xC9B77C, 2.5); line([(90, 77), (62, 49)], 0xC9B77C, 2.5)
                    fill(rr(68, 27, 16, 14), 0xD9452F)
                }
            case .browser:
                let g = oval(9, 9, 82, 82)
                fill(g, 0x1E88DA)
                NSGraphicsContext.saveGraphicsState()
                g.addClip()
                if classic {
                    fill(poly([(18, 24), (40, 14), (52, 26), (44, 42), (30, 50), (20, 42)]), 0x55B046, outline: false)
                    fill(poly([(56, 44), (78, 36), (94, 52), (80, 78), (64, 74)]), 0x55B046, outline: false)
                    fill(poly([(32, 60), (46, 62), (48, 82), (38, 90), (28, 74)]), 0x55B046, outline: false)
                } else {
                    for p in [oval(32, 9, 36, 82), rr(48, 9, 4, 82)] { p.lineWidth = 4; NSColor.white.setStroke(); p.stroke() }
                    line([(9, 50), (91, 50)], 0xFFFFFF, 4); line([(14, 30), (86, 30)], 0xFFFFFF, 4); line([(14, 70), (86, 70)], 0xFFFFFF, 4)
                }
                NSGraphicsContext.restoreGraphicsState()
                shine(g)
            case .settings:
                let gear = NSBezierPath()
                for i in 0..<32 {
                    let a = (CGFloat(i) - 0.5) / 32 * 2 * .pi, d: CGFloat = (i / 2) % 2 == 0 ? 43 : 33
                    let q = NSPoint(x: 50 + cos(a) * d, y: 50 + sin(a) * d)
                    i == 0 ? gear.move(to: q) : gear.line(to: q)
                }
                gear.close()
                gear.append(oval(36, 36, 28, 28))
                gear.windingRule = .evenOdd
                fill(gear, style == .win10 ? 0xE6E6E6 : (style == .xp ? 0x5B8DD6 : 0x8C98A6))
            case .calculator:
                fill(rr(18, 7, 64, 86, r), classic ? 0xB9C6D6 : 0x3A4654)
                fill(rr(26, 15, 48, 18, r / 3), classic ? 0xCFE6C2 : 0x8FD0F5)
                for row in 0..<4 { for col in 0..<3 {
                    fill(rr(26 + CGFloat(col) * 17.5, 40 + CGFloat(row) * 12, 13, 8.5, r / 4), col == 2 ? 0xF08A24 : (classic ? 0xF4F6F9 : 0xD9DFE6), outline: false)
                } }
            case .notes:
                fill(poly([(14, 10), (86, 10), (86, 66), (64, 90), (14, 90)]), 0xFFE873)
                fill(poly([(86, 66), (64, 66), (64, 90)]), 0xE5BE35)
                for y in [30, 44, 58] as [CGFloat] { line([(25, y), (75, y)], 0x9A7C1C, 3.5) }
            case .document:
                fill(rr(18, 10, 64, 82, r / 2), 0xF7FAFD)
                fill(rr(18, 10, 64, 15, 0), 0x3B8FDD)
                for y in [38, 50, 62, 74] as [CGFloat] { line([(28, y), (y == 74 ? 56 : 72, y)], 0x7B8FA5, 3.5) }
            case .photos:
                let frame = rr(7, 16, 86, 68, r)
                fill(frame, 0xFBFBFB)
                let sky = NSRect(x: 14, y: 23, width: 72, height: 54)
                fill(NSBezierPath(rect: sky), 0x6CBDF2, outline: false)
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(rect: sky).addClip()
                fill(oval(64, 28, 14, 14), 0xFFD43B, outline: false)
                fill(poly([(10, 80), (38, 42), (66, 80)]), 0x3C9A4B, outline: false)
                fill(poly([(44, 80), (66, 52), (92, 80)]), 0x5CBB5F, outline: false)
                NSGraphicsContext.restoreGraphicsState()
            case .music:
                let disc = classic ? oval(8, 8, 84, 84) : rr(10, 10, 80, 80, style == .win10 ? 0 : 16)
                fill(disc, classic ? 0xF08A24 : 0xD83B6A)
                line([(41, 69), (41, 31), (70, 25), (70, 62)], 0xFFFFFF, 6)
                for x in [26, 55] as [CGFloat] {
                    NSColor.white.setFill(); oval(x, x == 26 ? 61 : 54, 17, 14).fill()
                }
                shine(disc)
            case .store:
                let handle = NSBezierPath()
                handle.move(to: NSPoint(x: 35, y: 34))
                handle.curve(to: NSPoint(x: 65, y: 34), controlPoint1: NSPoint(x: 35, y: 5), controlPoint2: NSPoint(x: 65, y: 5))
                handle.lineWidth = 6
                rgb(style == .win10 || style == .win11 ? 0xE6EEF5 : 0x5F6F80).setStroke()
                handle.stroke()
                let bag = classic ? poly([(14, 31), (86, 31), (91, 91), (9, 91)]) : rr(11, 31, 78, 60, r)
                fill(bag, 0x1B7FD4)
                NSColor.white.setFill()
                poly([(40, 46), (40, 76), (66, 61)]).fill()
                shine(bag)
            case .calendar:
                fill(rr(11, 14, 78, 76, r), 0xFAFBFC)
                fill(rr(11, 14, 78, 21, r / 2), classic ? 0xD2452F : 0x1B7FD4)
                for row in 0..<3 { for col in 0..<4 {
                    fill(rr(20 + CGFloat(col) * 16, 43 + CGFloat(row) * 14, 11, 9, r / 5), row == 1 && col == 2 ? 0xE8542F : 0xA9B8C8, outline: false)
                } }
            case .terminal:
                fill(rr(6, 14, 88, 72, r), classic ? 0xD5DCE6 : 0x2B2F36)
                fill(rr(classic ? 11 : 6, 14, classic ? 78 : 88, 13, 0), classic ? 0x2E6BD6 : 0x5C6470, outline: false)
                if classic { NSColor.black.setFill(); NSBezierPath(rect: NSRect(x: 11, y: 27, width: 78, height: 54)).fill() }
                line([(20, 39), (34, 50), (20, 61)], 0xF2F2F2, 5); line([(42, 63), (62, 63)], 0xF2F2F2, 5)
            case .monitor:
                fill(rr(7, 12, 86, 62, r), classic ? 0xC3CCD8 : 0x39424E)
                fill(rr(36, 76, 28, 12, 1), classic ? 0xC3CCD8 : 0x6A7686)
                NSColor(srgbRed: 0.03, green: 0.14, blue: 0.08, alpha: 1).setFill()
                NSBezierPath(rect: NSRect(x: 14, y: 19, width: 72, height: 48)).fill()
                line([(17, 52), (30, 52), (38, 30), (50, 60), (60, 40), (67, 50), (83, 50)], 0x4BE07A, 4)
            case .messages:
                let b = NSBezierPath()
                b.append(rr(8, 14, 84, 58, style == .win10 ? 0 : 16))
                b.append(poly([(24, 64), (52, 70), (24, 92)]))
                b.windingRule = .nonZero
                if classic { rgb(0x4DB04A).setFill(); b.fill(); shine(rr(8, 14, 84, 58, 16)) } else { fill(b, 0x2FA84F) }
                NSColor.white.setFill()
                for x in [27, 45, 63] as [CGFloat] { oval(x, 38, 10, 10).fill() }
            }
            if classic { NSGraphicsContext.current?.cgContext.endTransparencyLayer() }
        }
    }
}

// MARK: - System-Symbole je Stil

/// Symbole im Infobereich und in der Leiste, gezeichnet in der Machart des gewählten Stils
struct SystemGlyph: View {
    enum Kind {
        case wifi(on: Bool, connected: Bool, level: Double)
        case volume(level: Double, muted: Bool)
        case battery(BatteryInfo)
        case bell, chevron, search, taskView
    }
    let kind: Kind
    /// Grundgröße; im Infobereich 13, in der Leiste abhängig von der Symbolgröße
    var size: CGFloat = 13
    @ObservedObject private var settings = Settings.shared

    private var style: TaskbarStyle { settings.taskbarStyle }
    private var weight: Font.Weight {
        switch style {
        case .win10: return .light
        case .linux: return .regular
        default: return .medium
        }
    }

    var body: some View {
        glyph.shadow(color: .black.opacity(originalImage != nil ? 0 : (style == .win7 || style == .xp ? 0.55 : 0)), radius: style == .xp ? 0.5 : 1, x: style == .xp ? 0.5 : 0, y: 0.8)
    }

    private func symbol(_ name: String, value: Double? = nil, scale: CGFloat = 1, weight w: Font.Weight? = nil) -> some View {
        Image(systemName: name, variableValue: value).font(.system(size: size * scale, weight: w ?? weight))
    }

    /// Original-Grafik von Windows 7 oder Zeichen aus der Symbolschrift von Windows 10/11, falls vorhanden
    private var originalImage: NSImage? {
        if style == .xp {
            switch kind {
            case let .wifi(on, connected, _): return Originals.xp(on && connected ? "wifi" : "wifi_x")
            case let .volume(level, muted): return Originals.xp(muted || level <= 0.001 ? "vol_x" : "vol")
            case let .battery(b): return Originals.xp("bat_\(b.charging ? 8 : (b.percent > 66 ? 0 : (b.percent > 33 ? 9 : (b.percent > 12 ? 1 : 2))))")
            case .bell: return Originals.xp("info")
            case .chevron: return Originals.xp("chev_0")
            case .search: return Originals.xp("search")
            default: return nil
            }
        }
        guard style == .win7 else { return nil }
        switch kind {
        case let .wifi(on, connected, level):
            return Originals.win7(!on || !connected ? "wifi_x" : "wifi_\(min(5, max(1, Int((level * 5).rounded(.up)))))")
        case let .volume(level, muted):
            return Originals.win7(muted ? "vol_0" : (level <= 0.001 ? "vol_1" : (level < 0.34 ? "vol_2" : (level < 0.67 ? "vol_3" : "vol_4"))))
        case let .battery(b):
            let p = Double(min(100, max(0, b.percent))) / 100
            return Originals.win7(b.charging ? "batc_\(Int((p * 9).rounded()))" : "bat_\(Int((p * 8).rounded()))")
        case .bell: return Originals.win7("flag")
        case .chevron: return Originals.win7("chev_0")
        default: return nil
        }
    }

    private var originalGlyph: (font: String, text: String)? {
        guard let font = Originals.glyphFont(style) else { return nil }
        let code: UInt32
        switch kind {
        case let .wifi(on, connected, level):
            code = !on || !connected ? 0xF384 : [0xE872, 0xE873, 0xE874, 0xE701][min(3, Int(level * 4))]
        case let .volume(level, muted):
            code = muted ? 0xE74F : (level <= 0.001 ? 0xE992 : (level < 0.34 ? 0xE993 : (level < 0.67 ? 0xE994 : 0xE995)))
        case let .battery(b):
            let n = min(10, max(0, Int((Double(b.percent) / 10).rounded())))
            if b.charging { code = n == 10 ? 0xEA93 : (n == 9 ? 0xE83E : 0xE85A + UInt32(n)) }
            else { code = n == 10 ? 0xE83F : 0xE850 + UInt32(n) }
        case .bell: code = style == .win11 ? 0xEA8F : 0xE91C
        case .chevron: code = 0xE70E
        case .search: code = 0xE721
        case .taskView: code = 0xE7C4
        }
        return UnicodeScalar(code).map { (font, String(Character($0))) }
    }

    @ViewBuilder private var glyph: some View {
        if let img = originalImage {
            // Der Akku von XP ist ein 16-Punkt-Pixelbild: ungeglättet bleibt er scharf
            let s = isBattery && style == .xp ? 16 : size * (isChevron ? 1.5 : 1.23)
            Image(nsImage: img).resizable().interpolation(isBattery && style == .xp ? .none : .high).scaledToFit().frame(width: s, height: s)
        } else if let g = originalGlyph {
            Text(g.text).font(.custom(g.font, fixedSize: size * (isChevron ? 0.85 : (isBattery ? 1.5 : 1.2))))
        } else {
            drawnGlyph
        }
    }
    private var isBattery: Bool { if case .battery = kind { return true } else { return false } }
    private var isChevron: Bool { if case .chevron = kind { return true } else { return false } }

    @ViewBuilder private var drawnGlyph: some View {
        switch kind {
        case let .wifi(on, connected, level): wifi(on, connected, level)
        case let .volume(level, muted): volume(level, muted)
        case let .battery(b): battery(b)
        case .bell:
            switch style {
            case .win10: symbol("text.bubble")
            case .win7: symbol("flag.fill")
            case .xp:
                symbol("info.circle.fill").symbolRenderingMode(.palette).foregroundStyle(Color.white, Color(red: 0.98, green: 0.62, blue: 0.10))
            default: symbol("bell", weight: .regular)
            }
        case .chevron:
            switch style {
            case .win7: symbol("arrowtriangle.up.fill", scale: 0.65)
            case .xp:
                ZStack {
                    Circle().fill(LinearGradient(colors: [Color(red: 0.50, green: 0.75, blue: 1), Color(red: 0.10, green: 0.36, blue: 0.85)], startPoint: .top, endPoint: .bottom))
                    Circle().strokeBorder(Color.white.opacity(0.6), lineWidth: 0.8)
                    Image(systemName: "chevron.up").font(.system(size: size * 0.6, weight: .heavy)).foregroundStyle(.white)
                }
                .frame(width: size * 1.25, height: size * 1.25)
            case .win10, .linux: symbol("chevron.up", scale: 0.85, weight: .regular)
            case .win11, .horizon: symbol("chevron.up", scale: 0.85, weight: .semibold)
            }
        case .search:
            if style == .xp {
                symbol("magnifyingglass", weight: .bold).foregroundStyle(LinearGradient(colors: [.white, Color(red: 0.70, green: 0.86, blue: 1)], startPoint: .top, endPoint: .bottom))
            } else {
                symbol("magnifyingglass", weight: style == .win10 || style == .linux ? .regular : weight)
            }
        case .taskView: taskView
        }
    }

    @ViewBuilder private func wifi(_ on: Bool, _ connected: Bool, _ level: Double) -> some View {
        if style == .win7 || style == .xp {
            // Ansteigende Balken; ohne Verbindung mit rotem Kreuz
            let lit = on && connected ? max(1, Int((level * 5).rounded(.up))) : 0
            HStack(alignment: .bottom, spacing: 1.2) {
                ForEach(0..<5, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 0.5)
                        .fill(i < lit ? (style == .xp ? Color(red: 0.55, green: 1, blue: 0.35) : Color.white) : Color.white.opacity(0.32))
                        .frame(width: size * 0.17, height: size * (0.32 + 0.18 * CGFloat(i)))
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if lit == 0 {
                    Image(systemName: "xmark.circle.fill").font(.system(size: size * 0.62)).symbolRenderingMode(.palette).foregroundStyle(.white, .red)
                }
            }
        } else if !on {
            symbol("wifi.slash")
        } else if connected {
            symbol("wifi", value: level)
        } else {
            symbol("wifi.exclamationmark")
        }
    }

    @ViewBuilder private func volume(_ level: Double, _ muted: Bool) -> some View {
        let filled = style == .win11 || style == .win7 || style == .xp
        let name = muted ? "speaker.slash" : "speaker.wave.2"
        if style == .xp {
            symbol(name + ".fill", value: level).symbolRenderingMode(.palette)
                .foregroundStyle(muted ? Color.red : Color(red: 0.93, green: 0.95, blue: 0.98), Color(red: 1, green: 0.88, blue: 0.35))
        } else {
            symbol(filled ? name + ".fill" : name, value: level)
        }
    }

    @ViewBuilder private func battery(_ b: BatteryInfo) -> some View {
        if style == .win11 || style == .linux {
            symbol(b.symbol)
        } else {
            let part = min(1, max(0.06, CGFloat(b.percent) / 100))
            let low = b.percent <= 20 && !b.charging
            let w = size * 1.65, h = size * (style == .win10 ? 0.72 : 0.86)
            let color: Color = low ? .red : (style == .win10 ? .primary : Color(red: 0.42, green: 0.90, blue: 0.28))
            HStack(spacing: 0.6) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: style == .win10 ? 0 : 2).fill(Color.black.opacity(style == .win10 ? 0 : 0.25))
                    Rectangle()
                        .fill(style == .win10 ? AnyShapeStyle(color) : AnyShapeStyle(LinearGradient(colors: [color.opacity(0.65), color], startPoint: .top, endPoint: .bottom)))
                        .frame(width: (w - 4) * part, height: h - 4).padding(.leading, 2)
                    RoundedRectangle(cornerRadius: style == .win10 ? 0 : 2).strokeBorder(Color.primary.opacity(0.95), lineWidth: 1)
                }
                .frame(width: w, height: h)
                Rectangle().fill(Color.primary.opacity(0.95)).frame(width: 1.6, height: h * 0.42)
            }
            .overlay {
                if b.charging {
                    Image(systemName: "bolt.fill").font(.system(size: size * 0.72, weight: .bold))
                        .foregroundStyle(style == .win10 ? Color.accentColor : Color(red: 1, green: 0.88, blue: 0.2))
                        .shadow(color: .black.opacity(0.7), radius: 0.8)
                }
            }
        }
    }

    /// „Aktive Anwendungen“
    @ViewBuilder private var taskView: some View {
        switch style {
        case .win10:
            // Großes Feld mit schmalen Streifen daneben
            HStack(spacing: size * 0.14) {
                VStack(spacing: size * 0.12) {
                    Rectangle().frame(height: size * 0.14)
                    Rectangle().strokeBorder(Color.primary, lineWidth: 1.2)
                    Rectangle().frame(height: size * 0.14)
                }
                .frame(width: size * 0.95)
                VStack(spacing: size * 0.12) {
                    Rectangle().frame(height: size * 0.36)
                    Rectangle()
                }
                .frame(width: size * 0.15)
            }
            .frame(height: size * 1.15)
        case .win7, .xp:
            // Zwei gestapelte Fenster mit Titelleiste
            ZStack {
                window(Color(red: 0.55, green: 0.72, blue: 0.92)).offset(x: size * 0.22, y: -size * 0.2)
                window(Color(red: 0.16, green: 0.45, blue: 0.90)).offset(x: -size * 0.18, y: size * 0.2)
            }
            .frame(width: size * 1.5, height: size * 1.35)
        case .linux: symbol("square.on.square")
        case .win11, .horizon: symbol("rectangle.on.rectangle")
        }
    }

    private func window(_ title: Color) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(title).frame(height: size * 0.26)
            Rectangle().fill(LinearGradient(colors: [.white, Color(white: 0.84)], startPoint: .top, endPoint: .bottom))
        }
        .frame(width: size * 1.1, height: size * 0.88)
        .clipShape(RoundedRectangle(cornerRadius: 1.5))
        .overlay(RoundedRectangle(cornerRadius: 1.5).strokeBorder(Color.black.opacity(0.5), lineWidth: 0.7))
    }
}
