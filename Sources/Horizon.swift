import AppKit
import SwiftUI

/// „Horizont“: eigenes Design in Anlehnung an Apple. Statt einer Leiste schweben drei Inseln aus Glas über dem Rand:
/// links der Tag, in der Mitte die Apps, rechts der Status. Die aktive App öffnet sich zu einer Kapsel mit ihrem
/// Namen und gibt dem Glas ihre Farbe. Alles ist selbst gezeichnet, kein Apple-Logo, keine Originalgrafiken.
enum Horizon {
    /// Abstand der Inseln zum Bildschirmrand und der Fenster zu den Inseln
    static let margin: CGFloat = 10
    static let panelRadius: CGFloat = 32
    static let flyoutRadius: CGFloat = 28
    static var icon: CGFloat { CGFloat(Settings.shared.iconSize) + 4 }
    static var island: CGFloat { icon + 18 }
    static let morph = Animation.spring(response: 0.38, dampingFraction: 0.78)

    // MARK: Farbe der App

    private static var tints: [String: Color] = [:]
    /// Die kräftigste Farbe des Icons; graue Icons bekommen keine
    static func tint(_ url: URL?) -> Color {
        guard let url else { return .gray }
        if let c = tints[url.path] { return c }
        let c = dominant(IconCache.shared.icon(for: url))
        tints[url.path] = c
        return c
    }
    private static func dominant(_ img: NSImage) -> Color {
        let n = 24
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0), let g = NSGraphicsContext(bitmapImageRep: rep) else { return .gray }
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = g
        img.draw(in: NSRect(x: 0, y: 0, width: n, height: n), from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        // Nach Farbton in 12 Fächer sortieren, das kräftigste gewinnt
        var bins = [(w: CGFloat, r: CGFloat, g: CGFloat, b: CGFloat)](repeating: (0, 0, 0, 0), count: 12)
        for y in 0..<n { for x in 0..<n {
            guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), c.alphaComponent > 0.5 else { continue }
            let w = c.saturationComponent * c.saturationComponent * c.brightnessComponent
            let i = min(11, Int(c.hueComponent * 12))
            bins[i].w += w; bins[i].r += c.redComponent * w; bins[i].g += c.greenComponent * w; bins[i].b += c.blueComponent * w
        } }
        guard let m = bins.max(by: { $0.w < $1.w }), m.w > 6 else { return .gray }
        return Color(red: m.r / m.w, green: m.g / m.w, blue: m.b / m.w)
    }
}

// MARK: - Glas

/// Eine schwebende Insel: Unschärfe mit gebogenem Rand, Lichtkante oben und weicher Schatten nur außen herum
private struct Island: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let dark = scheme == .dark, h = Horizon.island
        content.frame(height: h).background {
            let shape = Capsule(style: .continuous)
            ZStack {
                shape.fill(Color.black).shadow(color: .black.opacity(dark ? 0.55 : 0.28), radius: 9, y: 3)
                    .mask { Rectangle().padding(-30).overlay(shape.blendMode(.destinationOut)).compositingGroup() }
                if GlassBackdrop.available { GlassBackdrop(blur: 9, radius: h / 2, depth: 15, bend: 26, calm: dark ? 0.4 : 0, clip: true) }
                else { VisualEffect(material: .hudWindow).clipShape(shape) }
                shape.fill(dark ? Color.black.opacity(0.34) : Color.white.opacity(0.42))
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(dark ? 0.42 : 0.95), .white.opacity(dark ? 0.08 : 0.30), .white.opacity(dark ? 0.20 : 0.60)], startPoint: .top, endPoint: .bottom), lineWidth: 0.8)
            }
        }
        .contentShape(Capsule())
    }
}
private extension View { func island() -> some View { modifier(Island()) } }

/// Knopf in einer Insel: hebt sich beim Überfahren leicht ab
private struct IslandButton: ButtonStyle {
    var active = false
    var padding: CGFloat = 12
    @State private var hover = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.padding(.horizontal, padding).frame(height: Horizon.island - 10)
            .background(Capsule(style: .continuous).fill(Color.primary.opacity(active ? 0.16 : (hover ? 0.09 : 0))))
            .scaleEffect(c.isPressed ? 0.95 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: c.isPressed)
            .animation(.easeOut(duration: 0.15), value: hover)
            .contentShape(Capsule()).onHover { hover = $0 }
    }
}

