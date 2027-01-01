import AppKit
import SwiftUI

/// Passt macOS selbst an den Stil an: Hintergrundbild, Hell/Dunkel, Akzentfarbe und Töne.
/// Vor der ersten Änderung wird gesichert, was eingestellt war; beim Ausschalten kommt genau das zurück.
final class SystemLook {
    static let shared = SystemLook()
    private let d = UserDefaults.standard
    private var settings: Settings { Settings.shared }
    private var sounds: [String: NSSound] = [:]

    private let support = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Taskleiste", isDirectory: true)
    private var wallDir: URL { support.appendingPathComponent("Wallpaper", isDirectory: true) }

    // MARK: Start

    func start() {
        applyAll()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in
            // Jeder Schreibtisch (Space) hat sein eigenes Hintergrundbild
            if Settings.shared.lookWallpaper { self.applyWallpaper() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            if Settings.shared.lookWallpaper { self.applyWallpaper() }
        }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { if Settings.shared.lookWallpaper { self.applyWallpaper() } }
        }
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { _ in self.play("insert") }
        ws.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { _ in self.play("remove") }
        // Startmelodie nur kurz nach dem Hochfahren, nicht bei jedem Neustart der App
        if settings.enabled, settings.lookStartSound, ProcessInfo.processInfo.systemUptime < 300 { play("start", force: true) }
    }

    func applyAll() {
        guard settings.enabled else { return }
        // Nur beim Wechsel des Stils: danach selbst auf Hell oder Dunkel gestellt, bleibt es auch nach einem Neustart so
        if settings.lookAppearance, !settings.taskbarStyle.followsMac, d.string(forKey: "lookAppearanceFor") != settings.taskbarStyle.rawValue { applyAppearance() }
        if settings.lookAccent { applyAccent() }
        if settings.lookSounds { applyAlert() }
        if settings.lookWallpaper { applyWallpaper() }
    }

    // MARK: Hauptschalter

    /// Alles zurücknehmen, die Schalter selbst bleiben an
    func pause() {
        if settings.lookAppearance, !settings.taskbarStyle.followsMac, let dark = Sky.get("SLSGetAppearanceThemeLegacy"), dark == Self.wantsDark(settings.taskbarStyle),
           d.object(forKey: "lookOldAppearance") != nil {
            // Danach selbst umgestellt? Dann ist es die Wahl des Nutzers und bleibt
            d.set(dark, forKey: "lookPausedDark")
            restoreAppearance()
        }
        if settings.lookAccent { restoreAccent() }
        if settings.lookSounds { restoreAlert() }
        if settings.lookWallpaper { restoreWallpaper() }
    }

    func resume() {
        if d.object(forKey: "lookPausedDark") != nil {
            d.removeObject(forKey: "lookPausedDark")
            if settings.lookAppearance { applyAppearance() }
        }
        applyAll()
    }

    func styleChanged() {
        applyAll()
        if settings.lookStartSound { play("start", force: true) }
    }

    // MARK: Hintergrundbild

    /// Datei für den Stil. Liegt außerhalb der App, damit das Bild einen Neubau der App überlebt.
    func wallpaperFile(_ style: TaskbarStyle, dark: Bool) -> URL? {
        let fm = FileManager.default
        try? fm.createDirectory(at: wallDir, withIntermediateDirectories: true)
        if settings.originalLogos {
            for name in (dark ? ["wall_dark", "wall"] : ["wall"]) {
                guard let src = Bundle.main.resourceURL?.appendingPathComponent("Look/\(style.rawValue)/\(name).jpg"), fm.fileExists(atPath: src.path) else { continue }
                let dst = wallDir.appendingPathComponent("\(style.rawValue)_\(name).jpg")
                if !fm.contentsEqual(atPath: src.path, andPath: dst.path) { try? fm.removeItem(at: dst); try? fm.copyItem(at: src, to: dst) }
                if fm.fileExists(atPath: dst.path) { return dst }
            }
        }
        let dst = wallDir.appendingPathComponent("\(style.rawValue)_eigen1\(style == .horizon && dark ? "_dunkel" : "").png")
        if !fm.fileExists(atPath: dst.path) {
            guard let img = DrawnWallpaper.make(style, size: CGSize(width: 3840, height: 2400), dark: dark) else { return nil }
            try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: dst)
        }
        return fm.fileExists(atPath: dst.path) ? dst : nil
    }

    private var systemDark: Bool { UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleInterfaceStyle"] as? String == "Dark" }
    private func isOurs(_ u: URL) -> Bool { u.path.hasPrefix(wallDir.path) }

    private func applyWallpaper() {
        guard settings.enabled, let file = wallpaperFile(settings.taskbarStyle, dark: settings.lookAppearance && !settings.taskbarStyle.followsMac ? Self.wantsDark(settings.taskbarStyle) : systemDark) else { return }
        var saved = d.dictionary(forKey: "lookOldWallpaper") ?? [:]
        for s in NSScreen.screens {
            let now = NSWorkspace.shared.desktopImageURL(for: s)
            if now == file { continue }
            // Eigenes Bild des Nutzers merken (auch wenn es zwischendurch geändert wurde)
            if let now, !isOurs(now) {
                let o = NSWorkspace.shared.desktopImageOptions(for: s) ?? [:]
                var e: [String: Any] = ["url": now.path]
                if let v = o[.imageScaling] as? NSNumber { e["scaling"] = v.intValue }
                if let v = o[.allowClipping] as? NSNumber { e["clip"] = v.boolValue }
                if let c = (o[.fillColor] as? NSColor)?.usingColorSpace(.deviceRGB) { e["color"] = [c.redComponent, c.greenComponent, c.blueComponent].map(Double.init) }
                saved[String(s.displayID)] = e
                backupStore()
            }
            do { try NSWorkspace.shared.setDesktopImageURL(file, for: s, options: [.imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue, .allowClipping: true]) }
            catch { NSLog(L("Hintergrundbild: \(error.localizedDescription)")) }
        }
        d.set(saved, forKey: "lookOldWallpaper")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { Wallpaper.shared.refresh() }
    }

    /// Zusätzlich die Originaldatei von macOS aufheben (für bewegte oder mehrere Hintergründe)
    private func backupStore() {
        let fm = FileManager.default
        let src = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store/Index.plist")
        let dst = support.appendingPathComponent("Hintergrund-Sicherung.plist")
        guard fm.fileExists(atPath: src.path) else { return }
        try? fm.removeItem(at: dst); try? fm.copyItem(at: src, to: dst)
    }

    private func restoreWallpaper() {
        let saved = d.dictionary(forKey: "lookOldWallpaper") ?? [:]
        for s in NSScreen.screens {
            guard let now = NSWorkspace.shared.desktopImageURL(for: s), isOurs(now),
                  let e = (saved[String(s.displayID)] ?? saved.values.first) as? [String: Any], let p = e["url"] as? String else { continue }
            var o: [NSWorkspace.DesktopImageOptionKey: Any] = [:]
            if let v = e["scaling"] as? Int { o[.imageScaling] = v }
            if let v = e["clip"] as? Bool { o[.allowClipping] = v }
            if let c = e["color"] as? [Double], c.count == 3 { o[.fillColor] = NSColor(deviceRed: c[0], green: c[1], blue: c[2], alpha: 1) }
            do { try NSWorkspace.shared.setDesktopImageURL(URL(fileURLWithPath: p), for: s, options: o) }
            catch { NSLog(L("Hintergrundbild zurück: \(error.localizedDescription)")); return }
        }
        d.removeObject(forKey: "lookOldWallpaper")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { Wallpaper.shared.refresh() }
    }

    // MARK: Hell/Dunkel

    /// Windows 10 und KDE haben hier dunkle Menüs, die übrigen Stile sind hell
    static func wantsDark(_ s: TaskbarStyle) -> Bool { s == .win10 || s == .linux }

    private enum Sky {
        static let lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
        typealias Get = @convention(c) () -> Bool
        typealias Set = @convention(c) (Bool) -> Void
        static func get(_ n: String) -> Bool? { dlsym(lib, n).map { unsafeBitCast($0, to: Get.self)() } }
        static func set(_ n: String, _ v: Bool) { if let p = dlsym(lib, n) { unsafeBitCast(p, to: Set.self)(v) } }
    }

    private func applyAppearance() {
        guard !settings.taskbarStyle.followsMac else { return }   // gibt es hell und dunkel: die Wahl des Nutzers bleibt
        let auto = Sky.get("SLSGetAppearanceThemeSwitchesAutomatically") ?? false
        guard let dark = Sky.get("SLSGetAppearanceThemeLegacy") else { return }
        if d.object(forKey: "lookOldAppearance") == nil { d.set(auto ? "auto" : (dark ? "dark" : "light"), forKey: "lookOldAppearance") }
        if auto { Sky.set("SLSSetAppearanceThemeSwitchesAutomatically", false) }
        d.set(settings.taskbarStyle.rawValue, forKey: "lookAppearanceFor")
        let want = Self.wantsDark(settings.taskbarStyle)
        if want != dark { Sky.set("SLSSetAppearanceThemeLegacy", want) }
    }

    /// Was gerade in macOS gilt: auto, dark oder light
    var theme: String? {
        guard let dark = Sky.get("SLSGetAppearanceThemeLegacy") else { return nil }
        return Sky.get("SLSGetAppearanceThemeSwitchesAutomatically") == true ? "auto" : dark ? "dark" : "light"
    }

    /// Von einem gespeicherten Design. Der Wert von früher bleibt fürs Ausschalten gesichert
    func setTheme(_ t: String) {
        guard let now = theme, now != t else { return }
        if settings.lookAppearance, d.object(forKey: "lookOldAppearance") == nil { d.set(now, forKey: "lookOldAppearance") }
        Sky.set("SLSSetAppearanceThemeSwitchesAutomatically", t == "auto")
        if t != "auto" { Sky.set("SLSSetAppearanceThemeLegacy", t == "dark") }
    }

    private func restoreAppearance() {
        guard let old = d.string(forKey: "lookOldAppearance") else { return }
        if old == "auto" { Sky.set("SLSSetAppearanceThemeSwitchesAutomatically", true) }
        else { Sky.set("SLSSetAppearanceThemeLegacy", old == "dark") }
        d.removeObject(forKey: "lookOldAppearance")
    }

    // MARK: Systemweite Werte (Akzentfarbe, Warnton)

    private func global(_ key: String) -> Any? {
        CFPreferencesCopyValue(key as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }
    private func setGlobal(_ key: String, _ value: Any?) {
        CFPreferencesSetValue(key as CFString, value as CFPropertyList?, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }
    /// Alten Wert sichern; „nicht gesetzt“ wird als leeres Verzeichnis gemerkt
    private func backup(_ key: String) {
        guard d.object(forKey: "lookOld." + key) == nil else { return }
        d.set(global(key).map { ["value": $0] } ?? [:], forKey: "lookOld." + key)
    }
    private func restore(_ key: String) {
        guard let old = d.dictionary(forKey: "lookOld." + key) else { return }
        setGlobal(key, old["value"])
        d.removeObject(forKey: "lookOld." + key)
    }
    private func post(_ names: String...) {
        for n in names { DistributedNotificationCenter.default().postNotificationName(Notification.Name(n), object: nil, userInfo: nil, deliverImmediately: true) }
    }

    /// Alle Stile benutzen Blau, aber macOS lässt Apps sonst ihre eigene Farbe („Mehrfarbig“)
    private func applyAccent() {
        backup("AppleAccentColor")
        setGlobal("AppleAccentColor", 4)
        post("AppleColorPreferencesChangedNotification", "AppleAquaColorVariantChanged")
    }
    private func restoreAccent() {
        restore("AppleAccentColor")
        post("AppleColorPreferencesChangedNotification", "AppleAquaColorVariantChanged")
    }

    // MARK: Töne

    private func soundFile(_ name: String) -> URL? {
        guard settings.originalLogos, let u = Bundle.main.resourceURL?.appendingPathComponent("Look/\(settings.taskbarStyle.rawValue)/\(name).aiff"),
              FileManager.default.fileExists(atPath: u.path) else { return nil }
        return u
    }
    var hasSounds: Bool { soundFile("alert") != nil }

    /// start, alert, insert, remove, off
    func play(_ name: String, force: Bool = false) {
        guard settings.enabled, force || settings.lookSounds, let u = soundFile(name) else { return }
        sounds.values.forEach { $0.stop() }
        let s = sounds[u.path] ?? NSSound(contentsOf: u, byReference: true)
        sounds[u.path] = s
        s?.play()
    }

    private let alertKey = "com.apple.sound.beep.sound"
    private func applyAlert() {
        guard let src = soundFile("alert") else { restoreAlert(); return }
        let fm = FileManager.default
        let dir = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Sounds", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let dst = dir.appendingPathComponent("Taskleiste \(settings.taskbarStyle.label).aiff")
        if !fm.contentsEqual(atPath: src.path, andPath: dst.path) { try? fm.removeItem(at: dst); try? fm.copyItem(at: src, to: dst) }
        guard fm.fileExists(atPath: dst.path) else { return }
        backup(alertKey)
        setGlobal(alertKey, dst.path)
        post("com.apple.sound.settingsChangedNotification")
    }
    private func restoreAlert() {
        restore(alertKey)
        post("com.apple.sound.settingsChangedNotification")
    }

    // MARK: Schalter

    func set(wallpaper on: Bool) { on ? applyWallpaper() : restoreWallpaper() }
    func set(appearance on: Bool) { on ? applyAppearance() : restoreAppearance() }
    func set(accent on: Bool) { on ? applyAccent() : restoreAccent() }
    func set(sounds on: Bool) { on ? applyAlert() : restoreAlert() }

    // MARK: Vorschau für die Einstellungen

    private var thumbs: [String: NSImage] = [:]
    func thumbnail(_ style: TaskbarStyle) -> NSImage? {
        let key = "\(style.rawValue)\(settings.originalLogos)"
        if let t = thumbs[key] { return t }
        var cg: CGImage?
        if settings.originalLogos, let u = Bundle.main.resourceURL?.appendingPathComponent("Look/\(style.rawValue)/wall.jpg"),
           let src = CGImageSourceCreateWithURL(u as CFURL, nil) {
            cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 480] as CFDictionary)
        }
        guard let img = cg ?? DrawnWallpaper.make(style, size: CGSize(width: 480, height: 300)) else { return nil }
        let t = NSImage(cgImage: img, size: NSSize(width: img.width / 2, height: img.height / 2))
        thumbs[key] = t
        return t
    }
}

