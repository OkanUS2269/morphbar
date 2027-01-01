import AppKit
import SwiftUI

// Die Menüs des Infobereichs (Netzwerk, Lautstärke, Akku, Uhr, Wetter) als eigene Fenster im Stil der Taskleiste –
// ohne die Sprechblase mit Pfeil, die macOS sonst zeichnet.

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

// MARK: - Fenster

final class FlyoutPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { FlyoutController.shared.close() }
}

enum FlyoutAlign { case right, anchor }

/// Es ist immer höchstens ein Menü offen.
final class FlyoutController {
    static let shared = FlyoutController()
    private var panel: FlyoutPanel?
    private var owner: UUID?
    private var onClose: (() -> Void)?
    private var screenFrame: NSRect = .zero
    private var anchorX: CGFloat = 0
    private var align: FlyoutAlign = .anchor
    var isOpen: Bool { panel != nil }

    private var gap: CGFloat {
        switch Settings.shared.taskbarStyle {
        case .win11: return 12
        case .horizon: return Horizon.margin
        case .win7: return 8
        case .linux: return 6
        case .win10: return 0
        case .xp: return 3
        }
    }

    func open(id: UUID, midX: CGFloat?, display: CGDirectDisplayID?, align: FlyoutAlign, content: AnyView, onClose: @escaping () -> Void) {
        close()
        StartMenuController.shared.close(restoreFocus: false)
        PreviewController.shared.hideNow()
        guard let screen = NSScreen.screens.first(where: { display != nil && $0.displayID == display }) ?? NSScreen.screens.first else {
            DispatchQueue.main.async(execute: onClose); return
        }
        let style = Settings.shared.taskbarStyle
        owner = id
        self.onClose = onClose
        self.align = align
        screenFrame = screen.frame
        // Ohne gemessene Position dort öffnen, wo geklickt wurde – Hauptsache, das Menü kommt
        anchorX = midX.map { screen.frame.minX + $0 } ?? NSEvent.mouseLocation.x

        let light = style == .win7 || style == .xp
        let body = AnyView(content
            .font(.ui(size: 12))
            .fixedSize()
            .background(GeometryReader { g in
                Color.clear
                    .onAppear { FlyoutController.shared.resize(id, g.size) }
                    .onChange(of: g.size) { _, s in FlyoutController.shared.resize(id, s) }
            }))
        let size = NSHostingController(rootView: body).sizeThatFits(in: NSSize(width: 2000, height: 2000))
        let p = FlyoutPanel(contentRect: frame(for: size), styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        p.isReleasedWhenClosed = false
        p.appearance = light ? NSAppearance(named: .aqua) : nil
        let host = NSHostingView(rootView: AnyView(body.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)))
        host.sizingOptions = []
        host.wantsLayer = true
        host.layer?.cornerRadius = style.flyoutRadius
        host.layer?.masksToBounds = true
        p.contentView = host
        panel = p
        p.alphaValue = style == .xp ? 1 : 0
        p.makeKeyAndOrderFront(nil)
        if style != .xp {
            NSAnimationContext.runAnimationGroup { $0.duration = 0.14; p.animator().alphaValue = 1 }
        }
    }

    /// Ohne `id` wird geschlossen, was gerade offen ist
    func close(id: UUID? = nil) {
        guard let p = panel, id == nil || id == owner else { return }
        let done = onClose
        panel = nil; owner = nil; onClose = nil
        p.orderOut(nil)
        p.contentView = nil
        done?()
    }

    private func frame(for size: NSSize) -> NSRect {
        let w = ceil(size.width), h = ceil(size.height), f = screenFrame
        let x: CGFloat
        switch align {
        case .right: x = rightToLeft ? f.minX + gap : f.maxX - gap - w
        case .anchor: x = min(max(f.minX + gap, anchorX - w / 2), f.maxX - gap - w)
        }
        return NSRect(x: x.rounded(), y: f.minY + taskbarHeight + gap, width: w, height: h)
    }

    /// Inhalt hat seine Größe geändert (z. B. Netzwerkliste geladen): unten verankert mitwachsen
    fileprivate func resize(_ id: UUID, _ size: NSSize) {
        DispatchQueue.main.async {
            guard id == self.owner, let p = self.panel, size.width > 10 else { return }
            let f = self.frame(for: size)
            guard f != p.frame else { return }
            p.setFrame(f, display: true)
            p.invalidateShadow()
        }
    }
}

private struct FlyoutModifier<F: View>: ViewModifier {
    @Binding var isPresented: Bool
    let align: FlyoutAlign
    let flyout: () -> F
    @State private var id = UUID()
    /// Mitte des Symbols in der Taskleiste (die Leiste ist so breit wie der Bildschirm)
    @State private var midX: CGFloat?
    @Environment(\.taskbarDisplay) private var display
    func body(content: Content) -> some View {
        content
            .background(GeometryReader { g in
                Color.clear.onChange(of: g.frame(in: .global).midX, initial: true) { _, x in midX = x }
            })
            .onChange(of: isPresented) { _, open in
                if open { FlyoutController.shared.open(id: id, midX: midX, display: display, align: align, content: AnyView(flyout())) { isPresented = false } }
                else { FlyoutController.shared.close(id: id) }
            }
            .onDisappear { FlyoutController.shared.close(id: id) }
    }
}

extension View {
    func flyout<F: View>(isPresented: Binding<Bool>, align: FlyoutAlign = .anchor, @ViewBuilder content: @escaping () -> F) -> some View {
        modifier(FlyoutModifier(isPresented: isPresented, align: align, flyout: content))
    }
}

extension TaskbarStyle {
    var flyoutRadius: CGFloat {
        switch self {
        case .win11: return 8
        case .horizon: return Horizon.flyoutRadius
        case .win10: return 0
        case .win7: return 7
        case .xp: return 7
        case .linux: return 5
        }
    }
    /// Farbe von Textlinks
    var linkColor: Color {
        switch self {
        case .win7: return Color(hex: 0x0066CC)
        case .xp: return Color(hex: 0x0033CC)
        default:
            // Auf dunklem Grund heller, sonst kaum lesbar
            return Color(nsColor: NSColor(name: nil) { a in
                a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? (NSColor.controlAccentColor.blended(withFraction: 0.45, of: .white) ?? .controlAccentColor) : .controlAccentColor
            })
        }
    }
    /// Auswahl- und Regler-Farbe
    var accent: Color {
        switch self {
        case .win7: return Color(hex: 0x3399FF)
        case .xp: return Color(hex: 0x316AC5)
        case .linux: return Color(hex: 0x3DAEE9)
        default: return .accentColor
        }
    }
}

// MARK: - Rahmen

struct FlyoutLink: Identifiable {
    let title: String
    let action: () -> Void
    var id: String { title }
}

