import AppKit
import SwiftUI
import CoreImage

/// „Mica“ wie in Windows 11: Der Hintergrund der Taskleiste ist ein stark weichgezeichneter Ausschnitt
/// des Schreibtischhintergrunds – Fenster dahinter scheinen dadurch nicht durch.
final class Wallpaper: ObservableObject {
    static let shared = Wallpaper()
    @Published private(set) var strip: NSImage?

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
            let img = Self.render(url: url, screenSize: size, barHeight: barHeight)
            DispatchQueue.main.async { self.strip = img }
        }
    }

    private static func render(url: URL, screenSize: CGSize, barHeight: CGFloat) -> NSImage? {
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
        guard let cg = ctx.createCGImage(blurred.cropped(to: stripRect), from: stripRect) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: screenSize.width, height: barHeight))
    }
}

/// Hintergrund der Taskleiste: Mica (Hintergrundbild) mit Farbschleier, sonst klassische Transparenz.
struct TaskbarBackground: View {
    @ObservedObject private var wallpaper = Wallpaper.shared
    @ObservedObject private var settings = Settings.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if settings.micaBackground, let strip = wallpaper.strip {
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
