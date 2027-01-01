import AppKit
import SwiftUI
import ScreenCaptureKit
import ApplicationServices

struct WindowThumb: Identifiable {
    let id: String
    let title: String
    let frame: CGRect          // AX-/CG-Koordinaten (oben links)
    let minimized: Bool
    let element: AXUIElement?
    var image: NSImage?
}

/// Fenstervorschau wie in Windows: beim Schweben über einem App-Symbol erscheinen Miniaturen der Fenster.
final class PreviewController: ObservableObject {
    static let shared = PreviewController()

    @Published var entry: TaskbarEntry?
    @Published var thumbs: [WindowThumb] = []
    @Published var canCapture = CGPreflightScreenCaptureAccess()

    private var panel: NSPanel?
    private var showWork: DispatchWorkItem?
    private var hideWork: DispatchWorkItem?
    private var anchorX: CGFloat = 0
    private var overPreview = false
    private var loadToken = 0
    private var askedPermission = UserDefaults.standard.bool(forKey: "askedScreenCapture")
    /// Solange ein Menü (z. B. Rechtsklick-Menü) offen ist, keine Vorschau zeigen
    private(set) var menuOpen = false

    init() {
        // Rechtsklick in der Taskleiste: Vorschau sofort weg, damit das Kontextmenü frei ist
        NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown]) { [weak self] e in
            self?.hideNow()
            return e
        }
        let nc = NotificationCenter.default
        nc.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            self?.menuOpen = true
            self?.hideNow()
        }
        nc.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            self?.menuOpen = false
        }
    }

    static let thumbWidth: CGFloat = 220
    static let thumbHeight: CGFloat = 140

    var isVisible: Bool { panel?.isVisible == true && panel!.alphaValue > 0 }

    // MARK: Hover-Logik

    private var anchorScreen: NSScreen? { NSScreen.screens.first { anchorDisplay != nil && $0.displayID == anchorDisplay } ?? NSScreen.screens.first }
    private var anchorDisplay: CGDirectDisplayID?

    func hoverIcon(_ entry: TaskbarEntry, midX: CGFloat, display: CGDirectDisplayID? = nil) {
        guard !menuOpen else { return }
        hideWork?.cancel()
        showWork?.cancel()
        anchorDisplay = display
        anchorX = (anchorScreen?.frame.minX ?? 0) + midX
        if isVisible {
            // Bereits sichtbar: direkt zur nächsten App wechseln
            show(entry)
            return
        }
        let work = DispatchWorkItem { [weak self] in self?.show(entry) }
        showWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func leaveIcon() {
        showWork?.cancel()
        scheduleHide()
    }

    func setOverPreview(_ over: Bool) {
        overPreview = over
        if over { hideWork?.cancel() } else { scheduleHide() }
    }

    private func scheduleHide() {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.overPreview else { return }
            self.hideNow()
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    func hideNow() {
        showWork?.cancel()
        hideWork?.cancel()
        overPreview = false
        guard let panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            if self?.panel?.alphaValue == 0 { panel.orderOut(nil) }
        })
        entry = nil
    }

    // MARK: Anzeigen

    private func show(_ entry: TaskbarEntry) {
        guard let app = entry.app, !menuOpen else { return }
        self.entry = entry
        loadToken += 1
        let token = loadToken

        if !CGPreflightScreenCaptureAccess() && !askedPermission && !Welcome.active {
            askedPermission = true
            UserDefaults.standard.set(true, forKey: "askedScreenCapture")
            CGRequestScreenCaptureAccess()
        }
        canCapture = CGPreflightScreenCaptureAccess()

        thumbs = axWindows(of: app)
        layoutPanel(animated: !isVisible)

        guard canCapture else { return }
        Task { [weak self] in
            await self?.capture(pid: app.processIdentifier, token: token)
        }
    }

    private func axWindows(of app: NSRunningApplication) -> [WindowThumb] {
        let el = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(el, 0.3)
        guard let ws = el.attr(kAXWindowsAttribute) as? [AXUIElement] else { return [] }
        var result: [WindowThumb] = []
        for (i, w) in ws.enumerated() {
            if let sub = w.string(kAXSubroleAttribute), sub != (kAXStandardWindowSubrole as String) { continue }
            var pos = CGPoint.zero, size = CGSize.zero
            if let v = w.attr(kAXPositionAttribute) { AXValueGetValue(v as! AXValue, .cgPoint, &pos) }
            if let v = w.attr(kAXSizeAttribute) { AXValueGetValue(v as! AXValue, .cgSize, &size) }
            let title = w.string(kAXTitleAttribute) ?? ""
            let minimized = ((w.attr(kAXMinimizedAttribute) as? Bool) ?? false) || MinimizeManager.shared.isParked(w)
            result.append(WindowThumb(id: "\(i)-\(title)", title: title.isEmpty ? (app.localizedName ?? "") : title,
                                      frame: CGRect(origin: pos, size: size), minimized: minimized, element: w))
        }
        return Array(result.prefix(6))
    }

    @MainActor
    private func capture(pid: pid_t, token: Int) async {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false) else { return }
        let windows = content.windows.filter {
            $0.owningApplication?.processID == pid && $0.windowLayer == 0 && $0.frame.width > 80 && $0.frame.height > 60
        }
        let scale = NSScreen.main?.backingScaleFactor ?? 2

        // Gibt es keine AX-Fenster (z. B. andere Spaces), Liste aus ScreenCaptureKit aufbauen
        if thumbs.isEmpty {
            thumbs = windows.filter { $0.isOnScreen }.prefix(6).map {
                WindowThumb(id: "sc-\($0.windowID)", title: $0.title ?? "", frame: $0.frame, minimized: false, element: nil)
            }
            layoutPanel(animated: false)
        }

        for (idx, thumb) in thumbs.enumerated() {
            guard token == loadToken else { return }
            let match = windows.first {
                abs($0.frame.minX - thumb.frame.minX) < 3 && abs($0.frame.minY - thumb.frame.minY) < 3 &&
                abs($0.frame.width - thumb.frame.width) < 3
            } ?? windows.first { ($0.title ?? "") == thumb.title && !thumb.title.isEmpty }
            guard let w = match else { continue }

            let cfg = SCStreamConfiguration()
            let fit = min(Self.thumbWidth / w.frame.width, Self.thumbHeight / w.frame.height)
            cfg.width = max(1, Int(w.frame.width * fit * scale))
            cfg.height = max(1, Int(w.frame.height * fit * scale))
            cfg.showsCursor = false
            cfg.ignoreShadowsSingleWindow = true
            let filter = SCContentFilter(desktopIndependentWindow: w)
            guard let cg = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg) else { continue }
            guard token == loadToken, idx < thumbs.count else { return }
            thumbs[idx].image = NSImage(cgImage: cg, size: NSSize(width: CGFloat(cfg.width) / scale, height: CGFloat(cfg.height) / scale))
        }
    }

    private func layoutPanel(animated: Bool) {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        // SwiftUI erst die neuen Daten übernehmen lassen, dann messen
        DispatchQueue.main.async { [weak self] in self?.placePanel(panel, animated: animated) }
    }

    private func placePanel(_ panel: NSPanel, animated: Bool) {
        guard entry != nil, let screen = anchorScreen, let host = panel.contentView else { return }
        host.layoutSubtreeIfNeeded()
        var size = host.fittingSize
        if size.width < 10 || size.height < 10 {
            // Rückfall: Größe aus der Anzahl der Miniaturen berechnen
            let n = CGFloat(max(1, thumbs.count))
            size = thumbs.isEmpty ? NSSize(width: 300, height: 44)
                : NSSize(width: n * (Self.thumbWidth + 16) + (n - 1) * 6 + 16, height: Self.thumbHeight + 54)
        }
        var x = anchorX - size.width / 2
        x = min(max(x, screen.frame.minX + 8), screen.frame.maxX - size.width - 8)
        let frame = NSRect(x: x, y: screen.frame.minY + taskbarHeight + 8, width: size.width, height: size.height)

        if animated {
            panel.setFrame(frame.offsetBy(dx: 0, dy: -8), display: false)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.1, 0.9, 0.2, 1)
                panel.animator().setFrame(frame, display: true)
                panel.animator().alphaValue = 1
            }
        } else {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                panel.animator().setFrame(frame, display: true)
            }
        }
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        p.hidesOnDeactivate = false
        p.acceptsMouseMovedEvents = true
        p.contentView = ArrowHostingView(rootView: PreviewView())
        return p
    }

    // MARK: Aktionen

    func focus(_ thumb: WindowThumb) {
        guard let app = entry?.app else { return }
        WindowRim.shared.expect(app.processIdentifier)
        if let w = thumb.element {
            if MinimizeManager.shared.isParked(w) {
                MinimizeManager.shared.restore(w)
            } else if thumb.minimized {
                AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            }
            AXUIElementPerformAction(w, kAXRaiseAction as CFString)
        }
        if app.isHidden { app.unhide() }
        app.activate()
        hideNow()
    }

    func close(_ thumb: WindowThumb) {
        guard let w = thumb.element, let btn = w.attr(kAXCloseButtonAttribute) else { return }
        (btn as! AXUIElement).press()
        thumbs.removeAll { $0.id == thumb.id }
        if thumbs.isEmpty { hideNow() } else { layoutPanel(animated: false) }
    }
}