// MARK: - Selbst gezeichnete Hintergründe

/// Für Windows 10 und Linux immer, für die übrigen Stile, wenn keine Originale da sind.
enum DrawnWallpaper {
    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private static func rgb(_ h: UInt32, _ a: CGFloat = 1) -> CGColor {
        CGColor(colorSpace: space, components: [CGFloat(h >> 16 & 255) / 255, CGFloat(h >> 8 & 255) / 255, CGFloat(h & 255) / 255, a])!
    }
    private static func gradient(_ c: [(UInt32, CGFloat, CGFloat)]) -> CGGradient {
        CGGradient(colorsSpace: space, colors: c.map { rgb($0.0, $0.1) } as CFArray, locations: c.map(\.2))!
    }

    /// Koordinaten: 1600 × 1000, Ursprung oben links
    static func make(_ style: TaskbarStyle, size: CGSize, dark: Bool = false) -> CGImage? {
        guard let g = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        g.translateBy(x: 0, y: size.height); g.scaleBy(x: size.width / 1600, y: -size.height / 1000)
        switch style {
        case .win10: win10(g)
        case .linux: linux(g)
        case .horizon: horizon(g, dark: dark)
        case .win11: petals(g)
        case .win7: glow(g)
        case .xp: meadow(g)
        }
        return g.makeImage()
    }

