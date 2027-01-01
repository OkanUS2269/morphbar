import AppKit
import ApplicationServices
import ScreenCaptureKit
import SwiftUI

@_silgen_name("_AXUIElementGetWindow") private func axWindowID(_ el: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

struct SwitchItem: Identifiable {
    let id: CGWindowID
    let pid: pid_t
    var title: String
    let appName: String
    let icon: NSImage
    let size: CGSize
    var minimized = false
    var element: AXUIElement?
    var image: NSImage?
}

/// Fensterwechsler wie in Windows: ⌥ halten, mit Tab weiterschalten, beim Loslassen erscheint das Fenster.
final class AltTab: ObservableObject {
    static let shared = AltTab()

    @Published var items: [SwitchItem] = []
    @Published var index = 0

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var panel: NSPanel?
    private var watch: Timer?

    /// Wechsler läuft (Taste gehalten); `ready` erst, wenn die Fensterliste da ist
    private(set) var active = false
    private var ready = false
    private var releaseEarly = false
    private var steps = 0
    private var modifier: CGEventFlags = .maskAlternate
    private var session = 0
    private var openedAt = Date()
    private var cache: [CGWindowID: NSImage] = [:]
    private(set) var area = CGSize(width: 1440, height: 900)
    private var myPID: pid_t { ProcessInfo.processInfo.processIdentifier }

    // MARK: Tasten

    func restart() { stop(); start() }

    func start() {
        guard Settings.shared.enabled, Settings.shared.altTab, tap == nil else { return }
        guard AXIsProcessTrusted() else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.start() }
            return
        }
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, _ in AltTab.shared.handle(type, event) }
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: CGEventMask(mask), callback: callback, userInfo: nil) else { return }
        tap = t
        source = CFMachPortCreateRunLoopSource(nil, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
    }

    func stop() {
        cancel()
        if let t = tap { CGEvent.tapEnable(tap: t, enable: false) }
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        tap = nil; source = nil
    }

    private func handle(_ type: CGEventType, _ e: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(e)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let t = tap { CGEvent.tapEnable(tap: t, enable: true) }
            return pass
        }
        if type == .flagsChanged {
            if active, !e.flags.contains(modifier) { DispatchQueue.main.async { self.released() } }
            return pass
        }
        let key = e.getIntegerValueField(.keyboardEventKeycode), f = e.flags
        if !active {
            guard key == 48, !f.contains(.maskControl) else { return pass }
            let alt = f.contains(.maskAlternate), cmd = f.contains(.maskCommand)
            guard alt != cmd, alt || Settings.shared.altTabCommand else { return pass }
            modifier = alt ? .maskAlternate : .maskCommand
            active = true
            steps = f.contains(.maskShift) ? -1 : 1
            DispatchQueue.main.async { self.open() }
            return nil
        }
        // Solange der Wechsler offen ist, gehören alle Tasten ihm
        DispatchQueue.main.async {
            switch key {
            case 48: self.move(f.contains(.maskShift) ? -1 : 1)
            case 124: self.move(1)
            case 123: self.move(-1)
            case 125: self.moveRow(1)
            case 126: self.moveRow(-1)
            case 53: self.cancel()
            case 36, 76, 49: self.released()
            case 51, 117: self.closeSelected()
            default: break
            }
        }
        return nil
    }

    private func move(_ d: Int) {
        guard active else { return }
        if !ready { steps += d; return }
        guard !items.isEmpty else { return }
        index = ((index + d) % items.count + items.count) % items.count
    }

    private func moveRow(_ d: Int) {
        guard ready, !items.isEmpty else { return }
        if Settings.shared.taskbarStyle == .linux { move(d); return }
        let rows = SwitchLayout(items: items, style: Settings.shared.taskbarStyle, area: area).rows
        guard let r = rows.firstIndex(where: { $0.contains(index) }), let c = rows[r].firstIndex(of: index), rows.indices.contains(r + d) else { return }
        index = rows[r + d][min(c, rows[r + d].count - 1)]
    }

    // MARK: Öffnen

    private func open() {
        session += 1
        let mine = session
        ready = false; releaseEarly = false; openedAt = Date()
        items = []
        StartMenuController.shared.close(restoreFocus: false)
        FlyoutController.shared.close()
        PreviewController.shared.hideNow()
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        area = screen?.frame.size ?? area

        // Falls das Loslassen der Taste einmal nicht ankommt (z. B. Passwortfeld)
        watch?.invalidate()
        watch = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self, self.active, Date().timeIntervalSince(self.openedAt) > 0.15 else { return }
            if !CGEventSource.flagsState(.combinedSessionState).contains(self.modifier) { self.released() }
        }

        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.processIdentifier != myPID }
        let screens = NSScreen.screens.map(\.cgFrame)
        DispatchQueue.global(qos: .userInteractive).async {
            let found = Self.axWindows(apps)
            let list = Self.cgWindows()
            DispatchQueue.main.async {
                guard self.session == mine, self.active else { return }
                self.items = self.merge(found, list, apps, screens)
                guard !self.items.isEmpty else { self.cancel(); return }
                let n = self.items.count
                self.index = n == 1 ? 0 : ((self.steps % n) + n) % n
                self.ready = true
                if self.releaseEarly { self.commit(); return }
                self.show(on: screen)
                self.capture(mine)
            }
        }
    }

    private struct Found { let id: CGWindowID, title: String, size: CGSize, minimized: Bool, element: AXUIElement }
    private struct Listed { let id: CGWindowID, pid: pid_t, frame: CGRect, title: String, onScreen: Bool }

    /// Alle Apps gleichzeitig fragen, damit eine hängende App die anderen nicht aufhält
    private static func axWindows(_ apps: [NSRunningApplication]) -> [pid_t: [Found]] {
        var result: [pid_t: [Found]] = [:]
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: apps.count) { i in
            let pid = apps[i].processIdentifier
            let el = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(el, 0.2)
            guard let ws = el.attr(kAXWindowsAttribute) as? [AXUIElement] else { return }
            var out: [Found] = []
            for w in ws {
                let sub = w.string(kAXSubroleAttribute)
                guard sub == (kAXStandardWindowSubrole as String) || sub == (kAXDialogSubrole as String) else { continue }
                var id: CGWindowID = 0
                guard axWindowID(w, &id) == .success, id != 0 else { continue }
                var size = CGSize.zero
                if let v = w.attr(kAXSizeAttribute) { AXValueGetValue(v as! AXValue, .cgSize, &size) }
                guard size.width > 60, size.height > 40 else { continue }
                out.append(Found(id: id, title: w.string(kAXTitleAttribute) ?? "", size: size,
                                 minimized: (w.attr(kAXMinimizedAttribute) as? Bool) ?? false, element: w))
            }
            lock.lock(); result[pid] = out; lock.unlock()
        }
        return result
    }

    private static func cgWindows() -> [Listed] {
        let raw = (CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        // optionAll ist nicht nach Tiefe sortiert, daher die Reihenfolge der sichtbaren Fenster getrennt holen
        let order = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        func make(_ w: [String: Any], _ on: Bool) -> Listed? {
            guard (w[kCGWindowLayer as String] as? Int) == 0, let id = w[kCGWindowNumber as String] as? CGWindowID,
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t, let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { return nil }
            return Listed(id: id, pid: pid, frame: CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0),
                          title: w[kCGWindowName as String] as? String ?? "", onScreen: on)
        }
        let front = order.compactMap { make($0, true) }, ids = Set(front.map(\.id))
        return front + raw.compactMap { make($0, false) }.filter { !ids.contains($0.id) }
    }

    /// Reihenfolge wie in Windows: zuletzt benutzte Fenster zuerst (= Stapelreihenfolge), minimierte am Ende
    private func merge(_ ax: [pid_t: [Found]], _ list: [Listed], _ apps: [NSRunningApplication], _ screens: [CGRect]) -> [SwitchItem] {
        let byPID = Dictionary(apps.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
        var found: [CGWindowID: (pid_t, Found)] = [:]
        for (pid, ws) in ax { for w in ws { found[w.id] = (pid, w) } }
        var open: [SwitchItem] = [], away: [SwitchItem] = []
        func item(_ pid: pid_t, _ id: CGWindowID, _ title: String, _ size: CGSize, _ min: Bool, _ el: AXUIElement?) -> SwitchItem {
            let app = byPID[pid], name = app?.localizedName ?? ""
            let icon = app?.bundleURL.map { IconCache.shared.icon(for: $0) } ?? app?.icon ?? NSImage()
            return SwitchItem(id: id, pid: pid, title: title.isEmpty ? name : title, appName: name, icon: icon, size: size, minimized: min, element: el, image: cache[id])
        }
        for l in list {
            if l.pid == myPID {
                // Das eigene Einstellungsfenster
                if l.onScreen, let w = NSApp.windows.first(where: { $0.windowNumber == Int(l.id) }), w.styleMask.contains(.titled) {
                    open.append(SwitchItem(id: l.id, pid: myPID, title: w.title, appName: "Morphbar", icon: NSApp.applicationIconImage, size: w.frame.size, image: cache[l.id]))
                }
            } else if let (pid, f) = found.removeValue(forKey: l.id) {
                let parked = MinimizeManager.shared.isParked(f.element), hidden = byPID[pid]?.isHidden ?? false
                let gone = parked || f.minimized || hidden || !l.onScreen
                let it = item(pid, l.id, f.title, f.size, gone, f.element)
                if gone { away.append(it) } else { open.append(it) }
            } else if !l.onScreen, byPID[l.pid] != nil, !l.title.isEmpty, screens.contains(where: { abs($0.width - l.frame.width) < 1 && abs($0.height - l.frame.height) < 1 }) {
                // Vollbild-Fenster auf einem eigenen Schreibtisch
                open.append(item(l.pid, l.id, l.title, l.frame.size, false, nil))
            }
        }
        for (_, (pid, f)) in found { away.append(item(pid, f.id, f.title, f.size, true, f.element)) }
        cache = cache.filter { id, _ in (open + away).contains { $0.id == id } }
        return open + away
    }

    // MARK: Fenster

    private func show(on screen: NSScreen?) {
        guard let screen else { return }
        let p = panel ?? makePanel()
        panel = p
        place(p, screen)
        p.alphaValue = 1
        p.orderFrontRegardless()
    }

    private func place(_ p: NSPanel, _ screen: NSScreen) {
        let style = Settings.shared.taskbarStyle
        let size = SwitchLayout(items: items, style: style, area: area).size
        let f = screen.frame
        let frame = style == .linux
            ? NSRect(x: f.minX, y: f.minY + taskbarHeight, width: size.width, height: f.height - taskbarHeight)
            : NSRect(x: (f.midX - size.width / 2).rounded(), y: (f.midY - size.height / 2).rounded(), width: size.width, height: size.height)
        let host = NSHostingView(rootView: SwitchView().frame(width: frame.width, height: frame.height))
        host.sizingOptions = []
        host.wantsLayer = true
        host.layer?.cornerRadius = style == .horizon ? Horizon.panelRadius : (style == .win11 || style == .win7 ? 8 : 0)
        host.layer?.masksToBounds = true
        p.appearance = style == .xp || style == .win7 ? NSAppearance(named: .aqua) : (style == .win11 || style.followsMac ? nil : NSAppearance(named: .darkAqua))
        p.contentView = host
        p.setFrame(frame, display: true)
        p.invalidateShadow()
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        return p
    }

    private func capture(_ mine: Int) {
        guard Settings.shared.taskbarStyle != .xp, CGPreflightScreenCaptureAccess() else { return }
        let wanted = items.map { ($0.id, $0.size) }, scale = NSScreen.main?.backingScaleFactor ?? 2
        Task { @MainActor in
            guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false) else { return }
            let byID = Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { a, _ in a })
            await withTaskGroup(of: Void.self) { group in
                for (id, _) in wanted {
                    guard let w = byID[id], w.frame.width > 10 else { continue }
                    group.addTask { @MainActor in
                        let cfg = SCStreamConfiguration(), k = min(1, 420 / w.frame.width, 260 / w.frame.height)
                        cfg.width = max(1, Int(w.frame.width * k * scale)); cfg.height = max(1, Int(w.frame.height * k * scale))
                        cfg.showsCursor = false
                        cfg.ignoreShadowsSingleWindow = true
                        guard let cg = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: cfg) else { return }
                        let img = NSImage(cgImage: cg, size: NSSize(width: CGFloat(cfg.width) / scale, height: CGFloat(cfg.height) / scale))
                        self.cache[id] = img
                        guard self.session == mine, let i = self.items.firstIndex(where: { $0.id == id }) else { return }
                        self.items[i].image = img
                    }
                }
            }
        }
    }

    // MARK: Ende

    private func released() {
        guard active else { return }
        if ready { commit() } else { releaseEarly = true }
    }

    func pick(_ i: Int) {
        guard ready, items.indices.contains(i) else { return }
        index = i
        commit()
    }

    private func commit() {
        let chosen = items.indices.contains(index) ? items[index] : nil
        cancel()
        guard let it = chosen else { return }
        if it.pid == myPID {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first { $0.windowNumber == Int(it.id) }?.makeKeyAndOrderFront(nil)
            return
        }
        guard let app = NSRunningApplication(processIdentifier: it.pid) else { return }
        if app.isHidden { app.unhide() }
        WindowRim.shared.expect(it.pid, it.id)
        if let w = it.element {
            if MinimizeManager.shared.isParked(w) { MinimizeManager.shared.restore(w) }
            else if it.minimized { AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanFalse) }
            AXUIElementSetAttributeValue(w, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(w, kAXRaiseAction as CFString)
        }
        app.activate()
    }

    func cancel() {
        active = false; ready = false; releaseEarly = false
        session += 1
        watch?.invalidate(); watch = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
    }

    private func closeSelected() {
        guard ready, items.indices.contains(index), let w = items[index].element, let b = w.attr(kAXCloseButtonAttribute) else { return }
        (b as! AXUIElement).press()
        items.remove(at: index)
        guard !items.isEmpty else { cancel(); return }
        index = min(index, items.count - 1)
        if let p = panel, let s = p.screen { place(p, s) }
    }

    /// Nur für die Vorschau beim Entwickeln
    func preview(_ list: [SwitchItem], index i: Int, area a: CGSize) { items = list; index = i; area = a }
}

