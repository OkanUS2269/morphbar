import AppKit
import SwiftUI

/// Flüssiges Glas wie bei Apple („Liquid Glass“), für den Stil „Windows 11 Glas“. macOS bringt es erst ab
/// Version 26 mit; hier entsteht es aus einer dünnen Unschärfe des Hintergrunds, die zum Rand hin wie
/// durch eine Linse gebogen wird, und Lichtkanten darüber.
struct GlassBackdrop: NSViewRepresentable {
    var blur: CGFloat
    /// Eckenradius der Fläche, damit die Brechung den Rundungen folgt
    var radius: CGFloat = 0
    /// Breite des gebogenen Rands und wie weit er den Hintergrund versetzt
    var depth: CGFloat
    var bend: CGFloat
    /// Dämpft sehr helle Stellen dahinter (0 = gar nicht), damit weißer Text lesbar bleibt; Farben bleiben kräftig
    var calm: CGFloat = 0
    /// Nur die obere Kante (Taskleiste: die übrigen liegen am Bildschirmrand)
    var topOnly = false
    /// Selbst abrunden, wenn das Fenster größer ist als die Fläche (Inseln der Leiste)
    var clip = false

    static let available = NSClassFromString("CABackdropLayer") is CALayer.Type && NSClassFromString("CAFilter") != nil

    func makeNSView(context: Context) -> GlassNSView { GlassNSView() }
    func updateNSView(_ v: GlassNSView, context: Context) {
        v.spec = self
        v.needsLayout = true
    }
}

final class GlassNSView: NSView {
    var spec: GlassBackdrop?
    private var backdrop: CALayer?
    private var shown = ""

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        guard let cls = NSClassFromString("CABackdropLayer") as? CALayer.Type else { return }
        let l = cls.init()
        l.setValue(true, forKey: "windowServerAware")
        l.setValue(UUID().uuidString, forKey: "groupName")
        l.setValue(1.0, forKey: "scale")
        layer?.addSublayer(l)
        backdrop = l
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        guard let l = backdrop, let s = spec, bounds.width > 1, bounds.height > 1 else { return }
        let key = "\(bounds.size)|\(s.blur)|\(s.radius)|\(s.depth)|\(s.bend)|\(s.topOnly)|\(s.calm)"
        guard key != shown else { return }
        shown = key
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        l.frame = bounds
        if s.clip { layer?.cornerRadius = min(s.radius, bounds.height / 2); layer?.cornerCurve = .continuous; layer?.masksToBounds = true }
        l.filters = [Self.filter("gaussianBlur", ["inputRadius": s.blur, "inputNormalizeEdges": true]),
                     Self.filter("colorSaturate", ["inputAmount": 1.8]),
                     s.calm > 0 ? Self.filter("compressLuminance", ["inputAmount": s.calm]) : nil].compactMap { $0 }
        if let m = Self.lens(bounds.size, s) { l.setValue(m, forKey: "meshTransform") }
        CATransaction.commit()
    }

    private static func filter(_ name: String, _ values: [String: Any]) -> NSObject? {
        guard let c = NSClassFromString("CAFilter") as? NSObject.Type,
              let f = c.perform(NSSelectorFromString("filterWithType:"), with: name)?.takeUnretainedValue() as? NSObject else { return nil }
        for (k, v) in values { f.setValue(v, forKey: k) }
        return f
    }

    // MARK: Linse

    private struct Vertex { var fromX, fromY, toX, toY, toZ: CGFloat }
    private struct Face { var a, b, c, d: UInt32; var w: (Float, Float, Float, Float) = (0, 0, 0, 0) }

    /// Gitter, das den Rand nach innen greifen lässt: Je näher an der Kante, desto weiter innen liegt die
    /// Stelle des Hintergrunds, die dort zu sehen ist – so bricht eine gewölbte Glaskante das Licht.
    private static func lens(_ size: CGSize, _ s: GlassBackdrop) -> NSObject? {
        let sel = NSSelectorFromString("meshTransformWithVertexCount:vertices:faceCount:faces:depthNormalization:")
        guard let cls = NSClassFromString("CAMeshTransform"), let method = class_getClassMethod(cls, sel) else { return nil }
        let w = size.width, h = size.height, depth = min(s.depth, h * 0.4)
        func marks(_ len: CGFloat, start: Bool, end: Bool) -> [CGFloat] {
            let n = 14, reach = min(max(depth, s.radius), len * 0.49)
            let edge = (0...n).map { reach * CGFloat($0) / CGFloat(n) }
            return (start ? edge : [0]) + (end ? edge.reversed().map { len - $0 } : [len])
        }
        let xs = marks(w, start: !s.topOnly, end: !s.topOnly), ys = marks(h, start: true, end: !s.topOnly)
        let r = min(s.radius, w / 2, h / 2)
        /// Abstand zur Kante und Richtung nach innen
        func inward(_ x: CGFloat, _ y: CGFloat) -> (CGFloat, CGVector) {
            if s.topOnly { return (y, CGVector(dx: 0, dy: 1)) }
            let cx = x < w / 2 ? r : w - r, cy = y < h / 2 ? r : h - r
            let dx = x < w / 2 ? cx - x : x - cx, dy = y < h / 2 ? cy - y : y - cy
            let sx: CGFloat = x < w / 2 ? 1 : -1, sy: CGFloat = y < h / 2 ? 1 : -1
            if dx > 0, dy > 0 {
                let l = hypot(dx, dy)
                return (r - l, CGVector(dx: sx * dx / l, dy: sy * dy / l))
            }
            let ex = min(x, w - x), ey = min(y, h - y)
            return ex < ey ? (ex, CGVector(dx: sx, dy: 0)) : (ey, CGVector(dx: 0, dy: sy))
        }
        var vertices: [Vertex] = [], faces: [Face] = []
        for y in ys {
            for x in xs {
                let (d, n) = inward(x, y), k = min(1, max(0, 1 - d / depth))
                let shift = s.bend * (1 - sqrt(1 - k * k))
                vertices.append(Vertex(fromX: min(1, max(0, (x + n.dx * shift) / w)), fromY: min(1, max(0, (y + n.dy * shift) / h)), toX: x / w, toY: y / h, toZ: 0))
            }
        }
        let cols = xs.count
        for row in 0..<(ys.count - 1) {
            for col in 0..<(cols - 1) {
                let i = UInt32(row * cols + col), c = UInt32(cols)
                faces.append(Face(a: i, b: i + 1, c: i + 1 + c, d: i + c))
            }
        }
        typealias Make = @convention(c) (AnyClass, Selector, UInt, UnsafeRawPointer, UInt, UnsafeRawPointer, NSString) -> Unmanaged<NSObject>?
        let make = unsafeBitCast(method_getImplementation(method), to: Make.self)
        return make(cls, sel, UInt(vertices.count), vertices, UInt(faces.count), faces, "none")?.takeUnretainedValue()
    }
}

