import AppKit
import SwiftUI
import CoreImage

/// „Mica“ wie in Windows 11: Der Hintergrund der Taskleiste ist ein stark weichgezeichneter Ausschnitt
/// des Schreibtischhintergrunds – Fenster dahinter scheinen dadurch nicht durch.
final class Wallpaper: ObservableObject {
    static let shared = Wallpaper()
    @Published private(set) var strip: NSImage?
    /// Ganzer weichgezeichneter Hintergrund (verkleinert) – für das Startmenü
    @Published private(set) var blurred: CGImage?
    private var screenSize: CGSize = .zero

    private var lastKey = ""
    private let queue = DispatchQueue(label: "wallpaper", qos: .utility)
    private var timer: Timer?

    private init() {
        refresh()
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.refresh() }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.refresh(force: true) }
        NotificationCenter.default.addObserver(forName: .taskbarSizeChanged, object: nil, queue: .main) { [weak self] _ in self?.refresh(force: true) }
        // Hintergrundwechsel kündigt macOS nicht zuverlässig an – daher regelmäßig prüfen (sehr günstig)
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func refresh(force: Bool = false) {
        guard let screen = NSScreen.screens.first,
              let url = NSWorkspace.shared.desktopImageURL(for: screen) else { strip = nil; return }
        let mod = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
        let key = "\(url.path)|\(mod)|\(screen.frame.size)|\(taskbarHeight)"
        guard force || key != lastKey else { return }
        lastKey = key
        let size = screen.frame.size
        let barHeight = taskbarHeight
        queue.async {
            let r = Self.render(url: url, screenSize: size, barHeight: barHeight)
            DispatchQueue.main.async { self.strip = r?.strip; self.blurred = r?.full; self.screenSize = size }
        }
    }

    private static func render(url: URL, screenSize: CGSize, barHeight: CGFloat) -> (strip: NSImage, full: CGImage)? {
        guard var ci = CIImage(contentsOf: url) else { return nil }
        // Auf Bildschirmgröße (verkleinert) „füllend“ skalieren, wie macOS den Hintergrund darstellt
        let k: CGFloat = 0.25
        let target = CGSize(width: screenSize.width * k, height: screenSize.height * k)
        let scale = max(target.width / ci.extent.width, target.height / ci.extent.height)
        ci = ci.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let ox = (ci.extent.width - target.width) / 2 + ci.extent.minX
        let oy = (ci.extent.height - target.height) / 2 + ci.extent.minY
        ci = ci.transformed(by: CGAffineTransform(translationX: -ox, y: -oy))
        let full = CGRect(origin: .zero, size: target)

        // Kräftig weichzeichnen und etwas Farbe herausnehmen (Mica wirkt gedämpft)
        let blurred = ci.clampedToExtent()
            .applyingGaussianBlur(sigma: 18)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.15, kCIInputBrightnessKey: 0.0])
            .cropped(to: full)

        // Nur der untere Streifen, wo die Taskleiste liegt (CoreImage: Ursprung unten links)
        let stripRect = CGRect(x: 0, y: 0, width: target.width, height: max(2, barHeight * k))
        let ctx = CIContext(options: [.useSoftwareRenderer: false])
        guard let cg = ctx.createCGImage(blurred.cropped(to: stripRect), from: stripRect),
              let fullCG = ctx.createCGImage(blurred, from: full) else { return nil }
        return (NSImage(cgImage: cg, size: NSSize(width: screenSize.width, height: barHeight)), fullCG)
    }

    /// Scharfer Ausschnitt des echten Hintergrundbilds („Bildschirm füllen“) in Pixelauflösung.
    /// Lädt abseits des Hauptthreads: Fragt macOS erst nach einer Erlaubnis für das Bild, stünde sonst die ganze
    /// Taskleiste still, bis die Frage beantwortet ist.
    func sharpImage(for rect: NSRect, screen: NSScreen, then done: @escaping (NSImage?) -> Void) {
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return done(nil) }
        let frame = screen.frame, scale = screen.backingScaleFactor
        sharpQueue.async {
            let img = self.sharpImage(url, rect, frame, scale)
            DispatchQueue.main.async { done(img) }
        }
    }

    private let sharpQueue = DispatchQueue(label: "wallpaper.sharp", qos: .userInitiated)
    /// Nur auf `sharpQueue` benutzen
    private var sharpCache: (key: String, image: CIImage)?
    private func sharpImage(_ url: URL, _ rect: NSRect, _ frame: NSRect, _ scale: CGFloat) -> NSImage? {
        let px = CGSize(width: frame.width * scale, height: frame.height * scale)
        let key = "\(url.path)|\(px)"
        var ci: CIImage
        if let c = sharpCache, c.key == key { ci = c.image } else {
            guard var img = CIImage(contentsOf: url) else { return nil }
            let s = max(px.width / img.extent.width, px.height / img.extent.height)
            img = img.transformed(by: CGAffineTransform(scaleX: s, y: s))
            img = img.transformed(by: CGAffineTransform(translationX: -(img.extent.width - px.width) / 2 - img.extent.minX,
                                                         y: -(img.extent.height - px.height) / 2 - img.extent.minY))
            ci = img
            sharpCache = (key, img)
        }
        let r = CGRect(x: (rect.minX - frame.minX) * scale, y: (rect.minY - frame.minY) * scale,
                       width: rect.width * scale, height: rect.height * scale).integral
        guard let cg = CIContext().createCGImage(ci, from: r) else { return nil }
        return NSImage(cgImage: cg, size: rect.size)
    }

    /// Ausschnitt des weichgezeichneten Hintergrunds für einen Bildschirmbereich (Cocoa-Koordinaten).
    func image(for rect: NSRect) -> NSImage? {
        guard let full = blurred, screenSize.width > 0 else { return nil }
        let k = CGFloat(full.width) / screenSize.width
        let r = CGRect(x: rect.minX * k, y: (screenSize.height - rect.maxY) * k,
                       width: rect.width * k, height: rect.height * k).integral
        guard let cg = full.cropping(to: r) else { return nil }
        return NSImage(cgImage: cg, size: rect.size)
    }
}