/// Fensterrahmen, Hintergrund und Fußzeile im jeweiligen Stil
struct FlyoutChrome<Content: View>: View {
    var title = ""
    var width: CGFloat? = nil
    var padding: CGFloat = 14
    var links: [FlyoutLink] = []
    @ViewBuilder var content: Content
    @ObservedObject private var settings = Settings.shared
    @Environment(\.colorScheme) private var scheme
    private var dark: Bool { scheme == .dark }

    var body: some View {
        switch settings.taskbarStyle {
        case .horizon:
            VStack(alignment: .leading, spacing: 0) {
                if !title.isEmpty { Text(title).font(.system(size: 15, weight: .semibold)).padding(.horizontal, padding + 2).padding(.top, padding) }
                main
                if !links.isEmpty { HStack(spacing: 8) { ForEach(links) { l in Button(l.title, action: l.action).buttonStyle(HorizonPill()) }; Spacer(minLength: 0) }.padding(.horizontal, padding).padding(.bottom, padding) }
            }
            .frame(width: width)
            .background(GlassPanel(radius: Horizon.flyoutRadius))
        case .win11:
            VStack(spacing: 0) {
                main
                if !links.isEmpty {
                    HStack(spacing: 16) { linkButtons; Spacer(minLength: 0) }
                        .padding(.horizontal, 16).frame(height: 40)
                        .background(Color.primary.opacity(settings.glass ? 0 : 0.04))
                        .overlay(Rectangle().fill(Color.primary.opacity(0.10)).frame(height: 0.5), alignment: .top)
                }
            }
            .frame(width: width)
            .background { if settings.glass { GlassPanel(radius: 8) } else { ZStack { VisualEffect(material: .popover); (dark ? Color(white: 0.14) : Color(white: 0.95)).opacity(0.55) } } }
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(settings.glass ? 0 : 0.16), lineWidth: 1))
        case .win10:
            VStack(spacing: 0) {
                main
                if !links.isEmpty {
                    HStack(spacing: 16) { linkButtons; Spacer(minLength: 0) }.padding(.horizontal, 14).padding(.bottom, 12)
                }
            }
            .frame(width: width)
            .background(ZStack { VisualEffect(material: .hudWindow); (dark ? Color(white: 0.12) : Color(white: 0.93)).opacity(0.90) })
            .overlay(Rectangle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 1))
        case .win7:
            VStack(spacing: 0) {
                main.frame(maxWidth: .infinity).background(Color.white)
                if !links.isEmpty {
                    HStack(spacing: 18) { linkButtons }
                        .frame(maxWidth: .infinity).frame(height: 38)
                        .background(Color(hex: 0xF1F5FB))
                        .overlay(Rectangle().fill(Color(hex: 0xCCD9EA)).frame(height: 1), alignment: .top)
                }
            }
            .frame(width: width)
            .overlay(Rectangle().strokeBorder(Color.black.opacity(0.35), lineWidth: 1))
            .padding(7)
            .background(AeroGlass(tint: Color(red: 0.45, green: 0.66, blue: 0.86), strength: 1.8))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white.opacity(0.65), lineWidth: 1).padding(1))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.black.opacity(0.60), lineWidth: 1))
            .environment(\.colorScheme, .light)
        case .xp:
            VStack(spacing: 0) {
                xpCaption
                VStack(alignment: .leading, spacing: 10) {
                    main
                    if !links.isEmpty {
                        HStack(spacing: 8) {
                            Spacer(minLength: 0)
                            ForEach(links) { l in Button(l.title, action: l.action).buttonStyle(FlyoutButtonStyle()) }
                        }
                        .padding(.horizontal, padding).padding(.bottom, 12)
                    }
                }
                .frame(maxWidth: .infinity)
                .background(Color(hex: 0xECE9D8))
                .padding(.horizontal, 4)
                .background(xpSides)
                XPImage("w_bottom", fallback: Color(hex: 0x0A3FC0)).frame(height: 4)
            }
            .frame(width: width.map { $0 + 8 })
            .environment(\.colorScheme, .light)
        case .linux:
            VStack(spacing: 0) {
                if !title.isEmpty {
                    HStack { Text(title).font(.ui(size: 13, weight: .semibold)); Spacer(minLength: 0) }
                        .padding(.horizontal, 12).frame(height: 36)
                        .background(dark ? Color(hex: 0x31363B) : Color(hex: 0xDEE0E2))
                        .overlay(Rectangle().fill(Color.primary.opacity(0.14)).frame(height: 1), alignment: .bottom)
                }
                main
                if !links.isEmpty {
                    HStack(spacing: 8) {
                        Spacer(minLength: 0)
                        ForEach(links) { l in Button(l.title, action: l.action).buttonStyle(FlyoutButtonStyle()) }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .overlay(Rectangle().fill(Color.primary.opacity(0.14)).frame(height: 1), alignment: .top)
                }
            }
            .frame(width: width)
            .background(dark ? Color(hex: 0x2A2E32) : Color(hex: 0xEFF0F1))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.22), lineWidth: 1))
        }
    }

    private var main: some View { content.padding(padding) }
    private var linkButtons: some View { ForEach(links) { l in LinkText(title: l.title, action: l.action) } }

    private var xpCaption: some View {
        HStack(spacing: 6) {
            Text(title).font(.ui(size: 13, weight: .bold)).foregroundStyle(.white).lineLimit(1)
                .shadow(color: .black.opacity(0.7), radius: 0.5, x: 1, y: 1)
            Spacer(minLength: 8)
            XPCloseButton()
        }
        .padding(.leading, 9).padding(.trailing, 5).frame(height: 29)
        .background {
            if let cap = Originals.xp("w_cap") {
                Image(nsImage: cap).resizable(capInsets: EdgeInsets(top: 0, leading: 28, bottom: 0, trailing: 30)).interpolation(.high)
            } else {
                LinearGradient(colors: [Color(hex: 0x3D95FF), Color(hex: 0x0057E7), Color(hex: 0x0046C8)], startPoint: .top, endPoint: .bottom)
            }
        }
    }
    private var xpSides: some View {
        HStack(spacing: 0) {
            XPImage("w_left", fallback: Color(hex: 0x0A4FDD)).frame(width: 4)
            Color(hex: 0xECE9D8)
            XPImage("w_right", fallback: Color(hex: 0x0A4FDD)).frame(width: 4)
        }
    }
}

private struct XPImage: View {
    let name: String, fallback: Color
    init(_ name: String, fallback: Color) { self.name = name; self.fallback = fallback }
    var body: some View {
        if let i = Originals.xp(name) { Image(nsImage: i).resizable().interpolation(.high) } else { fallback }
    }
}