    private static let pad: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    private static func linear(_ g: CGContext, _ c: [(UInt32, CGFloat, CGFloat)], _ a: CGPoint, _ b: CGPoint) { g.drawLinearGradient(gradient(c), start: a, end: b, options: pad) }
    private static func radial(_ g: CGContext, _ c: [(UInt32, CGFloat, CGFloat)], _ p: CGPoint, _ r: CGFloat) { g.drawRadialGradient(gradient(c), startCenter: p, startRadius: 0, endCenter: p, endRadius: r, options: []) }
    private static func poly(_ p: [(CGFloat, CGFloat)]) -> CGPath {
        let m = CGMutablePath(); m.addLines(between: p.map { CGPoint(x: $0.0, y: $0.1) }); m.closeSubpath(); return m
    }

    /// Leuchtendes Fenster rechts, Lichtstrahlen fallen nach links
    private static func win10(_ g: CGContext) {
        linear(g, [(0x02142B, 1, 0), (0x062F5E, 1, 0.55), (0x031A36, 1, 1)], .zero, CGPoint(x: 1600, y: 1000))
        radial(g, [(0x2FA8F5, 0.75, 0), (0x1273C8, 0.35, 0.45), (0x0A3C75, 0, 1)], CGPoint(x: 1110, y: 490), 820)
        // Vier Scheiben, leicht perspektivisch nach links kippend
        let panes: [[(CGFloat, CGFloat)]] = [
            [(945, 372), (1092, 350), (1092, 484), (945, 486)], [(1106, 348), (1290, 320), (1290, 481), (1106, 484)],
            [(945, 500), (1092, 498), (1092, 632), (945, 610)], [(1106, 498), (1290, 496), (1290, 662), (1106, 634)],
        ]
        g.setBlendMode(.screen)
        // Strahlen: jede Scheibe zum linken Rand hin aufgeweitet
        for p in panes {
            let top = p[0], bottom = p[3]
            let ty = 490 + (top.1 - 490) * 5.2, by = 490 + (bottom.1 - 490) * 5.2
            g.saveGState(); g.addPath(poly([top, (p[1].0, p[1].1), (p[2].0, p[2].1), bottom, (-60, by), (-60, ty)])); g.clip()
            linear(g, [(0x8FD8FF, 0.40, 0), (0x3FA9F0, 0.20, 0.4), (0x1570C0, 0.02, 1)], CGPoint(x: 1290, y: 490), CGPoint(x: -40, y: 490))
            g.restoreGState()
        }
        for (i, r) in [(520.0, 0.35), (300.0, 0.45)].enumerated() { _ = i; radial(g, [(0x9BE0FF, r.1, 0), (0x3FA9F0, 0, 1)], CGPoint(x: 1115, y: 490), r.0) }
        g.setBlendMode(.normal)
        for p in panes {
            g.saveGState(); g.setShadow(offset: .zero, blur: 60 * g.ctm.a, color: rgb(0x8FDBFF, 0.9)); g.addPath(poly(p)); g.setFillColor(rgb(0xBDEBFF)); g.fillPath(); g.restoreGState()
            g.saveGState(); g.addPath(poly(p)); g.clip()
            linear(g, [(0xE9FAFF, 1, 0), (0x8AD6FF, 1, 0.55), (0x4DB6F5, 1, 1)], CGPoint(x: 945, y: 400), CGPoint(x: 1290, y: 640)); g.restoreGState()
        }
        radial(g, [(0x000814, 0, 0), (0x000814, 0, 0.6), (0x000814, 0.55, 1)], CGPoint(x: 900, y: 500), 1150)
    }