/// Kapselknopf in den Menüs
struct HorizonPill: ButtonStyle {
    @State private var hover = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 12, weight: .medium)).padding(.horizontal, 13).frame(height: 28)
            .background(Capsule().fill(Color.primary.opacity(c.isPressed ? 0.20 : (hover ? 0.15 : 0.09))))
            .contentShape(Capsule()).onHover { hover = $0 }
    }
}

// MARK: - Leiste

struct HorizonBar: View {
    let menu: AnyView
    @ObservedObject private var model = TaskbarModel.shared
    @ObservedObject private var settings = Settings.shared
    @ObservedObject private var start = StartMenuController.shared
    @ObservedObject private var windowScreens = WindowScreens.shared
    @Environment(\.taskbarDisplay) private var display
    @State private var side: CGFloat = 230
    private var isMain: Bool { display == nil }

    var body: some View {
        GeometryReader { g in
            let entries = model.entries(for: display)
            // Links und rechts bleibt Platz für die anderen Inseln, notfalls werden die Symbole kleiner
            let room = g.size.width - 2 * (side + 26) - Horizon.island - (settings.showTaskViewButton ? Horizon.island : 0)
            let n = CGFloat(max(entries.count, 1)), wide = Horizon.icon + 14
            let label = min(170, room - n * wide)
            let slot = label < 60 ? min(wide, max(22, room / n)) : wide
            ZStack(alignment: .bottom) {
                HStack(alignment: .bottom) {
                    if isMain { TodayIsland() }
                    Spacer()
                    StatusIsland(clockOnly: !isMain)
                        .background(GeometryReader { s in Color.clear.onChange(of: s.size.width, initial: true) { _, w in side = max(210, w) } })
                }
                apps(entries, slot: slot, label: label < 60 ? 0 : label)
            }
            .padding(.horizontal, Horizon.margin).padding(.bottom, Horizon.margin)
            .frame(width: g.size.width, height: g.size.height, alignment: .bottom)
        }
    }

    private func apps(_ entries: [TaskbarEntry], slot: CGFloat, label: CGFloat) -> some View {
        HStack(spacing: 0) {
            Button { start.toggle(on: display) } label: { LibraryGlyph(open: start.isOpen).frame(width: Horizon.island - 10) }
                .buttonStyle(IslandButton(active: start.isOpen, padding: 0)).help(L("Alle Apps"))
            if settings.showTaskViewButton {
                Button { SystemActions.missionControl() } label: { Image(systemName: "rectangle.3.group").font(.system(size: 15, weight: .medium)).frame(width: Horizon.island - 10) }
                    .buttonStyle(IslandButton(padding: 0)).help("Mission Control")
            }
            Capsule().fill(Color.primary.opacity(0.18)).frame(width: 1, height: Horizon.icon * 0.7).padding(.horizontal, 5)
            ForEach(entries) { e in
                HorizonIcon(entry: e, slot: slot, label: label,
                            front: e.app?.processIdentifier == model.frontmostPID && e.app?.isHidden == false && model.showsRunning(e.app))
            }
        }
        .padding(.leading, 5).padding(.trailing, 7)
        .background(Color.clear.contentShape(Capsule()).contextMenu { menu })
        .island()
        .animation(Horizon.morph, value: entries.map(\.id))
        .animation(Horizon.morph, value: model.frontmostPID)
    }
}

/// Vier Punkte, die sich beim Öffnen drehen und zusammenrücken
private struct LibraryGlyph: View {
    let open: Bool
    var body: some View {
        let d = Horizon.icon * 0.25, gap: CGFloat = open ? d * 0.18 : d * 0.55
        VStack(spacing: gap) {
            ForEach(0..<2, id: \.self) { r in
                HStack(spacing: gap) {
                    ForEach(0..<2, id: \.self) { c in
                        RoundedRectangle(cornerRadius: d * 0.38, style: .continuous).fill(Color.primary.opacity(r == 0 && c == 0 ? 1 : 0.72)).frame(width: d, height: d)
                    }
                }
            }
        }
        .rotationEffect(.degrees(open ? 45 : 0))
        .animation(.spring(response: 0.35, dampingFraction: 0.65), value: open)
    }
}