private struct XPCloseButton: View {
    @State private var hover = false
    var body: some View {
        Button { FlyoutController.shared.close() } label: {
            ZStack {
                if let b = Originals.xp("w_close_\(hover ? 1 : 0)"), let x = Originals.xp("w_x") {
                    Image(nsImage: b).resizable().interpolation(.high)
                    Image(nsImage: x).resizable().interpolation(.high).frame(width: 13, height: 13)
                } else {
                    RoundedRectangle(cornerRadius: 3).fill(Color(hex: hover ? 0xF06A4A : 0xD8431F))
                    RoundedRectangle(cornerRadius: 3).strokeBorder(.white, lineWidth: 1)
                    Image(systemName: "xmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(.white)
                }
            }
            .frame(width: 21, height: 21)
        }
        .buttonStyle(.plain).onHover { hover = $0 }.help(L("Schließen"))
    }
}

// MARK: - Bausteine

/// Textlink, z. B. „Netzwerk- und Freigabecenter öffnen“
struct LinkText: View {
    let title: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        let style = Settings.shared.taskbarStyle
        Button(action: action) {
            Text(title).font(.ui(size: 12)).foregroundStyle(style.linkColor.opacity(hover && style != .win7 && style != .xp ? 0.75 : 1))
                .underline(hover && (style == .win7 || style == .xp)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
    }
}

struct FlyoutButtonStyle: ButtonStyle {
    var prominent = false
    func makeBody(configuration c: Configuration) -> some View { Face(c: c, prominent: prominent) }

    private struct Face: View {
        let c: Configuration, prominent: Bool
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            let style = Settings.shared.taskbarStyle, down = c.isPressed
            c.label.font(.ui(size: 12)).lineLimit(1)
                .foregroundStyle(prominent && (style == .win11 || style == .win10) ? Color.white : Color.primary)
                .padding(.horizontal, 12).frame(minWidth: 72).frame(height: style == .win11 || style == .win10 ? 28 : 24)
                .background(face(style, down))
                .opacity(enabled ? 1 : 0.45)
                .contentShape(Rectangle())
                .onHover { hover = $0 }
        }
        @ViewBuilder private func face(_ style: TaskbarStyle, _ down: Bool) -> some View {
            switch style {
            case .horizon:
                Capsule().fill(prominent ? Color.accentColor.opacity(down ? 0.7 : 1) : Color.primary.opacity(down ? 0.20 : (hover ? 0.15 : 0.10)))
            case .win11:
                RoundedRectangle(cornerRadius: 4).fill(prominent ? Color.accentColor.opacity(down ? 0.7 : (hover ? 0.88 : 1)) : Color.primary.opacity(down ? 0.05 : (hover ? 0.12 : 0.08)))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
            case .win10:
                Rectangle().fill(prominent ? Color.accentColor : Color.primary.opacity(down ? 0.32 : 0.20))
                    .overlay(Rectangle().strokeBorder(Color.primary.opacity(hover ? 0.5 : 0), lineWidth: 2))
            case .win7:
                let s = RoundedRectangle(cornerRadius: 3)
                s.fill(LinearGradient(stops: hover || down
                    ? [.init(color: Color(hex: 0xEAF6FD), location: 0), .init(color: Color(hex: 0xD9F0FC), location: 0.5), .init(color: Color(hex: 0xBEE6FD), location: 0.5), .init(color: Color(hex: down ? 0x8CC8EA : 0xA7D9F5), location: 1)]
                    : [.init(color: Color(hex: 0xF2F2F2), location: 0), .init(color: Color(hex: 0xEBEBEB), location: 0.5), .init(color: Color(hex: 0xDDDDDD), location: 0.5), .init(color: Color(hex: 0xCFCFCF), location: 1)],
                                      startPoint: .top, endPoint: .bottom))
                    .overlay(s.strokeBorder(Color.white.opacity(0.8), lineWidth: 1).padding(1))
                    .overlay(s.strokeBorder(Color(hex: hover || prominent ? 0x3C7FB1 : 0x707070), lineWidth: 1))
            case .xp:
                if let img = Originals.xp("w_btn_\(down ? 2 : (hover ? 1 : (prominent ? 4 : 0)))") {
                    Image(nsImage: img).resizable(capInsets: EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6)).interpolation(.high)
                } else {
                    RoundedRectangle(cornerRadius: 3).fill(LinearGradient(colors: [.white, Color(hex: 0xE5E2D5)], startPoint: .top, endPoint: .bottom))
                        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color(hex: 0x003C74), lineWidth: 1))
                }
            case .linux:
                RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(down ? 0.16 : 0.06))
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(hover || prominent ? style.accent : Color.primary.opacity(0.28), lineWidth: 1))
            }
        }
    }
}

/// Listenzeile (Netzwerk, Gerät) mit stilgerechter Auswahl
struct FlyoutRowStyle: ButtonStyle {
    var selected = false
    var height: CGFloat = 34
    func makeBody(configuration c: Configuration) -> some View { Face(c: c, selected: selected, height: height) }

    private struct Face: View {
        let c: Configuration, selected: Bool, height: CGFloat
        @State private var hover = false
        var body: some View {
            let style = Settings.shared.taskbarStyle, on = selected || hover || c.isPressed
            c.label
                .padding(.horizontal, 8).frame(maxWidth: .infinity).frame(height: height)
                .foregroundStyle(style == .xp && selected ? Color.white : Color.primary)
                .background {
                    switch style {
                    case .horizon: RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(selected ? 0.13 : (hover ? 0.08 : 0)))
                    case .win11: RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(selected ? 0.09 : (hover ? 0.06 : 0)))
                    case .win10: Rectangle().fill(selected ? Color.accentColor.opacity(0.45) : Color.primary.opacity(c.isPressed ? 0.22 : (hover ? 0.12 : 0)))
                    case .win7:
                        if on {
                            RoundedRectangle(cornerRadius: 3).fill(LinearGradient(colors: [Color(hex: 0xF3F9FF), Color(hex: selected ? 0xC2DCFC : 0xE3EFFD)], startPoint: .top, endPoint: .bottom))
                                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color(hex: selected ? 0x7DA2CE : 0xB8D6FB), lineWidth: 1))
                        }
                    case .xp: Rectangle().fill(selected ? Color(hex: 0x316AC5) : (hover ? Color(hex: 0xDCE6F7) : .clear))
                    case .linux:
                        RoundedRectangle(cornerRadius: 3).fill(style.accent.opacity(selected ? 0.35 : (hover ? 0.20 : 0)))
                            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(style.accent.opacity(on ? 0.9 : 0), lineWidth: 1))
                    }
                }
                .contentShape(Rectangle())
                .onHover { hover = $0 }
        }
    }
}

