import AppKit
import SwiftUI

/// Aussehen der Taskleiste im Stil verschiedener Systeme. Nachempfunden – ohne Original-Logos oder -Grafiken.
enum TaskbarStyle: String, CaseIterable, Identifiable {
    case win11, win10, win7, xp, linux, horizon
    var id: String { rawValue }

    var label: String {
        switch self {
        case .win11: return "Windows 11"
        case .win10: return "Windows 10"
        case .win7: return "Windows 7"
        case .xp: return "Windows XP"
        case .linux: return L("Linux (KDE-Stil)")
        case .horizon: return L("Horizont (Apple-Stil)")
        }
    }

    /// Nur Windows 11 zentriert die Symbole – die älteren Stile hatten sie links.
    var forcesLeft: Bool { self != .win11 && self != .horizon }

    /// Ordner sind dort von Haus aus blau
    var blueFolders: Bool { self == .linux || followsMac }
    /// Welche Suche es in der Leiste des Originals gibt. Windows 7, XP und die übrigen suchen nur im Startmenü.
    var searchOptions: [SearchStyle] {
        switch self {
        case .win11: return [.icon, .label, .box]
        case .win10: return [.icon, .box]
        case .win7, .xp, .linux, .horizon: return []
        }
    }
    /// So wie frisch installiert; nil = keine Suche
    var defaultSearch: SearchStyle? { self == .win11 ? .label : self == .win10 ? .box : nil }
    /// Kein Windows-Stil: Hell oder Dunkel bleibt, wie es in macOS eingestellt ist
    var followsMac: Bool { self == .horizon }

    /// XP und 7 haben immer eine farbige, dunkle Leiste – Schrift und Symbole sind dort hell.
    var forcedScheme: ColorScheme? {
        switch self {
        case .xp, .win7: return .dark
        default: return nil
        }
    }

    /// Ecken des Startmenüs
    var menuCornerRadius: CGFloat {
        switch self {
        case .win11: return 12
        case .win10: return 0
        case .win7: return 8
        case .xp: return 7
        case .linux: return 5
        case .horizon: return Horizon.panelRadius
        }
    }

    var cornerRadius: CGFloat {
        switch self {
        case .win11: return 6
        case .win10: return 0
        case .win7: return 4
        case .xp: return 3
        case .linux: return 3
        case .horizon: return 12
        }
    }
}

private let xpBlueTop = Color(red: 0.24, green: 0.50, blue: 0.96)
private let xpBlue = Color(red: 0.13, green: 0.36, blue: 0.87)
private let xpBlueBottom = Color(red: 0.09, green: 0.27, blue: 0.74)

// MARK: - Hintergrund

struct StyledTaskbarBackground: View {
    var allowMica: Bool
    @ObservedObject private var settings = Settings.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        switch settings.taskbarStyle {
        case .win11 where settings.glass:
            GlassBar()
        case .win11:
            ZStack {
                TaskbarBackground(allowMica: allowMica)
                ThemeTint()
                Rectangle().fill(Color.primary.opacity(0.03))
            }
        case .win10:
            // Fast deckend, flach, ohne Rundungen
            ZStack {
                VisualEffect(material: .hudWindow)
                (dark ? Color(white: 0.11).opacity(0.90) : Color(white: 0.92).opacity(0.90))
            }
        case .win7:
            // „Aero“-Glas: durchscheinend und unscharf, leicht getönt, mit Glanzkante oben
            ZStack {
                AeroGlass(tint: Color(red: 0.20, green: 0.40, blue: 0.62), strength: 1.5)
                // links bei der Startkugel etwas dunkler
                HStack(spacing: 0) {
                    LinearGradient(colors: [Color(red: 0.02, green: 0.12, blue: 0.26).opacity(0.50), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 420)
                    Spacer(minLength: 0)
                }
                VStack(spacing: 0) {
                    Rectangle().fill(Color(red: 0.03, green: 0.10, blue: 0.18).opacity(0.80)).frame(height: 1)
                    Rectangle().fill(Color.white.opacity(0.38)).frame(height: 1)
                    Spacer()
                }
            }
        case .xp:
            // „Luna“-Blau mit heller Kante oben
            if let bar = Originals.xp("bar") { Image(nsImage: bar).resizable().interpolation(.high) }
            else { ZStack {
                LinearGradient(stops: [.init(color: xpBlueTop, location: 0), .init(color: xpBlue, location: 0.12),
                                       .init(color: xpBlue, location: 0.8), .init(color: xpBlueBottom, location: 1)],
                               startPoint: .top, endPoint: .bottom)
                VStack(spacing: 0) {
                    Rectangle().fill(Color(red: 0.55, green: 0.72, blue: 1.0)).frame(height: 1)
                    Spacer()
                }
            } }
        case .horizon: EmptyView()   // eigene Leiste, siehe Horizon.swift
        case .linux:
            // Flaches Panel wie KDE Plasma (Breeze)
            ZStack {
                (dark ? Color(red: 0.13, green: 0.14, blue: 0.16) : Color(red: 0.94, green: 0.95, blue: 0.96)).opacity(0.97)
                VStack { Rectangle().fill(dark ? Color.white.opacity(0.10) : Color.black.opacity(0.14)).frame(height: 1); Spacer() }
            }
        }
    }
}

