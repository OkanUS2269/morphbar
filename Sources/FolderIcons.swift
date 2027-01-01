import AppKit
import CoreServices
import UniformTypeIdentifiers

/// Orte, deren Ordner gefärbt werden dürfen
enum FolderPlace: String, CaseIterable, Identifiable {
    case desktop, documents, downloads, pictures, music, movies
    var id: String { rawValue }
    var label: String {
        switch self {
        case .desktop: L("Schreibtisch")
        case .documents: L("Dokumente")
        case .downloads: L("Downloads")
        case .pictures: L("Bilder")
        case .music: L("Musik")
        case .movies: L("Filme")
        }
    }
    var url: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(rawValue.capitalized, isDirectory: true) }
}

/// Färbt Ordner im Finder passend zum Stil. macOS kennt dafür nur eigene Symbole je Ordner
/// (versteckte Datei „Icon\r“ plus Kennzeichen am Ordner). Jeder gefärbte Ordner bekommt eine Markierung,
/// damit selbst vergebene Symbole nie angefasst werden und sich alles zurücknehmen lässt.
final class FolderIcons: ObservableObject {
    static let shared = FolderIcons()

    /// Orte, auf die macOS den Zugriff verweigert hat
    @Published private(set) var blocked: Set<FolderPlace> = []
    @Published private(set) var count = 0

    private struct Plan { var on: Bool; var places: [FolderPlace]; var style: TaskbarStyle; var originals: Bool }
    private let queue = DispatchQueue(label: "taskleiste.ordner", qos: .utility)
    private var stream: FSEventStreamRef?
    /// Zählt die Aufträge; wird der Stil schnell mehrmals gewechselt, gilt nur der letzte
    private var latest = 0
    private let support: URL
    private var listFile: URL { support.appendingPathComponent("Ordner.plist") }
    private var templates: [String: URL] = [:]
    private let fm = FileManager()

    private static let marker = "local.taskleiste.folder"
    private static let iconName = "Icon\r"
    private static let version = "2"
    private static let maxDepth = 5, maxFolders = 3000
    private static let pause = 1.5

    init(support: URL? = nil) {
        self.support = support ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Taskleiste", isDirectory: true)
    }

    // MARK: Steuerung (Hauptthread)

    private var plan: Plan {
        let s = Settings.shared
        // Linux (KDE): blaue Ordner sind dort das Original. Horizont: die von macOS sind schon richtig
        return Plan(on: s.enabled && s.folderIcons && s.taskbarStyle != .linux && s.taskbarStyle != .horizon, places: FolderPlace.allCases.filter { s.folderPlaces.contains($0.rawValue) }, style: s.taskbarStyle, originals: s.originalLogos)
    }

    func start() { if Settings.shared.folderIcons { apply() } }

    func apply() {
        let p = plan
        stopWatching()
        latest += 1
        let mine = latest
        queue.async {
            let (n, bad) = self.sync(p.on ? p.places.map { ($0.url, $0) } : [], style: p.style, originals: p.originals) { DispatchQueue.main.sync { self.latest != mine } }
            DispatchQueue.main.async { if self.latest == mine { self.count = n; self.blocked = Set(bad) } }
        }
        if p.on { watch(p.places.map(\.url.path)) }
    }

    // MARK: Abgleich

