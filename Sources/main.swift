import AppKit
import SwiftUI
import Combine
import ServiceManagement

final class TaskbarPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// Erlaubt einer Hintergrund-App, den Mauszeiger zu setzen (so macht es auch das Dock).
@_silgen_name("_CGSDefaultConnection") private func _CGSDefaultConnection() -> Int32
@_silgen_name("CGSSetConnectionProperty")
private func CGSSetConnectionProperty(_ cid: Int32, _ target: Int32, _ key: CFString, _ value: CFTypeRef) -> Int32

enum CursorFix {
    static func enable() {
        let cid = _CGSDefaultConnection()
        _ = CGSSetConnectionProperty(cid, cid, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }
}

/// Hosting-View, die beim Betreten immer den normalen Pfeil zeigt –
/// sonst bleibt z. B. der Doppelpfeil vom Fensterrand hängen.
final class ArrowHostingView<Content: View>: NSHostingView<Content> {
    private var area: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let a = NSTrackingArea(rect: bounds,
                               options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(a)
        area = a
    }
    override func mouseEntered(with event: NSEvent) { super.mouseEntered(with: event); arrow(event) }
    override func mouseMoved(with event: NSEvent) { super.mouseMoved(with: event); arrow(event) }
    override func cursorUpdate(with event: NSEvent) { arrow(event) }
    /// Bei „Horizont“ ist das Fenster höher als die Leiste: darüber gehört der Zeiger dem Fenster darunter
    private func arrow(_ e: NSEvent) {
        if Settings.shared.taskbarStyle == .horizon, e.locationInWindow.y > taskbarHeight { return }
        NSCursor.arrow.set()
    }
}

/// Eine Taskleiste auf einem Bildschirm – mit eigenem automatischem Ausblenden und eigener Vollbild-Erkennung.
final class TaskbarBar {
    let displayID: CGDirectDisplayID
    let isMain: Bool
    let panel: TaskbarPanel
    private var hidden = false
    private var hideAt: Date?
    private var situation = Situation.normal
    private var situationTick = 0

    private enum Situation { case normal, fullscreen, tiled }

    init(displayID: CGDirectDisplayID, isMain: Bool) {
        self.displayID = displayID
        self.isMain = isMain
        panel = TaskbarPanel(contentRect: .zero,
                             styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                             backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)))
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.acceptsMouseMovedEvents = true
        panel.contentView = ArrowHostingView(rootView: TaskbarView().environment(\.taskbarDisplay, isMain ? nil : displayID))
        position()
        panel.orderFrontRegardless()
    }

    var screen: NSScreen? { NSScreen.screens.first { $0.displayID == displayID } }

    func close() { panel.orderOut(nil) }

    func position() {
        if !effectiveAutoHide { hidden = false }
        panel.setFrame(hidden ? hiddenFrame() : shownFrame(), display: true)
        panel.alphaValue = hidden ? 0 : 1
    }

    private func shownFrame() -> NSRect {
        let f = screen?.frame ?? .zero
        return NSRect(x: f.minX, y: f.minY, width: f.width, height: taskbarHeight + barOverlap + barHeadroom)
    }

    /// Ausgeblendet bleibt (wie bei Windows) eine 2 px dünne Kante sichtbar – bei Vollbild gar nichts.
    private func hiddenFrame() -> NSRect {
        shownFrame().offsetBy(dx: 0, dy: -(situation == .fullscreen ? taskbarHeight : taskbarHeight - 2))
    }

    private var effectiveAutoHide: Bool { Settings.shared.autoHide || situation != .normal }

    /// Vollbild bzw. ein Fenster, das bis an den unteren Rand dieses Bildschirms reicht
    private func updateSituation() {
        let s = Settings.shared
        guard s.hideInFullscreen || s.hideWhenTiled, let screen else { situation = .normal; return }
        let F = screen.cgFrame
        let me = ProcessInfo.processInfo.processIdentifier
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        var wins: [CGRect] = []
        for w in list {
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != me,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
            let r = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
            // Nur sichtbare Fenster, deren Mitte auf diesem Bildschirm liegt (geparkte Fenster fallen heraus)
            guard r.width > 200, r.height > 200, r.minY < F.maxY - 60, F.contains(CGPoint(x: r.midX, y: r.midY)) else { continue }
            wins.append(r)
        }
        guard let top = wins.first else { situation = .normal; return }
        // Echtes macOS-Vollbild (nicht bloß ein maximiertes Fenster): AXFullScreen des aktiven Fensters
        if s.hideInFullscreen, abs(top.width - F.width) < 1, abs(top.height - F.height) < 1,
           let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != me {
            let appEl = AXUIElementCreateApplication(front.processIdentifier)
            AXUIElementSetMessagingTimeout(appEl, 0.1)
            if let w = appEl.attr(kAXFocusedWindowAttribute), (w as! AXUIElement).attr("AXFullScreen") as? Bool == true {
                situation = .fullscreen; return
            }
        }
        // Ein Fenster ist angeheftet oder maximiert und reicht bis zum unteren Rand
        if s.hideWhenTiled, wins.contains(where: { $0.maxY >= F.maxY - 2 }) {
            situation = .tiled; return
        }
        situation = .normal
    }

    /// Taskleiste muss sichtbar bleiben, solange etwas von ihr offen ist.
    private var mustStayVisible: Bool {
        StartMenuController.shared.isOpen || PreviewController.shared.isVisible || PreviewController.shared.menuOpen
            || TaskbarDrag.shared.id != nil || FlyoutController.shared.isOpen
            || NSApp.windows.contains { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }
    }

    func tick() {
        situationTick += 1
        if situationTick % 4 == 0 {
            let before = situation
            updateSituation()
            if before != situation, hidden { panel.setFrame(hiddenFrame(), display: false); panel.alphaValue = 0 }
            if before != situation, situation == .normal, !hidden { hideAt = nil }
        }
        guard effectiveAutoHide, let screen else {
            if hidden { slide(show: true) }
            return
        }
        let m = NSEvent.mouseLocation, f = screen.frame
        let inX = m.x >= f.minX && m.x <= f.maxX
        let inY = m.y >= f.minY - 1
        if hidden {
            if (inX && inY && m.y <= f.minY + (situation == .fullscreen ? 1 : 2)) || mustStayVisible { slide(show: true) }
            return
        }
        if (inX && inY && m.y <= f.minY + taskbarHeight + 4) || mustStayVisible {
            hideAt = nil
            return
        }
        if let t = hideAt {
            if Date() >= t { hideAt = nil; slide(show: false) }
        } else {
            hideAt = Date().addingTimeInterval(situation == .normal ? 0.5 : 0.15)
        }
    }

    private func slide(show: Bool) {
        hidden = !show
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: show ? .easeOut : .easeIn)
            panel.animator().setFrame(show ? shownFrame() : hiddenFrame(), display: true)
            // Ausgeblendet ganz unsichtbar – kein Streifen am Rand, auch nicht auf einem Bildschirm darunter
            panel.animator().alphaValue = show ? 1 : 0
        }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
    /// Rahmen in globalen Bildschirmkoordinaten mit Ursprung oben links (wie CGWindowList / Bedienungshilfen)
    var cgFrame: CGRect {
        let H = NSScreen.screens.first?.frame.maxY ?? 0
        return CGRect(x: frame.minX, y: H - frame.maxY, width: frame.width, height: frame.height)
    }
}