/// XP: hellblauer Infobereich rechts
struct StyledTrayBackground: View {
    @ObservedObject private var settings = Settings.shared
    var body: some View {
        if settings.taskbarStyle == .xp, let tray = Originals.xp("tray") {
            Image(nsImage: tray).resizable(capInsets: EdgeInsets(top: 8, leading: 10, bottom: 8, trailing: 4)).interpolation(.high)
        } else if settings.taskbarStyle == .xp {
            ZStack(alignment: .leading) {
                LinearGradient(colors: [Color(red: 0.06, green: 0.58, blue: 0.95), Color(red: 0.04, green: 0.46, blue: 0.85)],
                               startPoint: .top, endPoint: .bottom)
                Rectangle().fill(Color(red: 0.03, green: 0.25, blue: 0.62)).frame(width: 1)
            }
        }
    }
}

/// Aero-Glas wie bei Windows 7: dünne Unschärfe, leichte Tönung, Glanz und schräge Lichtstreifen
struct AeroGlass: View {
    var tint = Color(red: 0.32, green: 0.56, blue: 0.80)
    /// Stärke der Tönung
    var strength = 1.0
    @ObservedObject private var settings = Settings.shared
    var body: some View {
        // 0 = kräftiges Glas, 1 = leichte Unschärfe
        let t = settings.aeroTransparency
        ZStack {
            ThinBlur().opacity(1 - 0.5 * t)
            LinearGradient(colors: [tint.opacity(min(1, 0.30 * strength * (1 - 0.65 * t))), tint.opacity(min(1, 0.16 * strength * strength * (1 - 0.65 * t)))], startPoint: .top, endPoint: .bottom)
            GeometryReader { g in
                ZStack {
                    ForEach(0..<6, id: \.self) { i in
                        Rectangle()
                            .fill(LinearGradient(colors: [.white.opacity(0), .white.opacity(i % 2 == 0 ? 0.07 : 0.045), .white.opacity(0)],
                                                 startPoint: .leading, endPoint: .trailing))
                            .frame(width: CGFloat(40 + (i * 37) % 70), height: max(g.size.height, 600) * 2)
                            .rotationEffect(.degrees(28))
                            .position(x: g.size.width * CGFloat(i) / 5.5 + 30, y: g.size.height / 2)
                    }
                }
            }
            .clipped()
            LinearGradient(colors: [.white.opacity(0.20), .white.opacity(0.03), .clear], startPoint: .top, endPoint: .center)
        }
    }
}

/// Dünne, dunkle Unschärfe hinter dem Fenster – deutlich durchsichtiger als `.hudWindow`
struct ThinBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .fullScreenUI
        v.blendingMode = .behindWindow
        v.state = .active
        v.appearance = NSAppearance(named: .darkAqua)
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

// MARK: - Startknopf

struct StyledStartButton: View {
    let iconSize: CGFloat
    let buttonSize: CGFloat
    let open: Bool
    let action: () -> Void
    @ObservedObject private var settings = Settings.shared
    @State private var hover = false
    private var logos: Bool { settings.originalLogos }