    /// Färbt alles unter den Orten und nimmt zurück, was nicht mehr dazugehört
    func sync(_ roots: [(URL, FolderPlace)], style: TaskbarStyle, originals: Bool, outdated: () -> Bool = { false }) -> (Int, [FolderPlace]) {
        let old = Set((NSArray(contentsOf: listFile) as? [String]) ?? [])
        var wanted: [(path: String, kind: String)] = [], keep = Set<String>(), bad: [FolderPlace] = []
        for (url, place) in roots {
            do { _ = try fm.contentsOfDirectory(atPath: url.path) } catch {
                if (error as NSError).code != NSFileReadNoSuchFileError { bad.append(place) }
                keep.formUnion(old.filter { $0 == url.path || $0.hasPrefix(url.path + "/") }) // nicht vergessen, nur gerade nicht erreichbar
                continue
            }
            wanted.append((url.path, place.rawValue))
            walk(url.path, 1, &wanted)
        }
        let paths = Set(wanted.map(\.path))
        save(old.union(paths)) // erst sichern: bricht etwas ab, geht kein Ordner verloren
        for p in old.subtracting(paths).subtracting(keep) where !clear(p) { keep.insert(p) }

        // Der Finder übernimmt ein anderes Symbol nur, wenn der Ordner dazwischen sichtbar keins hatte.
        // Deshalb alle auf einmal zurücksetzen, ihm Zeit zum Hinsehen geben und dann neu färben.
        let change = wanted.filter { w in tag(w.path).map { $0 != key(w.kind, style, originals) } ?? false }
        if !change.isEmpty {
            for w in change { _ = clear(w.path) }
            Thread.sleep(forTimeInterval: Self.pause)
            if outdated() { return (0, bad) } // der nächste Auftrag färbt
        }
        let now = Set(wanted.filter { paint($0.path, $0.kind, style, originals) }.map(\.path))
        for p in old.intersection(paths).subtracting(now) { _ = clear(p) } // inzwischen eigenes Symbol: Markierung weg
        save(now.union(keep))
        return (now.count, bad)
    }

    private func save(_ s: Set<String>) {
        try? fm.createDirectory(at: support, withIntermediateDirectories: true)
        (s.sorted() as NSArray).write(to: listFile, atomically: true)
    }

    private func walk(_ dir: String, _ depth: Int, _ out: inout [(path: String, kind: String)]) {
        guard depth <= Self.maxDepth, let names = try? fm.contentsOfDirectory(atPath: dir) else { return }
        for name in names where out.count < Self.maxFolders {
            let p = dir + "/" + name
            guard isPlainFolder(p) else { continue }
            let kind = project(p)
            if kind == .versioned { if isOurs(p) { _ = clear(p) }; continue }
            out.append((p, "folder"))
            if kind == .none { walk(p, depth + 1, &out) }
        }
    }

    /// Woran man Quelltext, entpackte Apps und Werkzeuge erkennt. Darunter wird nichts gefärbt:
    /// fremde Dateien können dort das Bauen oder Signieren stören.
    private static let codeNames: Set<String> = [
        "package.json", "node_modules", "Package.swift", "Cargo.toml", "pyproject.toml", "setup.py", "requirements.txt", "go.mod", "pom.xml", "Gemfile", "composer.json",
        "CMakeLists.txt", "Makefile", "build.gradle", "build.gradle.kts", "build.sh", "platformio.ini", "AndroidManifest.xml", "apktool.yml", "META-INF", "Contents", "source.properties",
        "src", "Sources", "bin", "lib", "lib64", "include", "share"]

    private enum Project { case none, code, versioned }
    /// In Git-Ordnern würde die Symboldatei als Änderung auftauchen, in Programmierprojekten stört sie nur
    private func project(_ p: String) -> Project {
        guard let names = try? fm.contentsOfDirectory(atPath: p) else { return .none }
        let s = Set(names)
        if !s.isDisjoint(with: [".git", ".svn", ".hg"]) { return .versioned }
        if !s.isDisjoint(with: Self.codeNames) { return .code }
        return names.contains { $0.hasSuffix(".xcodeproj") || $0.hasSuffix(".sln") } ? .code : .none
    }

    /// Echter, sichtbarer Ordner: kein Verweis, kein Paket (App, Mediathek …), nicht nur in der Cloud
    private func isPlainFolder(_ p: String) -> Bool {
        let name = (p as NSString).lastPathComponent
        if name.hasPrefix(".") || name == "node_modules" { return false }
        var st = stat()
        guard lstat(p, &st) == 0, st.st_mode & S_IFMT == S_IFDIR, st.st_flags & UInt32(UF_HIDDEN) == 0, st.st_flags & 0x40000000 == 0 else { return false }
        guard access(p, W_OK) == 0 else { return false }
        let ext = (name as NSString).pathExtension.lowercased()
        if ["xcassets", "lproj", "iconset", "appiconset", "imageset", "framework", "bundle", "app"].contains(ext) { return false }
        return (try? URL(fileURLWithPath: p, isDirectory: true).resourceValues(forKeys: [.isPackageKey]))?.isPackage != true
    }