    /// Gestaffelte Facetten in den Farben von Breeze
    private static func linear2(_ g: CGContext, _ p: [(CGFloat, CGFloat)], _ a: UInt32, _ b: UInt32, _ s: (CGFloat, CGFloat), _ e: (CGFloat, CGFloat)) {
        g.saveGState(); g.setShadow(offset: CGSize(width: 0, height: 0), blur: 45 * g.ctm.a, color: rgb(0x05101C, 0.55)); g.addPath(poly(p)); g.setFillColor(rgb(a)); g.fillPath(); g.restoreGState()
        g.saveGState(); g.addPath(poly(p)); g.clip(); linear(g, [(a, 1, 0), (b, 1, 1)], CGPoint(x: s.0, y: s.1), CGPoint(x: e.0, y: e.1)); g.restoreGState()
    }
    private static func linux(_ g: CGContext) {
        linear(g, [(0x1B2A49, 1, 0), (0x3A3170, 1, 0.5), (0x6B3A7E, 1, 1)], .zero, CGPoint(x: 1600, y: 700))
        radial(g, [(0xF08A6B, 0.75, 0), (0xC2527E, 0.35, 0.5), (0x6B3A7E, 0, 1)], CGPoint(x: 1180, y: 430), 620)
        linear2(g, [(-20, 470), (330, 250), (720, 620), (720, 1020), (-20, 1020)], 0x3C3F86, 0x2A2E66, (200, 250), (400, 1000))
        linear2(g, [(430, 1020), (960, 330), (1390, 760), (1620, 600), (1620, 1020)], 0x5B4A9A, 0x2C3570, (960, 330), (1000, 1000))
        linear2(g, [(960, 330), (1110, 480), (900, 1020), (430, 1020)], 0x7A5BB0, 0x3A4488, (960, 330), (700, 1000))
        linear2(g, [(-20, 700), (420, 560), (980, 1020), (-20, 1020)], 0x2F6FA8, 0x1D3F74, (300, 560), (500, 1020))
        linear2(g, [(420, 560), (560, 675), (360, 1020), (-20, 1020), (-20, 700)], 0x3DAEE9, 0x23609C, (420, 560), (150, 1020))
        linear2(g, [(760, 1020), (1330, 690), (1620, 860), (1620, 1020)], 0x2B86C5, 0x1B3C72, (1330, 690), (1200, 1020))
        linear2(g, [(1330, 690), (1400, 731), (1180, 1020), (760, 1020)], 0x53C0F2, 0x2A6CAA, (1330, 690), (950, 1020))
    }