    var body: some View {
        switch settings.taskbarStyle {
        case .win11:
            Button(action: action) {
                if logos { if OriginalLogo.win11.image != nil { OriginalLogo.win11.view(size: iconSize * 0.72) } else { Win11Logo(size: iconSize * 0.78) } } else { StartLogo(size: iconSize * 0.8) }
            }
                .buttonStyle(HoverButtonStyle(themed: true, width: buttonSize, height: buttonSize, active: open))
        case .win10:
            Button(action: action) {
                if logos { if OriginalLogo.win10.image != nil { OriginalLogo.win10.view(size: iconSize * 0.66, tint: hover || open ? .accentColor : .primary) } else { Win10Logo(size: iconSize * 0.72, color: hover || open ? .accentColor : .primary) } }
                else { GridGlyph(size: iconSize * 0.5, color: hover || open ? .accentColor : .primary) }
            }
                .buttonStyle(HoverButtonStyle(themed: true, width: buttonSize + 6, height: taskbarHeight, active: open))
                .onHover { hover = $0 }
        case .win7:
            Button(action: action) {
                if logos, let orb = OriginalOrb.image(open ? 2 : (hover ? 1 : 0)) {
                    // Die Grafik hat rundum etwas Rand für das Leuchten
                    Image(nsImage: orb).resizable().interpolation(.high)
                        .frame(width: taskbarHeight * 1.55, height: taskbarHeight * 1.55)
                        .frame(width: taskbarHeight * 1.45, height: taskbarHeight)
                        .contentShape(Rectangle())
                } else {
                    StartOrb(size: taskbarHeight - 3, glow: hover || open, flag: logos)
                        .frame(width: taskbarHeight * 1.45, height: taskbarHeight)
                }
            }
                .buttonStyle(.plain)
                .onHover { hover = $0 }
        case .xp:
            Button(action: action) { XPStartButton(height: taskbarHeight, pressed: open, hover: hover, flag: logos) }
                .buttonStyle(.plain)
                .onHover { hover = $0 }
        case .horizon: EmptyView()
        case .linux:
            Button(action: action) {
                ZStack {
                    if logos, OriginalLogo.kde.image != nil {
                        OriginalLogo.kde.view(size: iconSize * 0.92)
                    } else {
                        Circle().fill(logos ? Color(red: 0.11, green: 0.60, blue: 0.95) : Color.accentColor)
                        if logos { KDELogo(size: iconSize * 0.70) } else { GridGlyph(size: iconSize * 0.38, color: .white) }
                    }
                }
                .frame(width: logos ? iconSize * 0.92 : iconSize * 0.75, height: logos ? iconSize * 0.92 : iconSize * 0.75)
            }
            .buttonStyle(HoverButtonStyle(themed: true, width: buttonSize, height: buttonSize, active: open))
        }
    }
}

/// Eigenes 3 × 3-Raster (kein Windows-Logo)
struct GridGlyph: View {
    let size: CGFloat
    var color: Color = .white
    var body: some View {
        let tile = size * 0.28, gap = size * 0.08
        VStack(spacing: gap) {
            ForEach(0..<3, id: \.self) { _ in
                HStack(spacing: gap) {
                    ForEach(0..<3, id: \.self) { _ in Rectangle().fill(color).frame(width: tile, height: tile) }
                }
            }
        }
        .frame(width: size, height: size)
    }
}

/// Runde, gläserne Startkugel im Stil von Windows 7
struct StartOrb: View {
    let size: CGFloat
    let glow: Bool
    var flag = false
    var body: some View {
        ZStack {
            Circle().fill(RadialGradient(colors: [Color(red: 0.35, green: 0.75, blue: 1.0), Color(red: 0.05, green: 0.25, blue: 0.55)],
                                         center: UnitPoint(x: 0.5, y: 0.75), startRadius: 0, endRadius: size * 0.6))
            if glow {
                Circle().fill(RadialGradient(colors: [Color(red: 0.6, green: 0.9, blue: 1.0).opacity(0.7), .clear],
                                             center: .center, startRadius: 0, endRadius: size * 0.55))
            }
            if flag { if OriginalLogo.xp.image != nil { OriginalLogo.xp.view(size: size * 0.56) } else { WavingFlagLogo(size: size * 0.56) } }
            else { GridGlyph(size: size * 0.42, color: .white).shadow(color: .black.opacity(0.4), radius: 1) }
            // Glanz auf der oberen Hälfte
            Ellipse().fill(LinearGradient(colors: [.white.opacity(0.65), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom))
                .frame(width: size * 0.8, height: size * 0.48)
                .offset(y: -size * 0.2)
            Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.7), .black.opacity(0.5)], startPoint: .top, endPoint: .bottom),
                                  lineWidth: 1.2)
        }
        .frame(width: size, height: size)
        .shadow(color: glow ? Color(red: 0.4, green: 0.8, blue: 1).opacity(0.8) : .black.opacity(0.4), radius: glow ? 6 : 2)
    }
}