    // MARK: Ein Ordner

    private func attr(_ path: String, _ name: String) -> [UInt8]? {
        let n = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard n >= 0 else { return nil }
        var b = [UInt8](repeating: 0, count: n)
        return getxattr(path, name, &b, n, 0, XATTR_NOFOLLOW) == n ? b : nil
    }
    private func iconSize(_ p: String) -> Int { getxattr(p + "/" + Self.iconName, "com.apple.ResourceFork", nil, 0, 0, XATTR_NOFOLLOW) }
    private func hasIcon(_ p: String) -> Bool {
        if let f = attr(p, "com.apple.FinderInfo"), f.count > 8, f[8] & 0x04 != 0 { return true }
        return access(p + "/" + Self.iconName, F_OK) == 0
    }
    /// Von uns gefärbt und seither nicht vom Nutzer geändert
    private func isOurs(_ p: String) -> Bool { tag(p) != nil }
    private func tag(_ p: String) -> String? {
        guard let b = attr(p, Self.marker), let s = String(bytes: b, encoding: .utf8) else { return nil }
        let t = s.components(separatedBy: "|")
        guard t.count == 2, Int(t[1]) == iconSize(p) else { return nil }
        return t[0]
    }

    private func key(_ kind: String, _ style: TaskbarStyle, _ originals: Bool) -> String { "\(style.rawValue)-\(kind)-\(originals ? "o" : "g")\(Self.version)" }

    /// true, wenn der Ordner danach unser Symbol trägt
    private func paint(_ p: String, _ kind: String, _ style: TaskbarStyle, _ originals: Bool) -> Bool {
        let key = key(kind, style, originals), mine = tag(p)
        if mine == key { return true }
        if mine == nil, hasIcon(p) { return false }
        guard let tpl = template(key, kind, style, originals) else { return mine != nil }
        let date = modified(p), icon = p + "/" + Self.iconName
        if mine != nil { unlink(icon) }
        // Geklont: belegt auf dem Datenträger keinen zusätzlichen Platz
        guard copyfile(tpl.path + "/" + Self.iconName, icon, nil, copyfile_flags_t(COPYFILE_CLONE)) == 0 else { return false }
        var info = attr(p, "com.apple.FinderInfo") ?? []
        if info.count < 32 { info += [UInt8](repeating: 0, count: 32 - info.count) }
        info[8] |= 0x04
        let mark = Array("\(key)|\(iconSize(p))".utf8)
        guard setxattr(p, Self.marker, mark, mark.count, 0, 0) == 0, setxattr(p, "com.apple.FinderInfo", info, 32, 0, 0) == 0 else {
            unlink(icon); removexattr(p, Self.marker, 0); return false
        }
        restore(date, p)
        return true
    }

    /// Wieder das Symbol von macOS. false nur, wenn der Ordner noch unseres trägt.
    private func clear(_ p: String) -> Bool {
        guard isOurs(p) else {
            if attr(p, Self.marker) != nil { removexattr(p, Self.marker, 0) } // inzwischen eigenes Symbol: nur die Markierung weg
            return access(p, F_OK) != 0 ? errno == ENOENT : true
        }
        let date = modified(p)
        guard unlink(p + "/" + Self.iconName) == 0 else { return false }
        if var info = attr(p, "com.apple.FinderInfo"), info.count > 8 {
            info[8] &= ~0x04
            if info.allSatisfy({ $0 == 0 }) { removexattr(p, "com.apple.FinderInfo", 0) } else { setxattr(p, "com.apple.FinderInfo", info, info.count, 0, 0) }
        }
        removexattr(p, Self.marker, 0)
        restore(date, p)
        return true
    }