    /// Rand eines Planeten im Gegenlicht; am Tag hell, bei Nacht glüht nur die Kante
    private static func horizon(_ g: CGContext, dark: Bool) {
        let c = CGPoint(x: 800, y: 2360), r: CGFloat = 1700
        linear(g, dark ? [(0x05060F, 1, 0), (0x0B1030, 1, 0.55), (0x1C1A55, 1, 1)] : [(0x9CC4F4, 1, 0), (0xD3DDF7, 1, 0.42), (0xFBDCCB, 1, 0.75)], .zero, CGPoint(x: 0, y: 800))
        func ring(_ stops: [(UInt32, CGFloat, CGFloat)], _ from: CGFloat, _ to: CGFloat) { g.drawRadialGradient(gradient(stops), startCenter: c, startRadius: from, endCenter: c, endRadius: to, options: []) }
        ring(dark ? [(0xFF9A5A, 0.95, 0), (0xE0508C, 0.60, 0.16), (0x6A3FE0, 0.32, 0.45), (0x2B3FC0, 0, 1)] : [(0xFFFFFF, 1, 0), (0xFFD2A6, 0.80, 0.2), (0xF7B0C4, 0.35, 0.5), (0xB9C8FA, 0, 1)], r, r + (dark ? 520 : 600))
        // Licht sammelt sich in der Mitte der Kante
        radial(g, dark ? [(0xFFE3C0, 0.75, 0), (0xFF8A5C, 0.28, 0.35), (0xFF8A5C, 0, 1)] : [(0xFFFFFF, 0.95, 0), (0xFFE6CC, 0.45, 0.4), (0xFFE6CC, 0, 1)], CGPoint(x: 800, y: c.y - r), 620)
        g.saveGState()
        g.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)); g.clip()
        linear(g, dark ? [(0x3A2A78, 1, 0), (0x12143C, 1, 0.35), (0x05060F, 1, 1)] : [(0xFFF1E6, 1, 0), (0xB7C6F6, 1, 0.30), (0x6C93EA, 1, 1)], CGPoint(x: 0, y: c.y - r), CGPoint(x: 0, y: 1000))
        radial(g, dark ? [(0xFF9A6A, 0.55, 0), (0x7A3FD0, 0.18, 0.4), (0x7A3FD0, 0, 1)] : [(0xFFFFFF, 0.85, 0), (0xFFD9C2, 0.35, 0.4), (0xFFD9C2, 0, 1)], CGPoint(x: 800, y: c.y - r), 460)
        g.restoreGState()
    }

    private static func petals(_ g: CGContext) {
        linear(g, [(0xC9DCEB, 1, 0), (0x9DB9D0, 1, 1)], .zero, CGPoint(x: 1600, y: 1000))
        for i in 0..<9 {
            let t = CGFloat(i) / 8
            g.saveGState(); g.translateBy(x: 800, y: 1020); g.rotate(by: -1.15 + t * 2.3)
            let m = CGMutablePath(); m.move(to: .zero)
            m.addCurve(to: CGPoint(x: 0, y: -760 + abs(t - 0.5) * 260), control1: CGPoint(x: -330, y: -260), control2: CGPoint(x: -210, y: -720))
            m.addCurve(to: .zero, control1: CGPoint(x: 230, y: -700), control2: CGPoint(x: 180, y: -240)); m.closeSubpath()
            g.setShadow(offset: .zero, blur: 40 * size(g), color: rgb(0x04206B, 0.5)); g.addPath(m); g.setFillColor(rgb(0x1E63E0)); g.fillPath(); g.setShadow(offset: .zero, blur: 0)
            g.addPath(m); g.clip(); linear(g, [(0x7DC1FF, 1, 0), (0x1F68EA, 1, 0.45), (0x0A2FA0, 1, 1)], CGPoint(x: -150, y: -700), CGPoint(x: 120, y: 0)); g.restoreGState()
        }
    }
    private static func size(_ g: CGContext) -> CGFloat { hypot(g.ctm.a, g.ctm.b) }

    private static func glow(_ g: CGContext) {
        linear(g, [(0x0B4F94, 1, 0), (0x0E7AC4, 1, 0.5), (0x0A4F97, 1, 1)], .zero, CGPoint(x: 0, y: 1000))
        radial(g, [(0xB9F1FF, 0.95, 0), (0x35B6EE, 0.6, 0.4), (0x0E7AC4, 0, 1)], CGPoint(x: 560, y: 600), 900)
        g.setLineCap(.round)
        for i in 0..<6 {
            let m = CGMutablePath(), y = CGFloat(i) * 46
            m.move(to: CGPoint(x: -40, y: 1010 - y)); m.addCurve(to: CGPoint(x: 1640, y: 380 + y * 1.4), control1: CGPoint(x: 420, y: 560 - y), control2: CGPoint(x: 980, y: 1060 - y))
            g.addPath(m); g.setStrokeColor(rgb(0xFFFFFF, 0.10 + 0.04 * CGFloat(i % 3))); g.setLineWidth(i % 2 == 0 ? 2 : 5); g.strokePath()
        }
    }

    private static func meadow(_ g: CGContext) {
        linear(g, [(0x2A63C8, 1, 0), (0x6EA6EC, 1, 0.45), (0xD4E8FB, 1, 0.68)], .zero, CGPoint(x: 0, y: 1000))
        var seed: UInt64 = 7
        func rnd() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(seed >> 40) / CGFloat(1 << 24) }
        for c in [(250, 130, 1.0), (760, 90, 0.7), (1290, 190, 1.2), (1050, 360, 0.6), (480, 330, 0.5)] as [(CGFloat, CGFloat, CGFloat)] {
            for _ in 0..<46 { radial(g, [(0xFFFFFF, 0.34, 0), (0xFFFFFF, 0, 1)], CGPoint(x: c.0 + (rnd() - 0.5) * 330 * c.2, y: c.1 + (rnd() - 0.5) * 80 * c.2), (35 + rnd() * 60) * c.2) }
        }
        func hill(_ a: CGFloat, _ peak: CGFloat, _ b: CGFloat, _ c: [(UInt32, CGFloat, CGFloat)]) {
            let m = CGMutablePath(); m.move(to: CGPoint(x: -10, y: a)); m.addCurve(to: CGPoint(x: 1610, y: b), control1: CGPoint(x: 480, y: peak), control2: CGPoint(x: 980, y: peak + 40))
            m.addLine(to: CGPoint(x: 1610, y: 1010)); m.addLine(to: CGPoint(x: -10, y: 1010)); m.closeSubpath()
            g.saveGState(); g.addPath(m); g.clip(); linear(g, c, CGPoint(x: 500, y: peak), CGPoint(x: 800, y: 1000)); g.restoreGState()
        }
        hill(600, 470, 660, [(0x9BD24B, 1, 0), (0x5FA52B, 1, 0.5), (0x3F7F1D, 1, 1)])
        hill(860, 780, 800, [(0x6DB132, 1, 0), (0x356E17, 1, 1)])
    }
}