/// Grüner „start“-Knopf im Stil von Windows XP
struct XPStartButton: View {
    let height: CGFloat
    let pressed: Bool
    let hover: Bool
    var flag = false
    private var original: NSImage? { flag ? Originals.xp("start_\(pressed ? 2 : (hover ? 1 : 0))") : nil }
    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 0,
                                           bottomTrailingRadius: height * 0.45, topTrailingRadius: height * 0.45, style: .continuous)
        HStack(spacing: height * 0.16) {
            if flag { if OriginalLogo.xp.image != nil { OriginalLogo.xp.view(size: height * 0.58).shadow(color: .black.opacity(0.35), radius: 1, x: 1, y: 1) } else { WavingFlagLogo(size: height * 0.62) } }
            else { GridGlyph(size: height * 0.42, color: .white).shadow(color: .black.opacity(0.4), radius: 1, x: 1, y: 1) }
            Text("start")
                .font(.system(size: height * 0.42, weight: .heavy).italic())
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.5), radius: 0.5, x: 1, y: 1)
        }
        .padding(.leading, height * 0.28).padding(.trailing, height * 0.55)
        .frame(height: height)
        .background(original == nil ? nil : Image(nsImage: original!).resizable().interpolation(.high))
        .background(original != nil ? nil :
            shape.fill(LinearGradient(stops: [
                .init(color: Color(red: 0.45, green: 0.78, blue: 0.40), location: 0),
                .init(color: pressed ? Color(red: 0.16, green: 0.45, blue: 0.14) : Color(red: 0.22, green: 0.60, blue: 0.20), location: 0.18),
                .init(color: pressed ? Color(red: 0.13, green: 0.38, blue: 0.11) : Color(red: 0.20, green: 0.55, blue: 0.18), location: 0.85),
                .init(color: Color(red: 0.12, green: 0.36, blue: 0.10), location: 1)], startPoint: .top, endPoint: .bottom))
        )
        .overlay(shape.fill(Color.white.opacity(original == nil && hover && !pressed ? 0.10 : 0)))
        .shadow(color: .black.opacity(original == nil ? 0.35 : 0), radius: 2, x: 2)
    }
}

// MARK: - App-Knöpfe

/// Hintergrund eines Taskleisten-Knopfs je nach Stil (Hover, aktiv, laufend)
struct StyledButtonBackground: View {
    let style: TaskbarStyle
    let hovering: Bool
    let active: Bool
    let pressed: Bool
    var running = false