/// Ein/Aus: Schalter (Windows 10/11, KDE) oder Kontrollkästchen (Windows 7, XP)
struct FlyoutToggle: View {
    let title: String
    @Binding var isOn: Bool
    @State private var hover = false
    var body: some View {
        let style = Settings.shared.taskbarStyle
        Button { isOn.toggle() } label: {
            HStack(spacing: 8) {
                if style == .win7 || style == .xp { box(style); Text(title) }
                else {
                    if !title.isEmpty { Text(title); Spacer(minLength: 8) }
                    pill(style)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .accessibilityLabel(title).accessibilityValue(isOn ? L("Ein") : L("Aus"))
    }
    @ViewBuilder private func box(_ style: TaskbarStyle) -> some View {
        if style == .xp, let img = Originals.xp("w_check_\((isOn ? 4 : 0) + (hover ? 1 : 0))") {
            Image(nsImage: img).resizable().interpolation(.none).frame(width: 13, height: 13)
        } else {
            ZStack {
                Rectangle().fill(LinearGradient(colors: [Color(hex: 0xE4E8EC), .white], startPoint: .topLeading, endPoint: .bottomTrailing))
                Rectangle().strokeBorder(Color(hex: hover ? 0x5586A3 : 0x8E8F8F), lineWidth: 1)
                if isOn { Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(Color(hex: style == .xp ? 0x21A121 : 0x31347C)) }
            }
            .frame(width: 13, height: 13)
        }
    }
    private func pill(_ style: TaskbarStyle) -> some View {
        let w: CGFloat = style == .linux ? 36 : 42, h: CGFloat = style == .linux ? 18 : 20
        let outline = style != .linux && !isOn
        return ZStack(alignment: isOn ? .trailing : .leading) {
            Capsule().fill(isOn ? style.accent : Color.primary.opacity(outline ? 0 : 0.18))
            Capsule().strokeBorder(Color.primary.opacity(outline ? 0.6 : 0.15), lineWidth: style == .win10 && outline ? 2 : 1)
            Circle().fill(isOn || style == .linux ? Color.white : Color.primary.opacity(0.75))
                .frame(width: style == .linux ? 16 : (hover ? 14 : 12), height: style == .linux ? 16 : (hover ? 14 : 12))
                .padding(.horizontal, style == .linux ? 1 : 4)
        }
        .frame(width: w, height: h)
        .animation(.easeOut(duration: 0.12), value: isOn)
    }
}

/// Lautstärkeregler, waagerecht oder senkrecht (Windows 7, XP)
struct FlyoutSlider: View {
    @Binding var value: Double
    var vertical = false
    @State private var hover = false

    var body: some View {
        let style = Settings.shared.taskbarStyle
        let t = thumbSize(style), along = vertical ? t.height : t.width
        GeometryReader { g in
            let len = (vertical ? g.size.height : g.size.width) - along
            let p = CGFloat(min(100, max(0, value)) / 100)
            let mid = CGPoint(x: g.size.width / 2, y: g.size.height / 2)
            ZStack {
                track(style, g.size, filled: along / 2 + len * p)
                thumb(style).frame(width: t.width, height: t.height)
                    .position(vertical ? CGPoint(x: mid.x, y: along / 2 + len * (1 - p)) : CGPoint(x: along / 2 + len * p, y: mid.y))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                let raw = vertical ? 1 - (v.location.y - along / 2) / len : ((rightToLeft ? g.size.width - v.location.x : v.location.x) - along / 2) / len
                let n = Double((min(1, max(0, raw)) * 100).rounded())
                if n != value.rounded() { value = n }
            })
        }
        .frame(width: vertical ? 30 : nil, height: vertical ? 130 : 28)
        .onHover { hover = $0 }
        .accessibilityElement().accessibilityLabel(L("Lautstärke")).accessibilityValue(L("\(Int(value)) Prozent"))
        .accessibilityAdjustableAction { d in value = min(100, max(0, value + (d == .increment ? 5 : -5))) }
    }

    private func thumbSize(_ s: TaskbarStyle) -> CGSize {
        switch s {
        case .horizon: return CGSize(width: 26, height: 18)
        case .win11: return CGSize(width: 20, height: 20)
        case .win10: return CGSize(width: 8, height: 24)
        case .win7: return vertical ? CGSize(width: 20, height: 11) : CGSize(width: 11, height: 20)
        case .xp: return vertical ? CGSize(width: 21, height: 11) : CGSize(width: 11, height: 21)
        case .linux: return CGSize(width: 18, height: 18)
        }
    }

    @ViewBuilder private func track(_ s: TaskbarStyle, _ size: CGSize, filled: CGFloat) -> some View {
        switch s {
        case .win7, .xp:
            // Eingelassene Rille ohne Füllfarbe
            RoundedRectangle(cornerRadius: 1).fill(Color(hex: s == .xp ? 0xF0F0EA : 0xE7EAEA))
                .overlay(RoundedRectangle(cornerRadius: 1).strokeBorder(Color(hex: s == .xp ? 0x9D9C99 : 0xB0B0B0), lineWidth: 1))
                .frame(width: vertical ? 4 : size.width, height: vertical ? size.height : 4)
        default:
            let h: CGFloat = s == .win10 ? 2 : (s == .linux ? 5 : (s == .horizon ? 6 : 4))
            ZStack(alignment: vertical ? .bottom : .leading) {
                Capsule().fill(Color.primary.opacity(s == .linux ? 0.16 : 0.40)).frame(width: vertical ? h : size.width, height: vertical ? size.height : h)
                Capsule().fill(s.accent).frame(width: vertical ? h : filled, height: vertical ? filled : h)
            }
            .frame(width: size.width, height: size.height)
        }
    }

    @ViewBuilder private func thumb(_ s: TaskbarStyle) -> some View {
        switch s {
        case .horizon: Capsule().fill(Color.white).shadow(color: .black.opacity(0.28), radius: 3, y: 1)
        case .win11:
            ZStack {
                Circle().fill(Color(white: 0.98)).shadow(color: .black.opacity(0.35), radius: 1.5, y: 0.5)
                Circle().fill(Color.accentColor).frame(width: hover ? 13 : 11, height: hover ? 13 : 11)
            }
        case .win10: RoundedRectangle(cornerRadius: 4).fill(hover ? Color.primary : Color.accentColor)
        case .win7: win7Thumb
        case .xp:
            if let i = Originals.xp(vertical ? "w_thumbv" : "w_thumbh") { Image(nsImage: i).resizable().interpolation(.none) } else { win7Thumb }
        case .linux:
            Circle().fill(Color(hex: 0xFCFCFC)).overlay(Circle().strokeBorder(hover ? s.accent : Color.black.opacity(0.35), lineWidth: 1))
        }
    }
    private var win7Thumb: some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(LinearGradient(colors: hover ? [Color(hex: 0xEAF6FD), Color(hex: 0xA7D9F5)] : [Color(hex: 0xF6F6F6), Color(hex: 0xCFCFCF)], startPoint: .top, endPoint: .bottom))
            .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Color(hex: hover ? 0x3C7FB1 : 0x707070), lineWidth: 1))
    }
}