// MARK: - Anordnung

/// Berechnet Zeilen und Maße, damit Fenster und Ansicht dieselbe Größe benutzen
struct SwitchLayout {
    private(set) var rows: [[Int]] = []
    private(set) var size: CGSize = .zero
    /// Höhe der Vorschaubilder
    private(set) var thumb: CGFloat = 170
    private(set) var widths: [CGFloat] = []
    let style: TaskbarStyle

    static let xpCell: CGFloat = 43
    static let gap: CGFloat = 8
    static let pad: CGFloat = 9          // Rand innerhalb einer Karte
    static let header: CGFloat = 28
    static let side: CGFloat = 230       // Breite der KDE-Seitenleiste

    init(items: [SwitchItem], style: TaskbarStyle, area: CGSize) {
        self.style = style
        let n = items.count
        switch style {
        case .xp:
            let per = min(7, max(n, 5))
            rows = stride(from: 0, to: n, by: per).map { Array($0..<min($0 + per, n)) }
            size = CGSize(width: CGFloat(per) * Self.xpCell + 30, height: CGFloat(rows.count) * Self.xpCell + 64)
        case .linux:
            rows = (0..<n).map { [$0] }
            thumb = 118
            size = CGSize(width: Self.side, height: area.height)
        case .win7:
            let w: CGFloat = n > 14 ? 130 : 172
            thumb = w * 0.62
            let per = min(max(n, 2), max(2, min(7, Int((area.width * 0.8 - 40) / (w + 10)))))
            rows = stride(from: 0, to: n, by: per).map { Array($0..<min($0 + per, n)) }
            widths = Array(repeating: w, count: n)
            size = CGSize(width: CGFloat(per) * (w + 10) + 36, height: CGFloat(rows.count) * (thumb + 10) + 68)
        case .win11, .win10, .horizon:
            let maxW = area.width * 0.84 - 40
            for h in [190, 165, 140, 115, 95, 75] as [CGFloat] {
                thumb = h
                widths = items.map { min(max($0.size.width / max($0.size.height, 1) * h, 110), h * 2.1) + Self.pad * 2 }
                rows = []
                var row: [Int] = [], x: CGFloat = 0
                for i in 0..<n {
                    if !row.isEmpty, x + widths[i] > maxW { rows.append(row); row = []; x = 0 }
                    row.append(i); x += widths[i] + Self.gap
                }
                if !row.isEmpty { rows.append(row) }
                let height = CGFloat(rows.count) * (h + Self.header + Self.pad * 2 + Self.gap) - Self.gap + 40
                let w = widths
                let width = rows.map { r in r.reduce(0) { $0 + w[$1] } + CGFloat(r.count - 1) * Self.gap }.max() ?? 0
                size = CGSize(width: ceil(width) + 40, height: ceil(height))
                if height <= area.height * 0.8 { break }
            }
        }
    }
}

