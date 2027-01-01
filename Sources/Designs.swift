import AppKit

/// Ein gespeichertes Design: alles, was das Aussehen betrifft, samt Hintergrundbild und Hell/Dunkel.
/// Was mit Bedienung zu tun hat (angeheftete Apps, Fensterknöpfe, Alt + Tab …), gehört nicht dazu.
struct Design: Codable, Identifiable {
    enum Value: Codable, Equatable { case flag(Bool), number(Double), text(String) }
    struct Wall: Codable { var display: String, file: String, scaling: Int?, clip: Bool?, color: [Double]? }

    var id = UUID().uuidString
    var name: String
    var values: [String: Value]
    /// auto, dark oder light
    var appearance: String?
    /// Leer, wenn das Hintergrundbild zum Stil benutzt wird
    var walls: [Wall] = []

    var style: TaskbarStyle { if case .text(let t)? = values["taskbarStyle"] { return TaskbarStyle(rawValue: t) ?? .win11 }; return .win11 }
    var glass: Bool { values["glass"] == .flag(true) && style == .win11 }
}

final class DesignStore: ObservableObject {
    static let shared = DesignStore()

    @Published private(set) var designs: [Design] = []
    @Published private(set) var current: String? { didSet { d.set(current, forKey: "designCurrent") } }
    @Published private(set) var saving = false
    @Published private(set) var problem: String?

    private let d = UserDefaults.standard
    private let fm = FileManager.default
    private let queue = DispatchQueue(label: "taskleiste.designs", qos: .userInitiated)
    private let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Taskleiste/Designs", isDirectory: true)
    private var list: URL { dir.appendingPathComponent("Designs.json") }
    private var thumbs: [String: NSImage] = [:]

    private init() {
        if let data = try? Data(contentsOf: list) {
            if let l = try? JSONDecoder().decode([Design].self, from: data) { designs = l }
            // Nicht lesbar: beiseitelegen statt beim nächsten Speichern zu überschreiben
            else { try? fm.moveItem(at: list, to: dir.appendingPathComponent("Designs-\(Int(Date().timeIntervalSince1970)).json")) }
        }
        current = d.string(forKey: "designCurrent")
    }

    // MARK: Was dazugehört

    private struct Field { let key: String, get: (Settings) -> Design.Value, set: (Settings, Design.Value) -> Void }
    private static func flag(_ k: String, _ p: ReferenceWritableKeyPath<Settings, Bool>) -> Field {
        Field(key: k, get: { .flag($0[keyPath: p]) }, set: { if case .flag(let v) = $1 { $0[keyPath: p] = v } })
    }
    private static func number(_ k: String, _ p: ReferenceWritableKeyPath<Settings, Double>) -> Field {
        Field(key: k, get: { .number($0[keyPath: p]) }, set: { if case .number(let v) = $1 { $0[keyPath: p] = v } })
    }
    private static func text(_ k: String, _ p: ReferenceWritableKeyPath<Settings, String>) -> Field {
        Field(key: k, get: { .text($0[keyPath: p]) }, set: { if case .text(let v) = $1 { $0[keyPath: p] = v } })
    }
    private static func choice<T: RawRepresentable>(_ k: String, _ p: ReferenceWritableKeyPath<Settings, T>) -> Field where T.RawValue == String {
        Field(key: k, get: { .text($0[keyPath: p].rawValue) }, set: { if case .text(let v) = $1, let t = T(rawValue: v) { $0[keyPath: p] = t } })
    }
    /// Der Stil zuerst, die übrigen Werte bauen darauf auf
    private static let fields: [Field] = [
        choice("taskbarStyle", \.taskbarStyle), flag("glass", \.glass), choice("taskbarTheme", \.taskbarTheme), flag("micaBackground", \.micaBackground),
        number("aeroTransparency", \.aeroTransparency), number("iconSize", \.iconSize), flag("originalLogos", \.originalLogos), flag("styledAppIcons", \.styledAppIcons),
        choice("alignment", \.alignment), choice("searchStyle", \.searchStyle), choice("searchBoxTheme", \.searchBoxTheme), flag("showSearchButton", \.showSearchButton),
        flag("showTaskViewButton", \.showTaskViewButton), flag("showSeconds", \.showSeconds), flag("showWeather", \.showWeather), text("weatherPosition", \.weatherPosition),
        flag("autoHide", \.autoHide), flag("barWindowColor", \.barWindowColor), flag("hideDock", \.hideDock), flag("hideMenuBar", \.hideMenuBar),
        flag("lookWallpaper", \.lookWallpaper), flag("lookAppearance", \.lookAppearance), flag("lookAccent", \.lookAccent), flag("lookSounds", \.lookSounds), flag("lookStartSound", \.lookStartSound),
        flag("deepBlack", \.deepBlack), number("deepBlackAmount", \.deepBlackAmount), flag("hideRim", \.hideRim), flag("folderIcons", \.folderIcons), flag("folderSidebar", \.folderSidebar),
    ]