/// Symbol aus der Microsoft-Schrift (Windows 10/11, falls vorhanden), sonst SF Symbol
struct UISymbol: View {
    let sf: String
    var code: UInt32 = 0
    var size: CGFloat = 14
    var value: Double? = nil
    var body: some View {
        if code != 0, let f = Originals.glyphFont(Settings.shared.taskbarStyle), let u = UnicodeScalar(code) {
            Text(String(Character(u))).font(.custom(f, fixedSize: size * 1.12))
        } else {
            Image(systemName: sf, variableValue: value).font(.system(size: size))
        }
    }
}

/// Signalstärke: grüne Balken (Windows 7, XP) oder Funkwellen
struct SignalGlyph: View {
    let level: Double
    var size: CGFloat = 15
    var body: some View {
        let style = Settings.shared.taskbarStyle
        if style == .win7 || style == .xp {
            let lit = max(1, Int((level * 5).rounded(.up)))
            HStack(alignment: .bottom, spacing: 1.2) {
                ForEach(0..<5, id: \.self) { i in
                    Rectangle().fill(i < lit ? LinearGradient(colors: [Color(hex: 0x8FE36B), Color(hex: 0x2FA50E)], startPoint: .top, endPoint: .bottom)
                                             : LinearGradient(colors: [Color(hex: 0xE4E4E4), Color(hex: 0xC4C4C4)], startPoint: .top, endPoint: .bottom))
                        .overlay(Rectangle().strokeBorder(Color.black.opacity(i < lit ? 0.35 : 0.18), lineWidth: 0.5))
                        .frame(width: size * 0.19, height: size * (0.28 + 0.18 * CGFloat(i)))
                }
            }
            .frame(width: size * 1.3, height: size, alignment: .bottom)
        } else {
            UISymbol(sf: "wifi", code: [0xE872, 0xE873, 0xE874, 0xE701][min(3, Int(level * 4))], size: size, value: level)
        }
    }
}

struct SpeakerGlyph: View {
    let volume: Double, muted: Bool
    var size: CGFloat = 16
    var body: some View {
        let style = Settings.shared.taskbarStyle
        if style == .xp, let i = Originals.xp(muted ? "vol_x" : "vol") {
            Image(nsImage: i).resizable().interpolation(.high).frame(width: size * 1.4, height: size * 1.4)
        } else {
            UISymbol(sf: muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                     code: muted ? 0xE74F : (volume < 1 ? 0xE992 : (volume < 34 ? 0xE993 : (volume < 67 ? 0xE994 : 0xE995))), size: size, value: volume / 100)
        }
    }
}

/// Liste, die erst ab einer gewissen Länge scrollt
struct FlyoutList<Content: View>: View {
    let count: Int
    let rowHeight: CGFloat
    var limit = 7
    @ViewBuilder var content: Content
    var body: some View {
        let xp = Settings.shared.taskbarStyle == .xp
        Group {
            if count > limit { ScrollView { VStack(spacing: xp ? 0 : 2) { content } }.frame(height: CGFloat(limit) * (rowHeight + (xp ? 0 : 2))) }
            else { VStack(spacing: xp ? 0 : 2) { content } }
        }
        .padding(xp ? 2 : 0)
        .background(xp ? Color.white : Color.clear)
        .overlay(Rectangle().strokeBorder(Color(hex: 0x7F9DB9).opacity(xp ? 1 : 0), lineWidth: 1))
    }
}

struct FlyoutDivider: View {
    var body: some View {
        Rectangle().fill(Settings.shared.taskbarStyle == .win7 ? Color(hex: 0xD6E5F5) : Color.primary.opacity(0.13)).frame(height: 1)
    }
}

// MARK: - Netzwerk

struct NetworkFlyout: View {
    @State var bluetooth = false
    @ObservedObject private var net = Connectivity.shared
    var body: some View {
        let style = Settings.shared.taskbarStyle
        FlyoutChrome(title: bluetooth ? L("Bluetooth-Geräte") : (style == .linux ? L("Netzwerke") : L("Drahtlosnetzwerkverbindung")),
                     width: style == .win10 ? 340 : 300, links: links(style)) {
            if bluetooth { BluetoothPage(back: { bluetooth = false }) } else { WiFiPage(back: nil, openBluetooth: { bluetooth = true; net.refreshBluetooth() }) }
        }
    }
    private func links(_ s: TaskbarStyle) -> [FlyoutLink] {
        let pane = bluetooth ? "com.apple.BluetoothSettings" : "com.apple.wifi-settings-extension"
        let title: String
        switch s {
        case .win7: title = bluetooth ? L("Bluetooth-Einstellungen öffnen") : L("Netzwerk- und Freigabecenter öffnen")
        case .win10: title = bluetooth ? L("Bluetooth-Einstellungen") : L("Netzwerk- und Interneteinstellungen")
        default: title = L("Einstellungen")
        }
        return [FlyoutLink(title: title) { SystemActions.openSettings(pane); FlyoutController.shared.close() }]
    }
}

// MARK: - Lautstärke

struct VolumeFlyout: View {
    @ObservedObject private var net = Connectivity.shared
    @ObservedObject private var audio = AudioOutputs.shared
    @State var devices = false
    private var volume: Binding<Double> { Binding(get: { net.muted ? 0 : net.volume }, set: { net.setVolume($0) }) }
    private func settings() { SystemActions.openSettings("com.apple.Sound-Settings.extension"); FlyoutController.shared.close() }