private struct HorizonIcon: View {
    let entry: TaskbarEntry
    let slot: CGFloat, label: CGFloat
    let front: Bool
    @ObservedObject private var model = TaskbarModel.shared
    @ObservedObject private var drag = TaskbarDrag.shared
    @State private var frame: CGRect = .zero
    @State private var hover = false
    @Environment(\.taskbarDisplay) private var display
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let size = min(Horizon.icon, slot - 6), dragged = drag.id == entry.id, tint = Horizon.tint(entry.url), named = front && label > 0
        Button {
            guard !drag.didDrag else { return }
            PreviewController.shared.hideNow()
            StartMenuController.shared.close(restoreFocus: false)
            model.click(entry)
        } label: {
            HStack(spacing: 8) {
                icon.frame(width: size, height: size)
                    .scaleEffect(hover && !front ? 1.13 : 1, anchor: .bottom)
                    .animation(.spring(response: 0.28, dampingFraction: 0.6), value: hover)
                if named {
                    Text(entry.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        .frame(maxWidth: label - 26, alignment: .leading).fixedSize(horizontal: true, vertical: false)
                        .transition(.opacity.combined(with: .scale(scale: 0.8, anchor: .leading)))
                }
            }
            .padding(.horizontal, named ? 8 : 0).padding(.trailing, named ? 5 : 0)
            .frame(minWidth: slot).frame(height: Horizon.island - 10)
            .background {
                if front {
                    Capsule(style: .continuous)
                        .fill(LinearGradient(colors: [tint.opacity(scheme == .dark ? 0.55 : 0.42), tint.opacity(scheme == .dark ? 0.30 : 0.22)], startPoint: .top, endPoint: .bottom))
                        .overlay(Capsule(style: .continuous).strokeBorder(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.10)], startPoint: .top, endPoint: .bottom), lineWidth: 0.8))
                        .transition(.opacity.combined(with: .scale(scale: 0.7)))
                }
            }
            .overlay(alignment: .bottom) {
                if !front, model.showsRunning(entry.app) { Circle().fill(Color.primary.opacity(0.6)).frame(width: 4, height: 4).offset(y: 3) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(Press())
        .scaleEffect(dragged ? 1.1 : 1).offset(x: dragged ? drag.offset : 0).zIndex(dragged ? 1 : 0)
        .transaction { if dragged { $0.animation = nil } }
        .background(GeometryReader { g in Color.clear.onChange(of: g.frame(in: .global), initial: true) { _, f in frame = f } })
        .onHover { h in
            hover = h
            if h, drag.id == nil, entry.app != nil { PreviewController.shared.hoverIcon(entry, midX: frame.midX, display: display) }
            else if !h { PreviewController.shared.leaveIcon() }
        }
        .simultaneousGesture(reorder, including: entry.pinned ? .all : .subviews)
        .help(entry.app == nil ? entry.name : "")
        .accessibilityLabel(entry.name)
        .contextMenu { EntryMenu(entry: entry) }
        .transition(.scale(scale: 0.4).combined(with: .opacity))
    }

    @ViewBuilder private var icon: some View {
        if let url = entry.url { Image(nsImage: IconCache.shared.icon(for: url)).resizable().interpolation(.high) }
        else if let i = entry.app?.icon { Image(nsImage: i).resizable().interpolation(.high) }
    }

    private struct Press: ButtonStyle {
        func makeBody(configuration c: Configuration) -> some View {
            c.label.scaleEffect(c.isPressed ? 0.9 : 1).animation(.spring(response: 0.25, dampingFraction: 0.6), value: c.isPressed)
        }
    }

    private var reorder: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { v in
                if drag.id == nil { drag.id = entry.id; drag.shifted = 0; drag.didDrag = true; PreviewController.shared.hideNow() }
                var raw = (rightToLeft ? -1 : 1) * v.translation.width - CGFloat(drag.shifted) * slot
                if raw > slot / 2, model.movePinnedStep(entry.id, 1) { drag.shifted += 1; raw -= slot }
                else if raw < -slot / 2, model.movePinnedStep(entry.id, -1) { drag.shifted -= 1; raw += slot }
                drag.offset = raw
            }
            .onEnded { _ in
                withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { drag.offset = 0 }
                drag.id = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { drag.didDrag = false }
            }
    }
}