    private func values() -> [String: Design.Value] {
        Dictionary(uniqueKeysWithValues: Self.fields.map { ($0.key, $0.get(Settings.shared)) })
    }

    /// Zuletzt gewählt und seitdem nichts verstellt
    func isActive(_ x: Design) -> Bool { x.id == current && x.values.allSatisfy { k, v in values()[k].map { $0 == v } ?? true } }

    // MARK: Speichern

    func save(name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        capture(Design(name: n.isEmpty ? suggestion : n, values: values()))
    }

    func overwrite(_ x: Design) { capture(Design(id: x.id, name: x.name, values: values())) }

    /// Freier Name wie „Windows 11 2“
    var suggestion: String {
        let name = Settings.shared.taskbarStyle.label, base = Settings.shared.liquid ? L("\(name) Glas") : name
        return ([base] + (2...999).map { "\(base) \($0)" }).first { n in !designs.contains { $0.name == n } } ?? base
    }

    private func capture(_ new: Design) {
        guard !saving else { return }
        var x = new
        x.appearance = SystemLook.shared.theme
        problem = nil
        saving = true
        var sources: [(URL, Design.Wall)] = []
        if !Settings.shared.lookWallpaper {
            for s in NSScreen.screens {
                guard let url = NSWorkspace.shared.desktopImageURL(for: s) else { continue }
                let o = NSWorkspace.shared.desktopImageOptions(for: s) ?? [:], c = (o[.fillColor] as? NSColor)?.usingColorSpace(.deviceRGB)
                sources.append((url, Design.Wall(display: String(s.displayID), file: "", scaling: (o[.imageScaling] as? NSNumber)?.intValue, clip: (o[.allowClipping] as? NSNumber)?.boolValue,
                                                 color: c.map { [$0.redComponent, $0.greenComponent, $0.blueComponent].map(Double.init) })))
            }
        }
        // Abseits des Hauptthreads: macOS fragt eventuell erst, ob das Bild gelesen werden darf
        queue.async {
            var walls: [Design.Wall] = [], done: [URL: String] = [:], failed = false
            try? self.fm.createDirectory(at: self.dir, withIntermediateDirectories: true)
            for (url, w) in sources {
                var w = w
                if let f = done[url] { w.file = f } else {
                    // Eigene Kopie: Das Original kann verschoben oder gelöscht werden
                    w.file = UUID().uuidString + (url.pathExtension.isEmpty ? "" : "." + url.pathExtension)
                    do { try self.fm.copyItem(at: url, to: self.dir.appendingPathComponent(w.file)) } catch { failed = true; continue }
                    done[url] = w.file
                }
                walls.append(w)
            }
            DispatchQueue.main.async {
                x.walls = walls
                if let i = self.designs.firstIndex(where: { $0.id == x.id }) { self.designs[i] = x } else { self.designs.append(x) }
                self.current = x.id
                self.saving = false
                if failed { self.problem = L("Das Hintergrundbild ließ sich nicht mitspeichern, der Rest schon. Vielleicht hat macOS den Zugriff darauf nicht erlaubt.") }
                self.write()
            }
        }
    }