/// Hintergrund der Taskleiste: Mica (Hintergrundbild) mit Farbschleier, sonst klassische Transparenz.
struct TaskbarBackground: View {
    var allowMica = true
    @ObservedObject private var wallpaper = Wallpaper.shared
    @ObservedObject private var settings = Settings.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if allowMica, settings.micaBackground, let strip = wallpaper.strip {
            ZStack {
                Image(nsImage: strip).resizable().interpolation(.high)
                // Farbschleier wie bei Windows 11 (hell/dunkel folgt macOS)
                (scheme == .dark ? Color(white: 0.11).opacity(0.72) : Color(white: 0.95).opacity(0.70))
            }
        } else {
            VisualEffect(material: .hudWindow)
        }
    }
}

/// Hintergrund des Startmenüs: gleiche Optik wie die Taskleiste (Mica bzw. Glas + Farbe), aber deckender.
struct StartMenuBackground: View {
    let frame: NSRect
    @ObservedObject private var wallpaper = Wallpaper.shared
    @ObservedObject private var settings = Settings.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        if settings.liquid {
            GlassPanel(radius: 12)
        } else if settings.micaBackground, let img = wallpaper.image(for: frame) {
            ZStack {
                Image(nsImage: img).resizable().interpolation(.high)
                (dark ? Color(white: 0.12).opacity(0.80) : Color(white: 0.95).opacity(0.78))
            }
        } else {
            ZStack {
                VisualEffect(material: .hudWindow)
                (dark ? Color(white: 0.10).opacity(0.62) : Color(white: 0.97).opacity(0.62))
            }
        }
    }
}