/// Glasfläche der Taskleiste: klar und gleichmäßig getönt, ohne Verläufe. Nach Glas sieht sie durch die Brechung am Rand aus.
struct GlassBar: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        ZStack {
            if GlassBackdrop.available { GlassBackdrop(blur: 1.2, depth: 20, bend: 34, calm: dark ? 0.5 : 0) } else { VisualEffect(material: .hudWindow) }
            dark ? Color.black.opacity(0.32) : Color.white.opacity(0.30)
        }
    }
}

/// Glasfläche für Startmenü, Flyouts, Vorschau und Fensterwechsler: stärker mattiert, damit Text lesbar bleibt
struct GlassPanel: View {
    var radius: CGFloat
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        ZStack {
            if GlassBackdrop.available { GlassBackdrop(blur: 6, radius: radius, depth: 26, bend: 48, calm: dark ? 0.4 : 0) } else { VisualEffect(material: .hudWindow) }
            dark ? Color.black.opacity(0.42) : Color.white.opacity(0.46)
            // Nur eine feine, gleichmäßige Kante, damit sich die Fläche vom Hintergrund abhebt
            RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.white.opacity(dark ? 0.16 : 0.45), lineWidth: 0.5)
        }
    }
}

/// Glastropfen hinter Knöpfen (Hover, aktiv) und dem Suchfeld
struct GlassChip: View {
    var radius: CGFloat
    var strength = 1.0
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark, shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape.fill(LinearGradient(colors: [.white.opacity((dark ? 0.20 : 0.60) * strength), .white.opacity((dark ? 0.08 : 0.32) * strength)], startPoint: .top, endPoint: .bottom))
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity((dark ? 0.55 : 0.95) * strength), .white.opacity(0.08), .white.opacity((dark ? 0.28 : 0.60) * strength)],
                                                       startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
    }
}