    private func write() {
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let e = JSONEncoder()
            e.outputFormatting = [.prettyPrinted, .sortedKeys]
            try e.encode(designs).write(to: list, options: .atomic)
        } catch { problem = L("Speichern hat nicht geklappt: \(error.localizedDescription)") }
        cleanUp()
    }

    /// Bilder löschen, die kein Design mehr braucht. Was einmal Hintergrund war, bleibt: Ein anderer Schreibtisch kann es noch zeigen.
    private func cleanUp() {
        let keep = Set(designs.flatMap { $0.walls.map(\.file) }).union(d.stringArray(forKey: "designUsedFiles") ?? [])
        for f in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where !f.hasSuffix(".json") && !f.hasPrefix(".") && !keep.contains(f) {
            try? fm.removeItem(at: dir.appendingPathComponent(f))
        }
    }

    // MARK: Ändern

    func rename(_ x: Design, _ name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, let i = designs.firstIndex(where: { $0.id == x.id }) else { return }
        designs[i].name = n
        write()
    }

    func delete(_ x: Design) {
        designs.removeAll { $0.id == x.id }
        if current == x.id { current = nil }
        write()
    }

    // MARK: Anwenden

    func apply(_ x: Design) {
        let s = Settings.shared
        guard s.enabled else { return }
        problem = nil
        // Sonst stellte der Wechsel des Stils kurz auf dessen eigenes Hell oder Dunkel um
        d.set(x.style.rawValue, forKey: "lookAppearanceFor")
        for f in Self.fields { if let v = x.values[f.key], f.get(s) != v { f.set(s, v) } }
        current = x.id
        // Nach dem Stilwechsel, der selbst erst im nächsten Durchlauf fertig wird
        DispatchQueue.main.async {
            if let a = x.appearance { SystemLook.shared.setTheme(a) }
            if !s.lookWallpaper { self.applyWalls(x) }
        }
    }

    private func applyWalls(_ x: Design) {
        for s in NSScreen.screens {
            guard let w = x.walls.first(where: { $0.display == String(s.displayID) }) ?? x.walls.first else { return }
            let url = dir.appendingPathComponent(w.file)
            guard fm.fileExists(atPath: url.path) else { problem = L("Das Hintergrundbild von „\(x.name)“ fehlt."); return }
            var o: [NSWorkspace.DesktopImageOptionKey: Any] = [:]
            if let v = w.scaling { o[.imageScaling] = v }
            if let v = w.clip { o[.allowClipping] = v }
            if let c = w.color, c.count == 3 { o[.fillColor] = NSColor(deviceRed: c[0], green: c[1], blue: c[2], alpha: 1) }
            do { try NSWorkspace.shared.setDesktopImageURL(url, for: s, options: o) } catch { problem = L("Hintergrundbild: \(error.localizedDescription)"); return }
            d.set(Array(Set(d.stringArray(forKey: "designUsedFiles") ?? []).union([w.file])).sorted(), forKey: "designUsedFiles")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { Wallpaper.shared.refresh() }
    }

    // MARK: Vorschau

    func thumbnail(_ x: Design) -> NSImage? {
        guard let f = x.walls.first?.file else { return SystemLook.shared.thumbnail(x.style) }
        if let t = thumbs[f] { return t }
        guard let src = CGImageSourceCreateWithURL(dir.appendingPathComponent(f) as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 480] as CFDictionary) else { return nil }
        let t = NSImage(cgImage: cg, size: NSSize(width: cg.width / 2, height: cg.height / 2))
        thumbs[f] = t
        return t
    }
}