    var body: some View {
        let r = style.cornerRadius
        let shape = RoundedRectangle(cornerRadius: r, style: .continuous)
        switch style {
        case .win11 where Settings.shared.glass:
            GlassChip(radius: 10, strength: pressed ? 0.7 : 1).opacity(pressed || hovering || active ? 1 : 0)
                .animation(.easeOut(duration: 0.15), value: hovering || active)
        case .win11:
            shape.fill(Color.primary.opacity(pressed ? 0.06 : (hovering || active ? 0.09 : 0)))
                .overlay(shape.strokeBorder(Color.primary.opacity(hovering || active ? 0.07 : 0), lineWidth: 0.5))
        case .win10:
            Rectangle().fill(Color.primary.opacity(pressed ? 0.06 : (active ? 0.14 : (hovering ? 0.10 : 0))))
        case .win7:
            // Über die volle Höhe: dunkle Außenlinie, helle Innenkante, Glasverlauf von oben links.
            // Laufende Apps haben den Rahmen, die aktive leuchtet heller.
            if running || hovering || active, let img = Originals.win7("btn_\(active ? (hovering ? 4 : 3) : (running ? 3 : 1))") {
                // Original-Glas aus Windows 7; die feinen Linien darüber bleiben auf Retina scharf
                let inner = RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                ZStack {
                    inner.fill(LinearGradient(colors: [Color(red: 0.66, green: 0.86, blue: 1).opacity(active ? 0.72 : (running ? 0.46 : 0)),
                                                      Color(red: 0.50, green: 0.76, blue: 0.98).opacity(active ? 0.60 : (running ? 0.34 : 0))],
                                              startPoint: .topLeading, endPoint: .bottomTrailing)).padding(1)
                    Image(nsImage: img).resizable(capInsets: EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4)).interpolation(.high).opacity(running || active ? 0.8 : 1)
                    if hovering {
                        inner.fill(RadialGradient(colors: [Color(red: 0.55, green: 0.85, blue: 1).opacity(0.50), .clear],
                                                  center: .bottom, startRadius: 0, endRadius: 36)).padding(1)
                    }
                    if pressed { inner.fill(Color.black.opacity(0.15)).padding(1) }
                    if running || active { inner.strokeBorder(Color.white.opacity(0.45), lineWidth: 1).padding(1) }
                }
            } else if running || hovering || active {
                let framed = running || active
                let inner = RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                ZStack {
                    inner.fill(LinearGradient(stops: [
                        .init(color: .white.opacity(active ? 0.66 : (hovering ? 0.50 : 0.42)), location: 0),
                        .init(color: .white.opacity(active ? 0.42 : (hovering ? 0.28 : 0.22)), location: 0.5),
                        .init(color: .white.opacity(active ? 0.30 : 0.12), location: 1)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing)).padding(1)
                    if hovering {
                        inner.fill(RadialGradient(colors: [Color(red: 0.55, green: 0.85, blue: 1).opacity(0.55), .clear],
                                                  center: .bottom, startRadius: 0, endRadius: 36)).padding(1)
                    }
                    if pressed { inner.fill(Color.black.opacity(0.15)).padding(1) }
                    inner.strokeBorder(LinearGradient(colors: [.white.opacity(framed ? 0.85 : 0.5), .white.opacity(framed ? 0.50 : 0.25)],
                                                      startPoint: .top, endPoint: .bottom), lineWidth: 1).padding(1)
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .strokeBorder(Color(red: 0.03, green: 0.11, blue: 0.20).opacity(framed ? 0.72 : 0.40), lineWidth: 1)
                }
            }
        case .xp:
            if running || hovering || active, let img = Originals.xp("btn_\(pressed ? 2 : (active ? (hovering ? 5 : 4) : (hovering ? 1 : 0)))") {
                Image(nsImage: img).resizable(capInsets: EdgeInsets(top: 8, leading: 6, bottom: 8, trailing: 6)).interpolation(.high)
            } else if running || hovering || active {
                shape.fill(LinearGradient(colors: active
                                          ? [Color(red: 0.08, green: 0.23, blue: 0.62), Color(red: 0.12, green: 0.30, blue: 0.72)]
                                          : [Color(red: 0.32, green: 0.58, blue: 0.98), Color(red: 0.20, green: 0.46, blue: 0.93)],
                                          startPoint: .top, endPoint: .bottom))
                    .overlay(shape.fill(Color.white.opacity(hovering && !active ? 0.10 : 0)))
                    .overlay(shape.strokeBorder(Color.black.opacity(0.25), lineWidth: 0.5))
            }
        case .linux, .horizon:
            shape.fill(Color.primary.opacity(pressed ? 0.12 : (active ? 0.13 : (hovering ? 0.08 : 0))))
        }
    }
}

/// Anzeige „läuft / aktiv“ unter (oder über) dem Symbol
struct StyledIndicator: View {
    let style: TaskbarStyle
    let isFront: Bool
    let width: CGFloat

    var body: some View {
        switch style {
        case .win11:
            Capsule()
                .fill(isFront ? Color.accentColor : Color.primary.opacity(0.45))
                .frame(width: isFront ? 16 : 6, height: 3)
                .padding(.bottom, 2)
                .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isFront)
        case .win10:
            // Linie über die ganze Knopfbreite, aktiv kräftiger
            Rectangle().fill(Color.accentColor.opacity(isFront ? 1 : 0.75))
                .frame(width: isFront ? width : width - 8, height: 2)
        case .linux:
            Rectangle().fill(Color.accentColor.opacity(isFront ? 1 : 0.55))
                .frame(width: width - 6, height: isFront ? 3 : 2)
        case .win7, .xp, .horizon:
            EmptyView()   // dort zeigt der Knopf selbst, dass die App läuft
        }
    }
}

// MARK: - Original-Logos