// MARK: - Ansicht

struct PreviewView: View {
    @ObservedObject private var c = PreviewController.shared
    private var radius: CGFloat { Settings.shared.taskbarStyle == .horizon ? 20 : 10 }

    var body: some View {
        ZStack {
            if Settings.shared.glassy { GlassPanel(radius: radius) } else {
                VisualEffect(material: .hudWindow)
                Color.primary.opacity(0.02)
            }
            content.padding(8)
        }
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.primary.opacity(Settings.shared.glassy ? 0 : 0.14), lineWidth: 0.5))
        .fixedSize()
        .onHover { c.setOverPreview($0) }
    }

    @ViewBuilder
    private var content: some View {
        if c.thumbs.isEmpty {
            HStack(spacing: 8) {
                if let url = c.entry?.url {
                    Image(nsImage: IconCache.shared.icon(for: url)).resizable().frame(width: 20, height: 20)
                }
                Text(c.entry?.name ?? "").font(.system(size: 12, weight: .medium))
                Text(L("· keine offenen Fenster")).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 6).padding(.vertical, 4)
        } else {
            HStack(spacing: 6) {
                ForEach(c.thumbs) { t in ThumbCard(thumb: t, icon: c.entry?.url, canCapture: c.canCapture) }
            }
        }
    }
}