private struct EntryMenu: View {
    let entry: TaskbarEntry
    @ObservedObject private var model = TaskbarModel.shared
    var body: some View {
        if let url = entry.url { Button(entry.app == nil ? L("Öffnen") : L("Nach vorn holen")) { model.launch(url) } }
        if let bid = entry.app?.bundleIdentifier ?? (entry.pinned ? entry.id : nil) {
            Button(model.pinnedTaskbar.contains(bid) ? L("Aus der Leiste entfernen") : L("In der Leiste behalten")) { model.toggleTaskbarPin(bid) }
        }
        if let url = entry.url { Button(L("Im Finder anzeigen")) { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
        if let app = entry.app {
            Divider()
            if app.isHidden { Button(L("Einblenden")) { app.unhide(); app.activate() } } else { Button(L("Ausblenden")) { app.hide() } }
            if app.bundleIdentifier != "com.apple.finder" { Button(L("Beenden")) { app.terminate() } }
        }
    }
}

// MARK: - Inseln links und rechts

/// Links: Datum und Wetter
private struct TodayIsland: View {
    @ObservedObject private var settings = Settings.shared
    @ObservedObject private var w = WeatherModel.shared
    @State private var calendar = false
    @State private var weather = false

    var body: some View {
        HStack(spacing: 0) {
            Button { calendar.toggle() } label: {
                TimelineView(.everyMinute) { t in
                    HStack(spacing: 7) {
                        Text(String(Calendar(identifier: .gregorian).component(.day, from: t.date))).font(.system(size: 21, weight: .semibold, design: .rounded))
                        VStack(alignment: .leading, spacing: -1) {
                            Text(localDate("EEEE", t.date)).font(.system(size: 11, weight: .semibold))
                            Text(localDate("LLLL", t.date)).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .buttonStyle(IslandButton(active: calendar))
            .flyout(isPresented: $calendar) { ClockFlyout() }
            if settings.showWeather {
                Button { weather.toggle(); if weather { w.refresh() } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: w.temp == nil ? "cloud.sun.fill" : w.symbol).symbolRenderingMode(.multicolor).font(.system(size: 16))
                        Text(w.temp.map { "\(Int($0.rounded()))°" } ?? "–").font(.system(size: 15, weight: .medium, design: .rounded))
                    }
                }
                .buttonStyle(IslandButton(active: weather, padding: 10))
                .help(w.place.map { L("Wetter in \($0)") } ?? L("Wetter"))
                .flyout(isPresented: $weather) { WeatherFlyout() }
                .onAppear { w.start() }
            }
        }
        .padding(.horizontal, 5).island()
        .onReceive(NotificationCenter.default.publisher(for: .closeTaskbarPopovers)) { _ in calendar = false; weather = false }
    }
}

/// Rechts: WLAN, Ton, Akku und Uhr. Beim Anstecken des Netzteils meldet sich die Insel kurz.
private struct StatusIsland: View {
    var clockOnly = false
    @ObservedObject private var settings = Settings.shared
    @ObservedObject private var net = Connectivity.shared
    @State private var now = Date()
    @State private var battery = BatteryInfo.current()
    @State private var open = false
    @State private var note: String?
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 0) {
            Button { open.toggle() } label: {
                HStack(spacing: 11) {
                    if !clockOnly {
                        if let note { Label(note, systemImage: "bolt.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(.green).fixedSize().transition(.scale(scale: 0.6).combined(with: .opacity)) }
                        Group {
                            Image(systemName: !net.wifiOn ? "wifi.slash" : net.wifiConnected ? "wifi" : "wifi.exclamationmark", variableValue: net.wifiLevel)
                            SpeakerGlyph(volume: net.volume, muted: net.muted, size: 14)
                            if let b = battery, note == nil { Image(systemName: b.symbol).foregroundStyle(b.percent <= 15 && !b.charging ? Color.red : Color.primary) }
                        }
                        .font(.system(size: 14, weight: .medium))
                    }
                    Text(localDate(settings.showSeconds ? "jmmss" : "jmm", now)).font(.system(size: 16, weight: .semibold, design: .rounded)).monospacedDigit().fixedSize()
                }
            }
            .buttonStyle(IslandButton(active: open, padding: 13))
            .help(battery.map { L("Akku: \($0.percent) %") } ?? L("Kontrollzentrum"))
            .flyout(isPresented: $open, align: .right) { QuickSettingsView() }
        }
        .padding(.horizontal, 5).island()
        .animation(Horizon.morph, value: note)
        .onChange(of: open) { _, o in if o { net.refreshAll() } }
        .onReceive(NotificationCenter.default.publisher(for: .closeTaskbarPopovers)) { _ in open = false }
        .onReceive(timer) { t in
            now = t
            guard !clockOnly, Int(t.timeIntervalSince1970) % 5 == 0 else { return }
            let b = BatteryInfo.current()
            if let b, b.charging, battery?.charging == false {
                note = L("Lädt · \(b.percent) %")
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { note = nil }
            }
            battery = b
        }
    }
}

// MARK: - Kontrollzentrum

struct HorizonControls: View {
    let go: (QuickSettingsView.Page) -> Void
    @ObservedObject private var net = Connectivity.shared
    @ObservedObject private var audio = AudioOutputs.shared
    private let battery = BatteryInfo.current()

    private func pane(_ p: String) { SystemActions.openSettings(p); FlyoutController.shared.close() }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 12) {
                    connection("wifi", L("WLAN"), net.wifiOn ? (net.ssid ?? (net.wifiConnected ? L("Verbunden") : L("Nicht verbunden"))) : L("Aus"), net.wifiOn, { net.setWiFi(!net.wifiOn) }) { go(.wifi); net.scan() }
                    connection("dot.radiowaves.left.and.right", "Bluetooth", net.btOn ? (net.btDevices.first { $0.connected }?.name ?? L("Ein")) : L("Aus"), net.btOn, { net.setBluetooth(!net.btOn) }) { go(.bluetooth); net.refreshBluetooth() }
                }
                .padding(12).frame(width: 184, height: 108, alignment: .leading).background(card)
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        round("moon.fill", L("Fokus")) { pane("com.apple.Focus-Settings.extension") }
                        round("sun.max.fill", L("Anzeige")) { pane("com.apple.Displays-Settings.extension") }
                    }
                    HStack(spacing: 10) {
                        round("rectangle.3.group.fill", "Mission Control") { FlyoutController.shared.close(); SystemActions.missionControl() }
                        round("lock.fill", L("Sperren")) { FlyoutController.shared.close(); SystemActions.lock() }
                    }
                }
            }
            HStack(spacing: 10) {
                FillSlider(value: Binding(get: { net.muted ? 0 : net.volume }, set: { net.setVolume($0) })) { SpeakerGlyph(volume: net.volume, muted: net.muted, size: 15) }
                Button { go(.sound) } label: { Image(systemName: "airplayaudio").font(.system(size: 15, weight: .medium)).frame(width: 44, height: 44).background(Circle().fill(Color.primary.opacity(0.10))) }
                    .buttonStyle(.plain).help(audio.currentName.map { L("Ausgabegerät: \($0)") } ?? L("Ausgabegerät"))
            }
            HStack(spacing: 8) {
                if let b = battery { Label(b.charging ? L("\(b.percent) % · lädt") : L("\(b.percent) %"), systemImage: b.symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary) }
                Spacer()
                Button(L("Einstellungen")) { pane("") }.buttonStyle(HorizonPill())
            }
            .padding(.top, 2).padding(.leading, 6)
        }
        .frame(width: 318)
        .transition(.move(edge: .leading).combined(with: .opacity))
    }

    private var card: some View { RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.primary.opacity(0.08)) }

    private func connection(_ symbol: String, _ title: String, _ state: String, _ on: Bool, _ toggle: @escaping () -> Void, more: @escaping () -> Void) -> some View {
        HStack(spacing: 9) {
            Button(action: toggle) {
                Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(on ? Color.white : Color.primary)
                    .frame(width: 36, height: 36).background(Circle().fill(on ? Color.accentColor : Color.primary.opacity(0.14)))
            }
            .buttonStyle(.plain).accessibilityLabel(on ? L("\(title) ausschalten") : L("\(title) einschalten"))
            Button(action: more) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Text(state).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func round(_ symbol: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17, weight: .medium)).frame(width: 57, height: 49)
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.primary.opacity(0.08))).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(title).accessibilityLabel(title)
    }

    /// Breiter Regler, der sich wie im Kontrollzentrum füllt
    private struct FillSlider<Icon: View>: View {
        @Binding var value: Double
        @ViewBuilder let icon: Icon
        var body: some View {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Color.primary.opacity(0.10)
                    Rectangle().fill(Color.white.opacity(0.92)).frame(width: max(0, g.size.width * CGFloat(min(100, max(0, value)) / 100)))
                    icon.foregroundStyle(value > 12 ? Color.black.opacity(0.65) : Color.primary).padding(.leading, 15)
                }
                .clipShape(Capsule(style: .continuous)).contentShape(Capsule())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    let n = Double((min(1, max(0, (rightToLeft ? g.size.width - v.location.x : v.location.x) / g.size.width)) * 100).rounded())
                    if n != value.rounded() { value = n }
                })
            }
            .frame(height: 44)
            .accessibilityElement().accessibilityLabel(L("Lautstärke")).accessibilityValue(L("\(Int(value)) Prozent"))
            .accessibilityAdjustableAction { d in value = min(100, max(0, value + (d == .increment ? 5 : -5))) }
        }
    }
}