    var body: some View {
        let style = Settings.shared.taskbarStyle
        Group {
            switch style {
            case .win7:
                FlyoutChrome(width: devices ? 250 : 130, links: [FlyoutLink(title: devices ? L("Toneinstellungen") : L("Mixer")) { devices ? settings() : (devices = true) }]) {
                    HStack(alignment: .top, spacing: 16) {
                        VStack(spacing: 10) {
                            Button { devices.toggle() } label: { deviceIcon.font(.system(size: 26)).foregroundStyle(Color(hex: 0x4B5A6A)).frame(height: 34) }
                                .buttonStyle(.plain).help(L("Ausgabegerät: \(audio.currentName ?? "–")"))
                            FlyoutSlider(value: volume, vertical: true)
                            Text(verbatim: "\(Int(volume.wrappedValue))").foregroundStyle(.secondary)
                            Button { net.toggleMute() } label: { SpeakerGlyph(volume: net.volume, muted: net.muted, size: 15).foregroundStyle(net.muted ? Color.red : Color(hex: 0x1E5AA8)).frame(width: 28, height: 22) }
                                .buttonStyle(FlyoutIconStyle()).help(net.muted ? L("Ton einschalten") : L("Stummschalten"))
                        }
                        .frame(maxWidth: devices ? nil : .infinity)
                        if devices { VStack(alignment: .leading, spacing: 6) { Text(L("Ausgabegerät")).foregroundStyle(Color(hex: 0x003399)); deviceList } }
                    }
                }
            case .xp:
                FlyoutChrome(title: L("Lautstärke"), width: devices ? 260 : 130, links: devices ? [FlyoutLink(title: L("Einstellungen"), action: settings)] : []) {
                    HStack(alignment: .top, spacing: 14) {
                        VStack(spacing: 10) {
                            FlyoutSlider(value: volume, vertical: true)
                            FlyoutToggle(title: L("Ton aus"), isOn: Binding(get: { net.muted }, set: { _ in net.toggleMute() }))
                            if !devices { Button(L("Geräte …")) { devices = true }.buttonStyle(FlyoutButtonStyle()) }
                        }
                        .frame(maxWidth: devices ? nil : .infinity)
                        if devices { VStack(alignment: .leading, spacing: 6) { Text(L("Ausgabegerät:")); deviceList } }
                    }
                }
            case .linux:
                FlyoutChrome(title: L("Audiolautstärke"), width: 320, links: [FlyoutLink(title: L("Einstellungen"), action: settings)]) {
                    VStack(alignment: .leading, spacing: 10) { deviceList; FlyoutDivider(); sliderRow }
                }
            default:
                // Windows 10: Gerätename zum Aufklappen, darunter der Regler
                FlyoutChrome(width: 340) {
                    VStack(alignment: .leading, spacing: 8) {
                        if devices {
                            Text(L("Wiedergabegerät auswählen")).foregroundStyle(.secondary)
                            deviceList
                            FlyoutDivider()
                        }
                        Button { withAnimation(.easeOut(duration: 0.12)) { devices.toggle() } } label: {
                            HStack { Text(audio.currentName ?? L("Lautsprecher")).font(.ui(size: 14)); Spacer(); UISymbol(sf: devices ? "chevron.down" : "chevron.up", code: devices ? 0xE70D : 0xE70E, size: 10) }
                        }
                        .buttonStyle(FlyoutRowStyle(height: 30))
                        sliderRow
                    }
                }
            }
        }
        .onAppear { audio.refresh() }
    }

    private var deviceIcon: some View { Image(systemName: audio.devices.first { $0.id == audio.current }?.symbol ?? "hifispeaker.fill") }

    private var sliderRow: some View {
        HStack(spacing: 12) {
            Button { net.toggleMute() } label: { SpeakerGlyph(volume: net.volume, muted: net.muted, size: 18).frame(width: 34, height: 30) }
                .buttonStyle(FlyoutIconStyle()).help(net.muted ? L("Ton einschalten") : L("Stummschalten"))
            FlyoutSlider(value: volume)
            Text(verbatim: "\(Int(volume.wrappedValue))").font(.ui(size: Settings.shared.taskbarStyle == .win10 ? 20 : 12)).frame(width: 36, alignment: .trailing)
        }
    }

    private var deviceList: some View { DeviceList() }
}

/// Ausgabegeräte zum Umschalten
struct DeviceList: View {
    @ObservedObject private var audio = AudioOutputs.shared
    var body: some View {
        FlyoutList(count: audio.devices.count, rowHeight: 30, limit: 8) {
            ForEach(audio.devices) { d in
                Button { audio.select(d) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: d.symbol).frame(width: 20)
                        Text(d.name).lineLimit(1)
                        Spacer(minLength: 0)
                        if d.id == audio.current { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)) }
                    }
                }
                .buttonStyle(FlyoutRowStyle(selected: d.id == audio.current, height: 30))
            }
            if audio.devices.isEmpty { Text(L("Keine Ausgabegeräte gefunden")).foregroundStyle(.secondary).padding(8) }
        }
    }
}

struct FlyoutIconStyle: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View { Face(c: c) }
    private struct Face: View {
        let c: Configuration
        @State private var hover = false
        var body: some View {
            let s = Settings.shared.taskbarStyle
            c.label.background(RoundedRectangle(cornerRadius: s == .win10 ? 0 : 3)
                .fill(s == .win7 || s == .xp ? Color(hex: 0xCFE4FA).opacity(hover ? 1 : 0) : Color.primary.opacity(c.isPressed ? 0.05 : (hover ? 0.10 : 0))))
                .contentShape(Rectangle()).onHover { hover = $0 }
        }
    }
}

// MARK: - Akku

struct PowerFlyout: View {
    let battery: BatteryInfo
    private var status: String { battery.charging ? L("Netzbetrieb, wird aufgeladen") : L("Akkubetrieb") }
    var body: some View {
        let style = Settings.shared.taskbarStyle
        let open = { SystemActions.openSettings("com.apple.Battery-Settings.extension"); FlyoutController.shared.close() }
        FlyoutChrome(title: style == .xp ? L("Energieanzeige") : L("Akku und Energie"), width: style == .win10 ? 320 : 250,
                     links: [FlyoutLink(title: style == .win7 ? L("Weitere Energieoptionen") : (style == .win10 ? L("Akkueinstellungen") : L("Einstellungen")), action: open)]) {
            HStack(spacing: 14) {
                icon(style)
                VStack(alignment: .leading, spacing: 3) {
                    if style == .win10 || style == .linux {
                        Text(L("\(battery.percent) %")).font(.ui(size: style == .win10 ? 26 : 18))
                        Text(status).foregroundStyle(.secondary)
                    } else {
                        Text(L("\(battery.percent) % verfügbar")).font(.ui(size: 13, weight: style == .xp ? .bold : .regular))
                        Text("(\(status))").font(.ui(size: 11)).foregroundStyle(.secondary)
                    }
                    if style != .win10 { bar(style) }
                }
                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder private func icon(_ s: TaskbarStyle) -> some View {
        let p = Double(min(100, max(0, battery.percent))) / 100
        if s == .win7, let i = Originals.win7("big_\(Int((p * 9).rounded()))") {
            Image(nsImage: i).resizable().interpolation(.high).frame(width: 40, height: 40)
        } else if s == .win10 {
            let n = UInt32((p * 10).rounded())
            UISymbol(sf: battery.symbol, code: battery.charging ? (n == 10 ? 0xEA93 : (n == 9 ? 0xE83E : 0xE85A + n)) : (n == 10 ? 0xE83F : 0xE850 + n), size: 38)
        } else {
            Image(systemName: battery.symbol).font(.system(size: 28)).foregroundStyle(s == .linux ? Color.primary : Color(hex: 0x3A9A1E))
        }
    }
    private func bar(_ s: TaskbarStyle) -> some View {
        let p = CGFloat(min(100, max(0, battery.percent))) / 100
        let color = battery.percent <= 15 && !battery.charging ? Color.red : (s == .linux ? s.accent : Color(hex: 0x2DB82D))
        return ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2).fill(s == .linux ? Color.primary.opacity(0.15) : Color(hex: 0xE6E6E6))
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 140 * p)
            if s != .linux {
                LinearGradient(colors: [.white.opacity(0.65), .white.opacity(0.1), .clear], startPoint: .top, endPoint: .bottom)
                RoundedRectangle(cornerRadius: 2).strokeBorder(Color(hex: 0x8A8A8A), lineWidth: 1)
            }
        }
        .frame(width: 140, height: s == .linux ? 6 : 11).padding(.top, 4)
    }
}

