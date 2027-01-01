import AppKit
import SwiftUI

/// Original-Schriften und -Grafiken aus dem privaten Ordner „Logos“ (nicht Teil des Projekts).
/// Fehlt etwas oder ist „Original-Logos und -Icons“ aus, wird überall die eigene Zeichnung benutzt.
enum Originals {
    /// Beim Start: Schriften nur für diese App anmelden, nichts wird im System installiert
    static func registerFonts() {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("Fonts"),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for f in files where f.pathExtension == "ttf" { CTFontManagerRegisterFontsForURL(f as CFURL, .process, nil) }
    }

    private static var fonts: [String: Bool] = [:]
    static func hasFont(_ name: String) -> Bool {
        if let h = fonts[name] { return h }
        let h = NSFont(name: name, size: 12) != nil
        fonts[name] = h
        return h
    }

    private static var images: [String: NSImage] = [:]
    /// Windows-7-Grafik aus Resources/Win7
    static func win7(_ name: String) -> NSImage? { image(name, in: "Win7") }
    /// Windows-XP-Grafik („Luna“) aus Resources/XP
    static func xp(_ name: String) -> NSImage? { image(name, in: "XP") }

    private static func image(_ name: String, in folder: String) -> NSImage? {
        guard Settings.shared.originalLogos else { return nil }
        let key = folder + "/" + name
        if let i = images[key] { return i }
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent(folder) else { return nil }
        for ext in ["png", "ico"] {
            if let i = NSImage(contentsOf: dir.appendingPathComponent("\(name).\(ext)")) {
                // .ico: nur die größte Fassung behalten, damit sie auf Retina scharf ist
                if let best = i.representations.max(by: { ($0.pixelsWide, $0.bitsPerSample) < ($1.pixelsWide, $1.bitsPerSample) }), ext == "ico" {
                    for r in i.representations where r !== best { i.removeRepresentation(r) }
                    i.size = NSSize(width: 16, height: 16)
                }
                images[key] = i
                return i
            }
        }
        return nil
    }

    /// Symbolschrift von Windows 11 bzw. 10
    static func glyphFont(_ style: TaskbarStyle) -> String? {
        guard Settings.shared.originalLogos else { return nil }
        let name = style == .win11 ? "SegoeFluentIcons" : (style == .win10 ? "SegoeMDL2Assets" : "")
        return !name.isEmpty && hasFont(name) ? name : nil
    }
}

extension Font {
    /// Schrift der Oberfläche: Segoe UI (Windows 7, 10, 11), Tahoma (XP), sonst die Systemschrift
    static func ui(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        let s = Settings.shared
        guard s.originalLogos else { return .system(size: size, weight: weight) }
        let bold = weight == .bold || weight == .heavy, semi = weight == .semibold
        let name: String
        switch s.taskbarStyle {
        case .win11, .win10, .win7: name = bold ? "SegoeUI-Bold" : (semi ? "SegoeUI-Semibold" : "SegoeUI")
        case .xp: name = bold || semi ? "Tahoma-Bold" : "Tahoma"
        case .linux, .horizon: return .system(size: size, weight: weight)
        }
        return Originals.hasFont(name) ? .custom(name, fixedSize: size) : .system(size: size, weight: weight)
    }
}