private struct TaskbarDisplayKey: EnvironmentKey { static let defaultValue: CGDirectDisplayID? = nil }
extension EnvironmentValues {
    /// nil = Haupt-Taskleiste, sonst die Taskleiste auf diesem Zweitbildschirm
    var taskbarDisplay: CGDirectDisplayID? {
        get { self[TaskbarDisplayKey.self] }
        set { self[TaskbarDisplayKey.self] = newValue }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var bars: [TaskbarBar] = []
    private var autoHideTimer: Timer?

    func applicationDidFinishLaunching(_ note: Notification) {
        Welcome.prepare()
        _ = TaskbarModel.shared
        let settings = Settings.shared

        CursorFix.enable()
        rebuildBars()

        NotificationCenter.default.addObserver(self, selector: #selector(rebuildBars),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(positionAll),
                                               name: .taskbarSizeChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(rebuildBars),
                                               name: .taskbarScreensChanged, object: nil)

        Settings.applyTheme(settings.enabled ? settings.taskbarTheme : .auto)
        MasterSwitch.updateItem()
        if settings.enabled, settings.hideDock { DockManager.apply(hidden: true) }
        if settings.enabled, settings.hideMenuBar, !Welcome.active { MenuBarManager.apply(hidden: true) }
        WindowGuard.shared.start(prompt: false)

        MaximizeManager.shared.start()
        OutsideClick.start()
        SystemLook.shared.start()
        FolderIcons.shared.start()
        FinderSidebar.apply()
        DeepBlack.shared.start()
        WindowRim.shared.start()
        WindowFloor.shared.start()
        AltTab.shared.start()
        autoHideTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            self?.bars.forEach { $0.tick() }
        }

        if Welcome.active { Welcome.shared.show() }
    }

    /// Eine Taskleiste pro Bildschirm (bzw. nur auf dem Hauptbildschirm)
    @objc private func rebuildBars() {
        let screens = !Settings.shared.enabled ? [] : Settings.shared.taskbarOnAllScreens ? NSScreen.screens : Array(NSScreen.screens.prefix(1))
        let mainID = NSScreen.screens.first?.displayID
        let wanted = screens.map { ($0.displayID, $0.displayID == mainID) }
        // Vorhandene behalten, wenn Bildschirm und Rolle gleich sind
        var keep: [TaskbarBar] = []
        for bar in bars {
            if wanted.contains(where: { $0.0 == bar.displayID && $0.1 == bar.isMain }) { keep.append(bar) } else { bar.close() }
        }
        for (id, isMain) in wanted where !keep.contains(where: { $0.displayID == id }) {
            keep.append(TaskbarBar(displayID: id, isMain: isMain))
        }
        bars = keep
        positionAll()
        WindowScreens.shared.refresh()
    }

    @objc private func positionAll() { bars.forEach { $0.position() } }

    func applicationWillTerminate(_ note: Notification) {
        MinimizeManager.shared.restoreAllPositions()
        if Settings.shared.enabled, Settings.shared.restoreDockOnQuit {
            if Settings.shared.hideDock { DockManager.apply(hidden: false) }
            if Settings.shared.hideMenuBar { MenuBarManager.apply(hidden: false) }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        SettingsWindow.show()
        return true
    }
}

applyReadingDirection()
Originals.registerFonts()
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