/// Original-Logodateien (SVG) aus dem Ordner „Logos“, falls vorhanden – sonst die nachgezeichneten
enum OriginalLogo: String {
    case win11, win10, xp, kde
    private static var cache: [String: NSImage] = [:]
    var image: NSImage? {
        if let i = Self.cache[rawValue] { return i }
        guard let url = Bundle.main.url(forResource: rawValue, withExtension: "svg"), let i = NSImage(contentsOf: url) else { return nil }
        Self.cache[rawValue] = i
        return i
    }
    @ViewBuilder func view(size: CGFloat, tint: Color? = nil) -> some View {
        if let img = image {
            if let tint { Image(nsImage: img).renderingMode(.template).resizable().scaledToFit().foregroundStyle(tint).frame(width: size, height: size) }
            else { Image(nsImage: img).resizable().interpolation(.high).scaledToFit().frame(width: size, height: size) }
        }
    }
}

/// Original-Startkugel von Windows 7 (0 normal, 1 Maus darüber, 2 gedrückt), falls privat vorhanden
enum OriginalOrb {
    private static let images: [NSImage] = (0..<3).compactMap { i in
        Bundle.main.url(forResource: "orb7_\(i)", withExtension: "png").flatMap { NSImage(contentsOf: $0) }
    }
    static func image(_ state: Int) -> NSImage? { images.count == 3 ? images[state] : nil }
}

// MARK: - Nachgezeichnete Logos

/// Viereck mit beliebigen Ecken; Teilflächen werden bilinear darin abgebildet
private struct Quad {
    var tl: CGPoint, tr: CGPoint, br: CGPoint, bl: CGPoint
    func point(_ u: CGFloat, _ v: CGFloat) -> CGPoint {
        let top = CGPoint(x: tl.x + (tr.x - tl.x) * u, y: tl.y + (tr.y - tl.y) * u)
        let bot = CGPoint(x: bl.x + (br.x - bl.x) * u, y: bl.y + (br.y - bl.y) * u)
        return CGPoint(x: top.x + (bot.x - top.x) * v, y: top.y + (bot.y - top.y) * v)
    }
}

/// Teilfläche (u0…u1, v0…v1) einer Fläche, die über `map` verformt wird
private struct PaneShape: Shape {
    let u0: CGFloat, u1: CGFloat, v0: CGFloat, v1: CGFloat
    let map: @Sendable (CGFloat, CGFloat, CGRect) -> CGPoint
    func path(in r: CGRect) -> Path {
        let n = 16
        var p = Path()
        p.move(to: map(u0, v0, r))
        for i in 1...n { p.addLine(to: map(u0 + (u1 - u0) * CGFloat(i) / CGFloat(n), v0, r)) }
        for i in 1...n { p.addLine(to: map(u1, v0 + (v1 - v0) * CGFloat(i) / CGFloat(n), r)) }
        for i in 1...n { p.addLine(to: map(u1 - (u1 - u0) * CGFloat(i) / CGFloat(n), v1, r)) }
        for i in 1...n { p.addLine(to: map(u0, v1 - (v1 - v0) * CGFloat(i) / CGFloat(n), r)) }
        p.closeSubpath()
        return p
    }
}

/// Windows 11: vier blaue Quadrate
struct Win11Logo: View {
    let size: CGFloat
    var body: some View {
        let g = size * 0.06, t = (size - g) / 2
        let blue = LinearGradient(colors: [Color(red: 0.30, green: 0.70, blue: 1.0), Color(red: 0.0, green: 0.45, blue: 0.88)],
                                  startPoint: .topLeading, endPoint: .bottomTrailing)
        VStack(spacing: g) {
            ForEach(0..<2, id: \.self) { _ in
                HStack(spacing: g) { ForEach(0..<2, id: \.self) { _ in Rectangle().fill(blue).frame(width: t, height: t) } }
            }
        }
        .frame(width: size, height: size)
    }
}