// MARK: - Uhr und Kalender

struct ClockFlyout: View {
    private var long: String { localDate("EEEEdMMMMyyyy", Date()) }
    private func openCalendar() {
        if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") { TaskbarModel.shared.launch(u) }
        FlyoutController.shared.close()
    }
    private func openClock() { SystemActions.openSettings("com.apple.Date-Time-Settings.extension"); FlyoutController.shared.close() }

    var body: some View {
        let style = Settings.shared.taskbarStyle
        let cal = FlyoutLink(title: L("Kalender öffnen"), action: openCalendar)
        switch style {
        case .win11, .horizon:
            FlyoutChrome(width: 320, links: [cal]) {
                VStack(alignment: .leading, spacing: 12) { Text(long).font(.ui(size: 14, weight: .semibold)); FlyoutDivider(); MonthGrid() }
            }
        case .win10:
            FlyoutChrome(width: 340, padding: 18, links: [cal]) {
                VStack(alignment: .leading, spacing: 6) {
                    TimelineView(.periodic(from: .now, by: 1)) { t in
                        Text(localDate("jmmss", t.date))
                            .font(.ui(size: 42)).monospacedDigit()
                    }
                    Text(long).font(.ui(size: 14)).foregroundStyle(style.linkColor)
                    FlyoutDivider().padding(.vertical, 10)
                    MonthGrid()
                }
            }
        case .win7:
            FlyoutChrome(width: 350, links: [cal, FlyoutLink(title: L("Datum und Uhrzeit ändern …"), action: openClock)]) {
                VStack(spacing: 12) {
                    Text(long)
                    HStack(alignment: .top, spacing: 22) { MonthGrid().frame(width: 180); clock(118).padding(.top, 8) }
                }
            }
        case .xp:
            FlyoutChrome(title: L("Eigenschaften von Datum und Uhrzeit"), width: 390, links: [cal, FlyoutLink(title: L("Einstellungen"), action: openClock)]) {
                HStack(alignment: .top, spacing: 12) {
                    XPGroup(title: L("Datum")) { MonthGrid().frame(width: 186) }
                    XPGroup(title: L("Uhrzeit")) { clock(124).frame(maxWidth: .infinity) }
                }
            }
        case .linux:
            FlyoutChrome(title: long, width: 320, links: [cal]) { MonthGrid() }
        }
    }

    private func clock(_ size: CGFloat) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { t in
            VStack(spacing: 10) {
                AnalogClock(date: t.date).frame(width: size, height: size)
                Text(localDate("jmmss", t.date)).monospacedDigit()
                    .padding(.horizontal, Settings.shared.taskbarStyle == .xp ? 18 : 0).padding(.vertical, 2)
                    .background(Settings.shared.taskbarStyle == .xp ? Color.white : .clear)
                    .overlay(Rectangle().strokeBorder(Color(hex: 0x7F9DB9).opacity(Settings.shared.taskbarStyle == .xp ? 1 : 0), lineWidth: 1))
            }
        }
    }
}

private struct XPGroup<C: View>: View {
    let title: String
    @ViewBuilder var content: C
    var body: some View {
        content.padding(10).padding(.top, 6)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color(hex: 0xD0D0BF), lineWidth: 1))
            .overlay(alignment: .topLeading) {
                Text(title).foregroundStyle(Color(hex: 0x0046D5)).padding(.horizontal, 3).background(Color(hex: 0xECE9D8)).offset(x: 8, y: -8)
            }
            .padding(.top, 8)
    }
}

/// Zeigeruhr wie in Windows 7 bzw. XP
struct AnalogClock: View {
    let date: Date
    var body: some View {
        let xp = Settings.shared.taskbarStyle == .xp
        Canvas { ctx, size in
            let r = min(size.width, size.height) / 2, c = CGPoint(x: size.width / 2, y: size.height / 2)
            func at(_ turn: Double, _ len: CGFloat) -> CGPoint {
                let a = turn * 2 * .pi - .pi / 2
                return CGPoint(x: c.x + CoreGraphics.cos(a) * len, y: c.y + CoreGraphics.sin(a) * len)
            }
            let face = Path(ellipseIn: CGRect(x: c.x - r + 1, y: c.y - r + 1, width: 2 * r - 2, height: 2 * r - 2))
            if !xp {
                ctx.fill(face, with: .radialGradient(Gradient(colors: [.white, Color(hex: 0xE6EEF7), Color(hex: 0xB9CBE0)]), center: CGPoint(x: c.x, y: c.y - r * 0.2), startRadius: 0, endRadius: r * 1.15))
                ctx.stroke(face, with: .linearGradient(Gradient(colors: [Color(hex: 0x9FB4CC), Color(hex: 0x4C6787)]), startPoint: CGPoint(x: c.x, y: 0), endPoint: CGPoint(x: c.x, y: size.height)), lineWidth: 2)
            }
            for i in 0..<60 {
                let big = i % 5 == 0, t = Double(i) / 60
                if xp {
                    let p = at(t, r * 0.90), s: CGFloat = big ? 5 : 2
                    ctx.fill(Path(CGRect(x: p.x - s / 2, y: p.y - s / 2, width: s, height: s)), with: .color(big ? Color(hex: 0x3D6FC9) : Color(hex: 0x9AA8C0)))
                } else if big {
                    var l = Path(); l.move(to: at(t, r * 0.88)); l.addLine(to: at(t, r * (i % 15 == 0 ? 0.72 : 0.79)))
                    ctx.stroke(l, with: .color(Color(hex: 0x35506E)), lineWidth: i % 15 == 0 ? 2.2 : 1.2)
                }
            }
            let k = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
            let s = Double(k.second ?? 0) / 60, m = (Double(k.minute ?? 0) + s) / 60, h = (Double((k.hour ?? 0) % 12) + m) / 12
            func hand(_ t: Double, _ len: CGFloat, _ w: CGFloat, _ color: Color) {
                var l = Path(); l.move(to: at(t + 0.5, r * 0.12)); l.addLine(to: at(t, r * len))
                ctx.stroke(l, with: .color(color), style: StrokeStyle(lineWidth: w, lineCap: .round))
            }
            hand(h, 0.48, 3.6, Color(hex: xp ? 0x1B4FA8 : 0x1F3552))
            hand(m, 0.72, 2.6, Color(hex: xp ? 0x1B4FA8 : 0x1F3552))
            hand(s, 0.80, 1, Color(hex: xp ? 0x444444 : 0x3A78B5))
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 2.5, y: c.y - 2.5, width: 5, height: 5)), with: .color(Color(hex: 0x1F3552)))
        }
    }
}