    /// Das Änderungsdatum soll bleiben, sonst gerät die Sortierung im Finder durcheinander
    private func modified(_ p: String) -> Date? { (try? fm.attributesOfItem(atPath: p))?[.modificationDate] as? Date }
    private func restore(_ d: Date?, _ p: String) {
        if let d { try? fm.setAttributes([.modificationDate: d], ofItemAtPath: p) }
        DispatchQueue.main.async { NSWorkspace.shared.noteFileSystemChanged(p) }
    }

    // MARK: Vorlagen

    /// Ordner, dem macOS selbst das Symbol gegeben hat; von dort wird die Symboldatei geklont
    private func template(_ key: String, _ kind: String, _ style: TaskbarStyle, _ originals: Bool) -> URL? {
        if let t = templates[key] { return t }
        let dir = support.appendingPathComponent("Ordnersymbole/\(key)", isDirectory: true)
        guard let img = Self.image(kind, style: style, originals: originals) else { return nil }
        try? fm.removeItem(at: dir)
        guard (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil,
              DispatchQueue.main.sync(execute: { NSWorkspace.shared.setIcon(img, forFile: dir.path, options: []) }), iconSize(dir.path) > 0 else { return nil }
        templates[key] = dir
        return dir
    }

    static func image(_ kind: String, style: TaskbarStyle, originals: Bool) -> NSImage? {
        if originals, let base = Bundle.main.resourceURL?.appendingPathComponent("Look/\(style.rawValue)/folders") {
            for n in [kind, "folder"] { if let i = NSImage(contentsOf: base.appendingPathComponent("\(n).icns")) { return i } }
        }
        return StyledAppIcon.draw(.folder, style: style)
    }

    // MARK: Neue Ordner

    private func watch(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let cb: FSEventStreamCallback = { _, info, _, _, _, _ in
            let me = Unmanaged<FolderIcons>.fromOpaque(info!).takeUnretainedValue()
            DispatchQueue.main.async { me.changed() }
        }
        guard let s = FSEventStreamCreate(nil, cb, &ctx, paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 2, FSEventStreamCreateFlags(kFSEventStreamCreateFlagNone)) else { return }
        FSEventStreamSetDispatchQueue(s, queue)
        FSEventStreamStart(s)
        stream = s
    }
    private func stopWatching() {
        guard let s = stream else { return }
        FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s); stream = nil
    }

    private var pending = false
    /// Höchstens alle paar Sekunden ein Durchgang, auch wenn sich viel tut (Download, Entpacken)
    private func changed() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            self.pending = false
            let p = self.plan
            guard p.on else { return }
            self.queue.async {
                let (n, bad) = self.sync(p.places.map { ($0.url, $0) }, style: p.style, originals: p.originals)
                DispatchQueue.main.async { if self.count != n { self.count = n }; if self.blocked != Set(bad) { self.blocked = Set(bad) } }
            }
        }
    }
}

/// Die Symbole in der Seitenleiste tragen die Akzentfarbe. Sie lässt sich für den Finder allein festlegen,
/// alle anderen Apps behalten die des Systems. Der Finder übernimmt sie sofort, ohne Neustart.
enum FinderSidebar {
    private static let finder = "com.apple.finder" as CFString, key = "AppleAccentColor" as CFString
    private static let yellow = 2, ours = "finderAccentSet"

    static func apply() {
        let s = Settings.shared, d = UserDefaults.standard
        let on = s.enabled && s.folderSidebar && !s.taskbarStyle.blueFolders
        let now = CFPreferencesCopyAppValue(key, finder) as? Int
        if on {
            guard now != yellow || !d.bool(forKey: ours) else { return }
            set(yellow)
            d.set(true, forKey: ours)
        } else if d.bool(forKey: ours) {
            set(nil)
            d.set(false, forKey: ours)
        }
    }

    private static func set(_ v: Int?) {
        CFPreferencesSetAppValue(key, v as CFNumber?, finder)
        CFPreferencesAppSynchronize(finder)
        for n in ["AppleColorPreferencesChangedNotification", "AppleAquaColorVariantChanged"] {
            DistributedNotificationCenter.default().postNotificationName(.init(n), object: nil, userInfo: nil, deliverImmediately: true)
        }
    }
}