/// Windows 10: Fenster in Perspektive, rechts höher als links
struct Win10Logo: View {
    let size: CGFloat
    var color: Color = .white
    var body: some View {
        let q = Quad(tl: CGPoint(x: 0, y: 0.11), tr: CGPoint(x: 1, y: 0), br: CGPoint(x: 1, y: 1), bl: CGPoint(x: 0, y: 0.89))
        let map: @Sendable (CGFloat, CGFloat, CGRect) -> CGPoint = { u, v, r in
            let p = q.point(u, v); return CGPoint(x: r.minX + p.x * r.width, y: r.minY + p.y * r.height)
        }
        let gu: CGFloat = 0.05, gv: CGFloat = 0.045, mu: CGFloat = 0.44
        ZStack {
            PaneShape(u0: 0, u1: mu - gu / 2, v0: 0, v1: 0.5 - gv / 2, map: map).fill(color)
            PaneShape(u0: mu + gu / 2, u1: 1, v0: 0, v1: 0.5 - gv / 2, map: map).fill(color)
            PaneShape(u0: 0, u1: mu - gu / 2, v0: 0.5 + gv / 2, v1: 1, map: map).fill(color)
            PaneShape(u0: mu + gu / 2, u1: 1, v0: 0.5 + gv / 2, v1: 1, map: map).fill(color)
        }
        .frame(width: size, height: size)
    }
}

/// Wehende Flagge in vier Farben (XP und 7)
struct WavingFlagLogo: View {
    let size: CGFloat
    var body: some View {
        let map: @Sendable (CGFloat, CGFloat, CGRect) -> CGPoint = { u, v, r in
            // Welle: Flagge schwingt nach unten-rechts, linke Kante leicht schräg
            let wave = sin(u * .pi * 1.15) * 0.09
            let x = u * 0.9 + 0.07 - v * 0.07
            let y = v * 0.82 + wave + 0.02
            return CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height)
        }
        let g: CGFloat = 0.045
        let red = Color(red: 0.95, green: 0.32, blue: 0.13), green = Color(red: 0.49, green: 0.73, blue: 0.0)
        let blue = Color(red: 0.0, green: 0.64, blue: 0.94), yellow = Color(red: 1.0, green: 0.73, blue: 0.0)
        ZStack {
            PaneShape(u0: 0, u1: 0.5 - g / 2, v0: 0, v1: 0.5 - g / 2, map: map).fill(red)
            PaneShape(u0: 0.5 + g / 2, u1: 1, v0: 0, v1: 0.5 - g / 2, map: map).fill(green)
            PaneShape(u0: 0, u1: 0.5 - g / 2, v0: 0.5 + g / 2, v1: 1, map: map).fill(blue)
            PaneShape(u0: 0.5 + g / 2, u1: 1, v0: 0.5 + g / 2, v1: 1, map: map).fill(yellow)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.35), radius: size * 0.03, x: size * 0.02, y: size * 0.03)
    }
}

/// KDE: Zahnrad mit „K“
struct KDELogo: View {
    let size: CGFloat
    var color: Color = .white
    var body: some View {
        ZStack {
            GearShape(teeth: 8).fill(color, style: FillStyle(eoFill: true))
            KShape().stroke(color, style: StrokeStyle(lineWidth: size * 0.085, lineCap: .square, lineJoin: .miter))
        }
        .frame(width: size, height: size)
    }
}

private struct GearShape: Shape {
    let teeth: Int
    func path(in r: CGRect) -> Path {
        let c = CGPoint(x: r.midX, y: r.midY), R = min(r.width, r.height) / 2
        let outer = R, inner = R * 0.80, hole = R * 0.66
        var p = Path()
        let n = teeth * 2
        for i in 0..<(n * 4) {
            // Zahn: gerade Flanke, je halber Teilung außen oder innen
            let a = CGFloat(i) / CGFloat(n * 4) * 2 * .pi - .pi / 2
            let seg = (i / 2) % 2 == 0
            let rr = seg ? outer : inner
            let pt = CGPoint(x: c.x + cos(a) * rr, y: c.y + sin(a) * rr)
            i == 0 ? p.move(to: pt) : p.addLine(to: pt)
        }
        p.closeSubpath()
        p.addEllipse(in: CGRect(x: c.x - hole, y: c.y - hole, width: hole * 2, height: hole * 2))
        return p
    }
}

private struct KShape: Shape {
    func path(in r: CGRect) -> Path {
        let s = min(r.width, r.height)
        let x0 = r.midX - s * 0.17, top = r.midY - s * 0.30, bot = r.midY + s * 0.30
        var p = Path()
        p.move(to: CGPoint(x: x0, y: top)); p.addLine(to: CGPoint(x: x0, y: bot))
        p.move(to: CGPoint(x: x0 + s * 0.36, y: top)); p.addLine(to: CGPoint(x: x0 + s * 0.02, y: r.midY + s * 0.02))
        p.addLine(to: CGPoint(x: x0 + s * 0.38, y: bot))
        return p
    }
}