/// Monatskalender zum Blättern
struct MonthGrid: View {
    @State private var offset = 0
    @State private var picked: Date?

    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.locale = appLocale; c.firstWeekday = Calendar.current.firstWeekday; return c }

    var body: some View {
        let style = Settings.shared.taskbarStyle, c = cal
        let month = c.date(byAdding: .month, value: offset, to: c.dateInterval(of: .month, for: Date())!.start)!
        let lead = (c.component(.weekday, from: month) - c.firstWeekday + 7) % 7
        let first = c.date(byAdding: .day, value: -lead, to: month)!
        let small = style == .win7 || style == .xp
        // Deutsch hat zwei Buchstaben, lange Kürzel (Arabisch) passen nicht in die Spalte
        let short = c.shortStandaloneWeekdaySymbols, days = short.contains { $0.count > 4 } ? c.veryShortStandaloneWeekdaySymbols : short
        VStack(spacing: small ? 4 : 8) {
            header(style, localDate("LLLLyyyy", month))
            LazyGrid(rows: 7) { row in
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { col in
                        if row == 0 {
                            Text(days[(c.firstWeekday - 1 + col) % 7])
                                .font(.ui(size: small ? 11 : 12, weight: style == .win10 || style == .win11 ? .semibold : .regular))
                                .foregroundStyle(style == .xp ? Color(hex: 0x7A96DF) : (style == .linux ? Color.secondary : Color.primary))
                                .frame(maxWidth: .infinity).frame(height: small ? 18 : 30)
                        } else {
                            let d = c.date(byAdding: .day, value: (row - 1) * 7 + col, to: first)!
                            DayCell(style: style, text: "\(c.component(.day, from: d))", today: c.isDateInToday(d),
                                    inMonth: c.isDate(d, equalTo: month, toGranularity: .month), picked: picked.map { c.isDate($0, inSameDayAs: d) } ?? false) { picked = d }
                        }
                    }
                }
                .overlay(Rectangle().fill(Color(hex: 0xA0A0A0)).frame(height: style == .xp && row == 0 ? 1 : 0), alignment: .bottom)
            }
        }
        .background(style == .xp ? Color.white : .clear)
        .overlay(Rectangle().strokeBorder(Color(hex: 0x7F9DB9).opacity(style == .xp ? 1 : 0), lineWidth: 1))
    }

    private func header(_ style: TaskbarStyle, _ title: String) -> some View {
        HStack {
            if style == .win7 || style == .xp {
                arrow("arrowtriangle.left.fill", -1, style); Spacer()
                Button { offset = 0 } label: { Text(title).font(.ui(size: 12, weight: style == .xp ? .bold : .regular)) }.buttonStyle(.plain)
                Spacer(); arrow("arrowtriangle.right.fill", 1, style)
            } else {
                Button { offset = 0 } label: { Text(title).font(.ui(size: 14, weight: style == .win10 ? .regular : .semibold)) }.buttonStyle(.plain).help(L("Zum aktuellen Monat"))
                Spacer()
                arrow(style == .linux ? "chevron.left" : "chevron.up", -1, style); arrow(style == .linux ? "chevron.right" : "chevron.down", 1, style)
            }
        }
        .foregroundStyle(style == .xp ? Color.white : Color.primary)
        .padding(.horizontal, style == .xp ? 4 : 2).frame(height: style == .xp ? 24 : nil)
        .background(style == .xp ? Color(hex: 0x7A96DF) : .clear)
    }
    private func arrow(_ sf: String, _ step: Int, _ style: TaskbarStyle) -> some View {
        let small = style == .win7 || style == .xp
        return Button { offset += step } label: { Image(systemName: sf).flipsForRightToLeftLayoutDirection(true).font(.system(size: small ? 8 : 12)).frame(width: small ? 18 : 28, height: small ? 18 : 26) }
            .buttonStyle(FlyoutIconStyle()).help(step < 0 ? L("Voriger Monat") : L("Nächster Monat"))
    }
}

private struct LazyGrid<Row: View>: View {
    let rows: Int
    @ViewBuilder let row: (Int) -> Row
    var body: some View { VStack(spacing: 0) { ForEach(0..<rows, id: \.self) { row($0) } } }
}

private struct DayCell: View {
    let style: TaskbarStyle, text: String, today: Bool, inMonth: Bool, picked: Bool
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        let small = style == .win7 || style == .xp
        Button(action: action) {
            Text(text).font(.ui(size: small ? 11 : 13))
                .foregroundStyle(today && (style == .win11 || style.followsMac || style == .win10 || style == .linux) || (style == .xp && (picked)) ? Color.white : Color.primary.opacity(inMonth ? 1 : 0.38))
                .frame(maxWidth: .infinity).frame(height: small ? 19 : 36)
                .background { mark }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
    }
    @ViewBuilder private var mark: some View {
        switch style {
        case .win11, .horizon:
            Circle().fill(today ? Color.accentColor : Color.primary.opacity(hover ? 0.08 : 0)).overlay(Circle().strokeBorder(Color.accentColor.opacity(picked && !today ? 1 : 0), lineWidth: 1)).padding(2)
        case .win10:
            Rectangle().fill(today ? Color.accentColor : .clear).overlay(Rectangle().strokeBorder(picked ? Color.accentColor : Color.primary.opacity(hover ? 0.45 : 0), lineWidth: 2)).padding(1)
        case .win7:
            if today || picked || hover {
                RoundedRectangle(cornerRadius: 2).fill(Color(hex: today || picked ? 0xD5E8FC : 0xEEF6FF)).overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Color(hex: today ? 0x0066CC : 0x9CC5EE), lineWidth: 1))
            }
        case .xp:
            ZStack { if picked { Rectangle().fill(Color(hex: 0x316AC5)) }; if today { Ellipse().strokeBorder(Color.red, lineWidth: 1.2) } }
        case .linux:
            RoundedRectangle(cornerRadius: 3).fill(today ? style.accent : style.accent.opacity(hover || picked ? 0.25 : 0)).padding(1)
        }
    }
}