// MARK: - Ansicht

struct SwitchView: View {
    @ObservedObject private var c = AltTab.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let style = Settings.shared.taskbarStyle
        let l = SwitchLayout(items: c.items, style: style, area: c.area)
        switch style {
        case .win11: modern(l, round: true)
        case .win10: modern(l, round: false)
        case .win7: aero(l)
        case .xp: classic(l)
        case .linux: sidebar
        case .horizon: stage(l)
        }
    }

    private var title: String { c.items.indices.contains(c.index) ? c.items[c.index].title : "" }

    private func tap<V: View>(_ i: Int, _ v: V) -> some View {
        v.contentShape(Rectangle()).onTapGesture { c.pick(i) }
            .accessibilityElement(children: .ignore).accessibilityLabel(c.items[i].title)
            .accessibilityAddTraits(i == c.index ? [.isButton, .isSelected] : .isButton)
    }

    /// Vorschaubild, sonst großes App-Symbol
    private func picture(_ it: SwitchItem, icon: CGFloat, radius: CGFloat) -> some View {
        ZStack {
            if let img = it.image {
                Image(nsImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.primary.opacity(0.07))
                Image(nsImage: it.icon).resizable().interpolation(.high).frame(width: icon, height: icon)
            }
        }
        .opacity(it.minimized && it.image != nil ? 0.75 : 1)
    }

    // Windows 11 und 10
    private func modern(_ l: SwitchLayout, round: Bool) -> some View {
        VStack(spacing: SwitchLayout.gap) {
            ForEach(l.rows, id: \.first) { row in
                HStack(spacing: SwitchLayout.gap) {
                    ForEach(row, id: \.self) { i in
                        let it = c.items[i], on = i == c.index
                        tap(i, VStack(spacing: 0) {
                            HStack(spacing: 7) {
                                Image(nsImage: it.icon).resizable().interpolation(.high).frame(width: 16, height: 16)
                                Text(it.title).font(.ui(size: 12)).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .frame(height: SwitchLayout.header, alignment: .top)
                            picture(it, icon: min(64, l.thumb * 0.45), radius: round ? 4 : 0).frame(width: l.widths[i] - SwitchLayout.pad * 2, height: l.thumb)
                        }
                        .frame(width: l.widths[i] - SwitchLayout.pad * 2)
                        .padding(SwitchLayout.pad)
                        .background(RoundedRectangle(cornerRadius: round ? 7 : 0).fill(round ? Color.primary.opacity(on ? 0.10 : 0.04) : Color.clear))
                        .overlay(RoundedRectangle(cornerRadius: round ? 7 : 0).strokeBorder(round ? Color.accentColor : Color.white.opacity(0.95), lineWidth: on ? 3 : 0)))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if Settings.shared.liquid { GlassPanel(radius: 8) } else { ZStack {
                VisualEffect(material: .hudWindow)
                if round { scheme == .dark ? Color(white: 0.13).opacity(0.72) : Color(white: 0.95).opacity(0.70) } else { Color(white: 0.07).opacity(0.82) }
            } }
        }
        .overlay(RoundedRectangle(cornerRadius: round ? 8 : 0).strokeBorder(Color.primary.opacity(Settings.shared.liquid ? 0 : 0.16), lineWidth: 1))
    }

    // Windows 7
    private func aero(_ l: SwitchLayout) -> some View {
        VStack(spacing: 8) {
            Text(title).font(.ui(size: 14)).foregroundStyle(.black).lineLimit(1)
                .shadow(color: .white, radius: 4).shadow(color: .white.opacity(0.9), radius: 7).frame(height: 24).padding(.horizontal, 10)
            VStack(spacing: 0) {
                ForEach(l.rows, id: \.first) { row in
                    HStack(spacing: 0) {
                        ForEach(row, id: \.self) { i in
                            let it = c.items[i], on = i == c.index
                            tap(i, picture(it, icon: 48, radius: 0)
                                .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
                                .padding(8)
                                .overlay(alignment: .bottomTrailing) {
                                    if it.image != nil { Image(nsImage: it.icon).resizable().interpolation(.high).frame(width: 32, height: 32).shadow(color: .black.opacity(0.4), radius: 2, y: 1) }
                                }
                                .padding(3)
                                .frame(width: l.widths[i] + 10, height: l.thumb + 10)
                                .background {
                                    if on {
                                        RoundedRectangle(cornerRadius: 4).fill(LinearGradient(colors: [.white.opacity(0.72), Color(hex: 0xA9DBF7).opacity(0.55), Color(hex: 0x7CC4EE).opacity(0.65)], startPoint: .top, endPoint: .bottom))
                                            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.white.opacity(0.85), lineWidth: 1).padding(1))
                                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color(hex: 0x3C7FB1), lineWidth: 1))
                                    }
                                })
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            ZStack {
                VisualEffect(material: .hudWindow)
                Color(hex: 0x8FC1E8).opacity(0.38)
                LinearGradient(colors: [.white.opacity(0.5), .white.opacity(0.12), .white.opacity(0.28)], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.white.opacity(0.75), lineWidth: 1).padding(1))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(hex: 0x24384C).opacity(0.85), lineWidth: 1))
    }

    // Windows XP: graues Kästchen mit Symbolen und dem Namen darunter
    private func classic(_ l: SwitchLayout) -> some View {
        VStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(l.rows, id: \.first) { row in
                    HStack(spacing: 0) {
                        ForEach(row, id: \.self) { i in
                            tap(i, Image(nsImage: c.items[i].icon).resizable().interpolation(.high).frame(width: 32, height: 32)
                                .frame(width: SwitchLayout.xpCell, height: SwitchLayout.xpCell)
                                .overlay(Rectangle().strokeBorder(Color(hex: 0x316AC5), lineWidth: i == c.index ? 3 : 0)))
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(title).font(.ui(size: 12)).foregroundStyle(.black).lineLimit(1).padding(.horizontal, 6)
                .frame(maxWidth: .infinity).frame(height: 24)
                .overlay(Bevel(raised: false))
        }
        .padding(.horizontal, 15).padding(.vertical, 13)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(hex: 0xECE9D8))
        .overlay(Bevel(raised: true))
    }

    // Horizont: Vorschauen auf Glas, die gewählte tritt hervor, Symbol und Name stehen darunter
    private func stage(_ l: SwitchLayout) -> some View {
        VStack(spacing: SwitchLayout.gap) {
            ForEach(l.rows, id: \.first) { row in
                HStack(spacing: SwitchLayout.gap) {
                    ForEach(row, id: \.self) { i in
                        let it = c.items[i], on = i == c.index
                        tap(i, VStack(spacing: 6) {
                            picture(it, icon: min(72, l.thumb * 0.5), radius: 10).frame(width: l.widths[i] - SwitchLayout.pad * 2, height: l.thumb)
                                .shadow(color: .black.opacity(on ? 0.35 : 0.15), radius: on ? 10 : 4, y: on ? 4 : 1)
                            HStack(spacing: 6) {
                                Image(nsImage: it.icon).resizable().interpolation(.high).frame(width: 18, height: 18)
                                Text(it.title).font(.system(size: 12, weight: on ? .semibold : .regular)).lineLimit(1)
                            }
                            .frame(height: SwitchLayout.header - 6).opacity(on ? 1 : 0.7)
                        }
                        .frame(width: l.widths[i] - SwitchLayout.pad * 2)
                        .padding(SwitchLayout.pad)
                        .background { if on { GlassChip(radius: 18) } }
                        .scaleEffect(on ? 1 : 0.95))
                    }
                }
            }
        }
        .animation(.spring(response: 0.26, dampingFraction: 0.82), value: c.index)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(GlassPanel(radius: Horizon.panelRadius))
    }

    // KDE: Seitenleiste am linken Rand
    private var sidebar: some View {
        let l = SwitchLayout(items: c.items, style: .linux, area: c.area)
        let row = l.thumb + 46
        let fit = max(1, Int((c.area.height - taskbarHeight - 56) / row))
        let first = min(max(0, c.index - fit / 2), max(0, c.items.count - fit))
        return VStack(spacing: 0) {
            HStack { Text(L("Fenster wechseln")).font(.ui(size: 13, weight: .semibold)); Spacer(); Text(verbatim: "\(min(c.index + 1, c.items.count))/\(c.items.count)").font(.ui(size: 11)).foregroundStyle(.secondary) }
                .padding(.horizontal, 12).frame(height: 40).background(Color(hex: 0x31363B))
            VStack(spacing: 0) {
                ForEach(Array(c.items.indices.dropFirst(first).prefix(fit)), id: \.self) { i in
                    let it = c.items[i], on = i == c.index
                    tap(i, VStack(spacing: 6) {
                        picture(it, icon: 48, radius: 2).frame(height: l.thumb)
                        HStack(spacing: 6) {
                            Image(nsImage: it.icon).resizable().interpolation(.high).frame(width: 16, height: 16)
                            Text(it.title).font(.ui(size: 12)).lineLimit(1)
                        }
                    }
                    .padding(8).frame(width: SwitchLayout.side - 12, height: row - 4)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Color(hex: 0x3DAEE9).opacity(on ? 0.32 : 0)))
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color(hex: 0x3DAEE9), lineWidth: on ? 1 : 0))
                    .padding(.vertical, 2))
                }
            }
            .padding(.top, 6)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(hex: 0x2A2E32))
        .overlay(alignment: .trailing) { Rectangle().fill(Color.white.opacity(0.16)).frame(width: 1) }
    }
}

/// Erhabener bzw. eingelassener Rand von Windows XP
private struct Bevel: View {
    let raised: Bool
    var body: some View {
        Canvas { g, s in
            func edge(_ inset: CGFloat, _ tl: UInt32, _ br: UInt32) {
                var a = Path(); a.move(to: CGPoint(x: inset + 0.5, y: s.height - inset)); a.addLine(to: CGPoint(x: inset + 0.5, y: inset + 0.5)); a.addLine(to: CGPoint(x: s.width - inset, y: inset + 0.5))
                var b = Path(); b.move(to: CGPoint(x: s.width - inset - 0.5, y: inset)); b.addLine(to: CGPoint(x: s.width - inset - 0.5, y: s.height - inset - 0.5)); b.addLine(to: CGPoint(x: inset, y: s.height - inset - 0.5))
                g.stroke(a, with: .color(Color(hex: tl)), lineWidth: 1); g.stroke(b, with: .color(Color(hex: br)), lineWidth: 1)
            }
            if raised { edge(0, 0xF1EFE2, 0x716F64); edge(1, 0xFFFFFF, 0xACA899) } else { edge(0, 0xACA899, 0xFFFFFF) }
        }
        .allowsHitTesting(false)
    }
}