struct ThumbCard: View {
    let thumb: WindowThumb
    let icon: URL?
    let canCapture: Bool
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let icon { Image(nsImage: IconCache.shared.icon(for: icon)).resizable().frame(width: 16, height: 16) }
                Text(thumb.title).font(.system(size: 11)).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                Button { PreviewController.shared.close(thumb) } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                        .frame(width: 20, height: 20)
                        .background(RoundedRectangle(cornerRadius: 4).fill(hover ? Color.red.opacity(0.85) : .clear))
                        .foregroundStyle(hover ? Color.white : Color.primary)
                }
                .buttonStyle(.plain)
                .opacity(hover && thumb.element != nil ? 1 : 0)
                .help(L("Fenster schließen"))
            }
            .frame(width: PreviewController.thumbWidth)

            ZStack {
                if let img = thumb.image {
                    Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .shadow(color: .black.opacity(0.2), radius: 3, y: 1)
                } else {
                    RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.06))
                    VStack(spacing: 6) {
                        if let icon { Image(nsImage: IconCache.shared.icon(for: icon)).resizable().frame(width: 36, height: 36) }
                        if thumb.minimized {
                            Text(L("Minimiert")).font(.caption2).foregroundStyle(.secondary)
                        } else if !canCapture {
                            Text(L("Vorschau: Bildschirmaufnahme erlauben")).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .frame(width: PreviewController.thumbWidth, height: PreviewController.thumbHeight)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: Settings.shared.taskbarStyle == .horizon ? 13 : 7, style: .continuous).fill(Color.primary.opacity(hover ? 0.09 : 0)))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { PreviewController.shared.focus(thumb) }
        .animation(.easeOut(duration: 0.12), value: hover)
    }
}