// MARK: - App-Übersicht

struct HorizonLibrary: View {
    @ObservedObject private var model = TaskbarModel.shared
    @ObservedObject private var controller = StartMenuController.shared
    @State private var query = ""
    @FocusState private var focused: Bool
    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 6)

    private var results: [AppItem] { model.searchApps(query) }
    /// Laufende und angeheftete Apps zuerst
    private var suggested: [AppItem] {
        var seen = Set<String>()
        let recent = model.running.reversed().compactMap { r in model.allApps.first { $0.bundleID == r.bundleIdentifier } }
        return Array((recent.prefix(3) + model.startItems() + recent).filter { seen.insert($0.url.path).inserted }.prefix(6))
    }

    var body: some View {
        VStack(spacing: 0) {
            search.padding(.horizontal, 20).padding(.top, 20)
            if query.isEmpty { library } else { found }
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(GlassPanel(radius: Horizon.panelRadius))
        .onChange(of: controller.focusToken) { _, _ in
            query = ""
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { focused = true }
        }
    }

    private var search: some View {
        HStack(spacing: 11) {
            Image(systemName: "magnifyingglass").font(.system(size: 18, weight: .medium)).foregroundStyle(.secondary)
            TextField(L("Apps suchen"), text: $query).textFieldStyle(.plain).font(.system(size: 19)).focused($focused)
                .onSubmit { if let a = results.first { controller.launch(a) } }
        }
        .padding(.horizontal, 17).frame(height: 48)
        .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.08)))
    }

    private func heading(_ t: String) -> some View {
        Text(t).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 8)
    }

    private var library: some View {
        ScrollView {
            VStack(spacing: 8) {
                heading(L("Vorschläge"))
                LazyVGrid(columns: Self.columns) { ForEach(suggested) { AppTile(app: $0) } }
                    .padding(8).background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.primary.opacity(0.06)))
                heading(L("Alle Apps")).padding(.top, 10)
                LazyVGrid(columns: Self.columns, spacing: 6) { ForEach(model.allApps) { AppTile(app: $0) } }.padding(.horizontal, 8)
            }
            .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 10)
        }
        .scrollIndicators(.never)
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.03), .init(color: .black, location: 0.95), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
    }

    private var found: some View {
        ScrollView {
            VStack(spacing: 2) {
                ForEach(Array(results.enumerated()), id: \.element.id) { i, a in FoundRow(app: a, first: i == 0) }
                if results.isEmpty {
                    Button(L("„\(query)“ im Web suchen")) {
                        var u = URLComponents(string: "https://www.google.com/search")!
                        u.queryItems = [URLQueryItem(name: "q", value: query)]
                        if let url = u.url { NSWorkspace.shared.open(url) }
                        controller.close(restoreFocus: false)
                    }
                    .buttonStyle(HorizonPill()).padding(.top, 40)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
        .scrollIndicators(.never).frame(maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text(NSFullUserName()).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
            Spacer()
            Button { SettingsWindow.show(); controller.close(restoreFocus: false) } label: { Label(L("Leiste anpassen"), systemImage: "slider.horizontal.3") }.buttonStyle(HorizonPill())
            Menu {
                Button(L("Sperren")) { SystemActions.lock() }
                Button(L("Abmelden")) { SystemActions.logout() }
                Divider()
                Button(L("Ruhezustand")) { SystemActions.sleep() }
                Button(L("Neu starten")) { SystemActions.restart() }
                Button(L("Ausschalten")) { SystemActions.shutdown() }
            } label: { Image(systemName: "power").font(.system(size: 13, weight: .semibold)) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 28, height: 28).background(Circle().fill(Color.primary.opacity(0.09))).help(L("Ausschalten"))
        }
        .padding(.leading, 28).padding(.trailing, 20).padding(.top, 8).padding(.bottom, 18)
    }

    private struct AppTile: View {
        let app: AppItem
        @State private var hover = false
        var body: some View {
            Button { StartMenuController.shared.launch(app) } label: {
                VStack(spacing: 6) {
                    Image(nsImage: IconCache.shared.icon(for: app.url)).resizable().interpolation(.high).frame(width: 52, height: 52)
                        .scaleEffect(hover ? 1.08 : 1).animation(.spring(response: 0.28, dampingFraction: 0.6), value: hover)
                    Text(app.name).font(.system(size: 11)).lineLimit(1)
                }
                .padding(.vertical, 8).frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(hover ? 0.08 : 0))).contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { hover = $0 }.contextMenu { PinMenu(app: app) }
        }
    }

    private struct FoundRow: View {
        let app: AppItem
        let first: Bool
        @State private var hover = false
        var body: some View {
            Button { StartMenuController.shared.launch(app) } label: {
                HStack(spacing: 13) {
                    Image(nsImage: IconCache.shared.icon(for: app.url)).resizable().interpolation(.high).frame(width: first ? 52 : 32, height: first ? 52 : 32)
                    Text(app.name).font(.system(size: first ? 18 : 14, weight: first ? .semibold : .regular))
                    Spacer()
                    if first { Image(systemName: "return").foregroundStyle(.secondary) }
                }
                .padding(.horizontal, 12).padding(.vertical, first ? 10 : 6)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(first ? 0.10 : (hover ? 0.07 : 0)))).contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { hover = $0 }.contextMenu { PinMenu(app: app) }
        }
    }

    private struct PinMenu: View {
        let app: AppItem
        @ObservedObject private var model = TaskbarModel.shared
        var body: some View {
            if let bid = app.bundleID {
                Button(model.pinnedTaskbar.contains(bid) ? L("Aus der Leiste entfernen") : L("In der Leiste behalten")) { model.toggleTaskbarPin(bid) }
                Button(model.pinnedStart.contains(bid) ? L("Nicht mehr vorschlagen") : L("Vorschlagen")) { model.toggleStartPin(bid) }
            }
            Button(L("Im Finder anzeigen")) { NSWorkspace.shared.activateFileViewerSelecting([app.url]) }
        }
    }
}

// MARK: - Vorschau in den Einstellungen

struct HorizonMini: View {
    private static let icons = [StyledAppIcon.Kind.folder, .browser, .mail, .music].compactMap { StyledAppIcon.current($0) }
    private func glass<V: View>(_ v: V) -> some View {
        v.frame(height: 15).background(Capsule().fill(Color.white.opacity(0.55))).overlay(Capsule().strokeBorder(Color.white.opacity(0.9), lineWidth: 0.5)).shadow(color: .black.opacity(0.2), radius: 1.5, y: 0.5)
    }
    var body: some View {
        HStack {
            glass(Color.clear.frame(width: 22))
            Spacer(minLength: 2)
            glass(HStack(spacing: 2) { ForEach(Self.icons.indices, id: \.self) { Image(nsImage: Self.icons[$0]).resizable().interpolation(.high).frame(width: 12, height: 12) } }.padding(.horizontal, 4))
            Spacer(minLength: 2)
            glass(Color.clear.frame(width: 22))
        }
        .padding(.horizontal, 5).padding(.bottom, 4).frame(maxHeight: .infinity, alignment: .bottom)
    }
}
