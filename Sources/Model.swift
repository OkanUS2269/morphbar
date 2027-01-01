import AppKit
import SwiftUI
import IOKit.ps

// MARK: - App-Katalog

struct AppItem: Identifiable, Hashable {
    let url: URL
    let name: String
    let bundleID: String?
    var id: String { url.path }
}

final class IconCache {
    static let shared = IconCache()
    private let cache = NSCache<NSString, NSImage>()

    func icon(for url: URL) -> NSImage {
        let s = Settings.shared
        return icon(for: url, style: s.styledAppIcons ? s.taskbarStyle : nil, originals: s.originalLogos)
    }

    private func icon(for url: URL, style: TaskbarStyle?, originals: Bool) -> NSImage {
        let key = (style.map { $0.rawValue + (originals ? "+:" : ":") + url.path } ?? url.path) as NSString
        if let img = cache.object(forKey: key) { return img }
        var img = NSWorkspace.shared.icon(forFile: url.path)
        img.size = NSSize(width: 64, height: 64)
        if let style { img = StyledAppIcon.make(for: url, original: img, style: style, originals: originals) }
        cache.setObject(img, forKey: key)
        return img
    }

    /// Icons im Hintergrund vorberechnen, damit das Startmenü ohne Verzögerung aufgeht
    func prewarm(_ urls: [URL]) {
        let s = Settings.shared, style = s.styledAppIcons ? s.taskbarStyle : nil, originals = s.originalLogos
        DispatchQueue.global(qos: .utility).async {
            for u in urls { autoreleasepool { _ = self.icon(for: u, style: style, originals: originals) } }
        }
    }
}

enum AppCatalog {
    static func scan() -> [AppItem] {
        let fm = FileManager.default
        let dirs = [
            "/Applications",
            "/Applications/Utilities",
            "/System/Applications",
            "/System/Applications/Utilities",
            (NSHomeDirectory() as NSString).appendingPathComponent("Applications"),
        ]
        var seen = Set<String>()
        var result: [AppItem] = []
        for dir in dirs {
            guard let entries = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for entry in entries where entry.hasSuffix(".app") {
                let url = URL(fileURLWithPath: dir).appendingPathComponent(entry)
                let bundle = Bundle(url: url)
                let id = bundle?.bundleIdentifier ?? url.path
                if seen.contains(id) { continue }
                seen.insert(id)
                let name = fm.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
                result.append(AppItem(url: url, name: name, bundleID: bundle?.bundleIdentifier))
            }
        }
        // Finder liegt nicht in /Applications
        if !seen.contains("com.apple.finder"),
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder") {
            result.append(AppItem(url: url, name: "Finder", bundleID: "com.apple.finder"))
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

// MARK: - Taskleisten-Eintrag

struct TaskbarEntry: Identifiable {
    let id: String
    let url: URL?
    let name: String
    let app: NSRunningApplication?
    let pinned: Bool
}

// MARK: - Einstellungen

enum SearchStyle: String, CaseIterable, Identifiable {
    case icon, label, box
    var id: String { rawValue }
    var label: String {
        switch self {
        case .icon: return L("Nur Suchsymbol")
        case .label: return L("Suchsymbol und Beschriftung")
        case .box: return L("Suchfeld")
        }
    }
}

/// Hell/Dunkel unabhängig von macOS
enum ThemeMode: String, CaseIterable, Identifiable {
    case auto, light, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: return L("Wie macOS")
        case .light: return L("Hell")
        case .dark: return L("Dunkel")
        }
    }
    var colorScheme: ColorScheme? { self == .auto ? nil : (self == .light ? .light : .dark) }
}

enum CloseButtonMode: String, CaseIterable, Identifiable {
    case normal, quitIfLastWindow, alwaysQuit
    var id: String { rawValue }
    var label: String {
        switch self {
        case .normal: return L("Nur Fenster schließen (macOS)")
        case .quitIfLastWindow: return L("Programm beenden, wenn es das letzte Fenster ist")
        case .alwaysQuit: return L("Programm immer beenden (wie ⌘Q)")
        }
    }
}

enum IconAlignment: String, CaseIterable, Identifiable {
    case center, left
    var id: String { rawValue }
    var label: String { self == .center ? L("Zentriert") : L("Links") }
}

final class Settings: ObservableObject {
    static let shared = Settings()
    private let d = UserDefaults.standard

    /// Hauptschalter. Aus heißt: macOS wie ohne diese App, alle Einstellungen bleiben gespeichert (siehe MasterSwitch)
    @Published var enabled: Bool {
        didSet {
            guard oldValue != enabled else { return }
            d.set(enabled, forKey: "enabled")
            DispatchQueue.main.async { MasterSwitch.changed() }
        }
    }
    @Published var hideDock: Bool { didSet { d.set(hideDock, forKey: "hideDock"); DockManager.apply(hidden: hideDock) } }
    @Published var hideMenuBar: Bool {
        didSet { d.set(hideMenuBar, forKey: "hideMenuBar"); MenuBarManager.apply(hidden: hideMenuBar) }
    }
    @Published var restoreDockOnQuit: Bool { didSet { d.set(restoreDockOnQuit, forKey: "restoreDockOnQuit") } }
    @Published var alignment: IconAlignment { didSet { d.set(alignment.rawValue, forKey: "alignment") } }
    @Published var showSeconds: Bool { didSet { d.set(showSeconds, forKey: "showSeconds") } }
    @Published var keepWindowsAbove: Bool {
        didSet {
            d.set(keepWindowsAbove, forKey: "keepWindowsAbove")
            if keepWindowsAbove { WindowGuard.shared.start(prompt: true) } else { WindowGuard.shared.stop() }
        }
    }
    @Published var greenButtonMaximizes: Bool {
        didSet {
            d.set(greenButtonMaximizes, forKey: "greenButtonMaximizes")
            MaximizeManager.shared.restart()
        }
    }
    @Published var minimizeToTaskbar: Bool {
        didSet {
            d.set(minimizeToTaskbar, forKey: "minimizeToTaskbar")
            MaximizeManager.shared.restart()
            WindowGuard.shared.start(prompt: false)
        }
    }
    @Published var micaBackground: Bool { didSet { d.set(micaBackground, forKey: "micaBackground") } }
    @Published var showSearchButton: Bool { didSet { d.set(showSearchButton, forKey: "showSearchButton") } }
    @Published var showTaskViewButton: Bool { didSet { d.set(showTaskViewButton, forKey: "showTaskViewButton") } }
    @Published var searchStyle: SearchStyle { didSet { d.set(searchStyle.rawValue, forKey: "searchStyle") } }
    /// Die Suche, die jetzt wirklich in der Leiste steht; nil = keine
    var search: SearchStyle? {
        get {
            let o = taskbarStyle.searchOptions
            return showSearchButton && !o.isEmpty ? (o.contains(searchStyle) ? searchStyle : .box) : nil
        }
        set { showSearchButton = newValue != nil; if let newValue { searchStyle = newValue } }
    }
    /// Jeder Stil merkt sich seine Suche; beim ersten Mal kommt die des Originals
    private func switchSearch(from old: TaskbarStyle) {
        var all = d.dictionary(forKey: "searchByStyle") as? [String: String] ?? [:]
        if !old.searchOptions.isEmpty { all[old.rawValue] = showSearchButton ? searchStyle.rawValue : "hidden"; d.set(all, forKey: "searchByStyle") }
        guard !taskbarStyle.searchOptions.isEmpty else { return }
        search = all[taskbarStyle.rawValue].map { SearchStyle(rawValue: $0) } ?? taskbarStyle.defaultSearch
    }
    @Published var searchBoxTheme: ThemeMode { didSet { d.set(searchBoxTheme.rawValue, forKey: "searchBoxTheme") } }
    @Published var taskbarTheme: ThemeMode {
        didSet { d.set(taskbarTheme.rawValue, forKey: "taskbarTheme"); Self.applyTheme(taskbarTheme) }
    }
    @Published var closeButtonMode: CloseButtonMode {
        didSet { d.set(closeButtonMode.rawValue, forKey: "closeButtonMode"); MaximizeManager.shared.restart() }
    }

    /// Hell/Dunkel für die ganze Taskleisten-App (Leiste, Startmenü, Vorschau, Flyouts) setzen
    static func applyTheme(_ t: ThemeMode) {
        switch t {
        case .auto: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
    /// Ab hier kommt die Menüleiste nicht mehr von selbst, nur noch mit der Option-Taste
    static let optionOnly = 10.0
    @Published var menuBarDelay: Double {
        didSet { d.set(menuBarDelay, forKey: "menuBarDelay"); MaximizeManager.shared.restart() }
    }
    @Published var autoHide: Bool {
        didSet {
            d.set(autoHide, forKey: "autoHide")
            NotificationCenter.default.post(name: .taskbarSizeChanged, object: nil)
        }
    }
    /// Taskleiste bei Vollbild-Apps ausblenden (unten an den Rand fahren holt sie zurück)
    @Published var hideInFullscreen: Bool { didSet { d.set(hideInFullscreen, forKey: "hideInFullscreen") } }
    /// Nur „Horizont“: Fläche hinter der Leiste in der Farbe des maximierten Fensters (siehe WindowFloor)
    @Published var barWindowColor: Bool { didSet { d.set(barWindowColor, forKey: "barWindowColor"); WindowFloor.shared.apply() } }
    /// Taskleiste ausblenden, wenn zwei Fenster links/rechts nebeneinander gekachelt sind
    @Published var hideWhenTiled: Bool { didSet { d.set(hideWhenTiled, forKey: "hideWhenTiled") } }
    /// Taskleiste auf jedem Bildschirm
    @Published var taskbarOnAllScreens: Bool {
        didSet { d.set(taskbarOnAllScreens, forKey: "taskbarOnAllScreens"); NotificationCenter.default.post(name: .taskbarScreensChanged, object: nil) }
    }
    /// Zweit-Taskleisten: alle Symbole zeigen (true) oder nur Apps mit Fenstern auf diesem Bildschirm (false)
    @Published var secondaryShowsAll: Bool { didSet { d.set(secondaryShowsAll, forKey: "secondaryShowsAll") } }
    /// Aussehen der Taskleiste (Windows 11, 10, 7, XP, Linux)
    @Published var taskbarStyle: TaskbarStyle {
        didSet {
            d.set(taskbarStyle.rawValue, forKey: "taskbarStyle"); TaskbarModel.shared.prewarmIcons()
            if oldValue != taskbarStyle { switchSearch(from: oldValue); WindowFloor.shared.apply() }
            NotificationCenter.default.post(name: .taskbarSizeChanged, object: nil)
            if oldValue != taskbarStyle { DispatchQueue.main.async { SystemLook.shared.styleChanged(); FolderIcons.shared.apply(); FinderSidebar.apply() } }
        }
    }
    /// „Windows 11 Glas“: genau der Stil Windows 11, nur mit Flächen aus Glas (siehe Glass.swift)
    @Published var glass: Bool { didSet { d.set(glass, forKey: "glass") } }
    var glassy: Bool { liquid || taskbarStyle == .horizon }
    var liquid: Bool { glass && taskbarStyle == .win11 }
    /// Dunkle Linie über dem hellen Rand, den macOS im dunklen Modus um Fenster zeichnet (siehe WindowRim)
    @Published var hideRim: Bool { didSet { d.set(hideRim, forKey: "hideRim"); WindowRim.shared.apply() } }
    /// Dunkles Grau auf dem ganzen Bildschirm schwärzer (siehe DeepBlack)
    @Published var deepBlack: Bool { didSet { d.set(deepBlack, forKey: "deepBlack"); DeepBlack.shared.apply() } }
    @Published var deepBlackAmount: Double { didSet { d.set(deepBlackAmount, forKey: "deepBlackAmount"); if deepBlack { DeepBlack.shared.apply() } } }
    /// Fensterwechsler mit ⌥ Tab, auf Wunsch auch anstelle des App-Wechslers von macOS (⌘ Tab)
    @Published var altTab: Bool { didSet { d.set(altTab, forKey: "altTab"); AltTab.shared.restart() } }
    @Published var altTabCommand: Bool { didSet { d.set(altTabCommand, forKey: "altTabCommand") } }
    /// macOS selbst an den Stil anpassen (siehe SystemLook) – jedes für sich abschaltbar
    @Published var lookWallpaper: Bool { didSet { d.set(lookWallpaper, forKey: "lookWallpaper"); SystemLook.shared.set(wallpaper: lookWallpaper) } }
    @Published var lookAppearance: Bool { didSet { d.set(lookAppearance, forKey: "lookAppearance"); SystemLook.shared.set(appearance: lookAppearance) } }
    @Published var lookAccent: Bool { didSet { d.set(lookAccent, forKey: "lookAccent"); SystemLook.shared.set(accent: lookAccent) } }
    @Published var lookSounds: Bool { didSet { d.set(lookSounds, forKey: "lookSounds"); SystemLook.shared.set(sounds: lookSounds) } }
    @Published var lookStartSound: Bool { didSet { d.set(lookStartSound, forKey: "lookStartSound") } }
    /// Ordner im Finder passend zum Stil (siehe FolderIcons) und die Orte, an denen das gilt
    @Published var folderIcons: Bool { didSet { d.set(folderIcons, forKey: "folderIcons"); if oldValue != folderIcons { FolderIcons.shared.apply() } } }
    /// Gelbe Symbole in der Seitenleiste des Finders (siehe FinderSidebar)
    @Published var folderSidebar: Bool { didSet { d.set(folderSidebar, forKey: "folderSidebar"); if oldValue != folderSidebar { FinderSidebar.apply() } } }
    @Published var folderPlaces: Set<String> { didSet { d.set(folderPlaces.sorted(), forKey: "folderPlaces"); if folderIcons, oldValue != folderPlaces { FolderIcons.shared.apply() } } }
    /// Nachgezeichnete Original-Logos (Windows, KDE) statt neutraler Symbole – Markenrechte beachten
    @Published var originalLogos: Bool { didSet { d.set(originalLogos, forKey: "originalLogos"); SystemLook.shared.applyAll(); if folderIcons { FolderIcons.shared.apply() } } }
    /// Durchsichtigkeit des Aero-Glases (Windows 7), 0 … 1
    @Published var aeroTransparency: Double { didSet { d.set(aeroTransparency, forKey: "aeroTransparency") } }
    /// App-Icons an den Stil anpassen (eigene Zeichnungen für Mac-Apps, andere Form für die übrigen)
    @Published var styledAppIcons: Bool { didSet { d.set(styledAppIcons, forKey: "styledAppIcons") } }
    /// Wetter-Widget in der Taskleiste
    @Published var showWeather: Bool { didSet { d.set(showWeather, forKey: "showWeather") } }
    /// "right" = neben dem Infobereich, "left" = linker Rand (wie Windows 11)
    @Published var weatherPosition: String { didSet { d.set(weatherPosition, forKey: "weatherPosition") } }
    /// Fester Ort für das Wetter (leer = aktueller Standort)
    @Published var weatherCity: String {
        didSet { d.set(weatherCity, forKey: "weatherCity"); WeatherModel.shared.refreshSoon() }
    }
    @Published var iconSize: Double {
        didSet {
            d.set(iconSize, forKey: "iconSize")
            NotificationCenter.default.post(name: .taskbarSizeChanged, object: nil)
        }
    }

    /// Nur die private Fassung bringt die Original-Dateien mit; dort sind sie von Anfang an eingeschaltet
    private static let hasOriginals = Bundle.main.resourceURL.map { FileManager.default.fileExists(atPath: $0.appendingPathComponent("AppIcons").path) } ?? false

    private init() {
        d.register(defaults: ["enabled": true, "altTab": true, "hideDock": false, "restoreDockOnQuit": true, "alignment": "center", "showSeconds": false,
                              "keepWindowsAbove": true, "iconSize": 36.0, "greenButtonMaximizes": true, "minimizeToTaskbar": true, "micaBackground": false, "autoHide": false, "hideInFullscreen": true, "hideWhenTiled": false, "barWindowColor": true, "showWeather": true, "taskbarStyle": "win11", "originalLogos": Self.hasOriginals, "styledAppIcons": true, "aeroTransparency": 0.5, "taskbarOnAllScreens": true, "secondaryShowsAll": false, "weatherPosition": "left", "weatherCity": "", "showSearchButton": true, "showTaskViewButton": true, "menuBarDelay": 0.5,
                              "searchStyle": "icon", "searchBoxTheme": "auto", "taskbarTheme": "auto", "closeButtonMode": "quitIfLastWindow"])
        // Frisch installiert: Menüleiste aus, sie kommt nur mit der Option-Taste
        if d.object(forKey: "firstRunDone") == nil, d.object(forKey: "firstDefaultsDone") == nil {
            d.set(true, forKey: "firstDefaultsDone")
            d.set(true, forKey: "hideMenuBar")
            d.set(Self.optionOnly, forKey: "menuBarDelay")
            d.set(SearchStyle.label.rawValue, forKey: "searchStyle")
        }
        enabled = d.bool(forKey: "enabled")
        keepWindowsAbove = d.bool(forKey: "keepWindowsAbove")
        hideMenuBar = d.bool(forKey: "hideMenuBar")
        greenButtonMaximizes = d.bool(forKey: "greenButtonMaximizes")
        minimizeToTaskbar = d.bool(forKey: "minimizeToTaskbar")
        micaBackground = d.bool(forKey: "micaBackground")
        autoHide = d.bool(forKey: "autoHide")
        hideInFullscreen = d.bool(forKey: "hideInFullscreen")
        barWindowColor = d.bool(forKey: "barWindowColor")
        hideWhenTiled = d.bool(forKey: "hideWhenTiled")
        showWeather = d.bool(forKey: "showWeather")
        taskbarStyle = TaskbarStyle(rawValue: d.string(forKey: "taskbarStyle") ?? "") ?? .win11
        originalLogos = d.bool(forKey: "originalLogos")
        glass = d.bool(forKey: "glass")
        hideRim = d.bool(forKey: "hideRim")
        deepBlack = d.bool(forKey: "deepBlack")
        deepBlackAmount = d.object(forKey: "deepBlackAmount") as? Double ?? 0.5
        altTab = d.bool(forKey: "altTab")
        altTabCommand = d.bool(forKey: "altTabCommand")
        lookWallpaper = d.bool(forKey: "lookWallpaper")
        lookAppearance = d.bool(forKey: "lookAppearance")
        lookAccent = d.bool(forKey: "lookAccent")
        lookSounds = d.bool(forKey: "lookSounds")
        lookStartSound = d.bool(forKey: "lookStartSound")
        folderIcons = d.bool(forKey: "folderIcons")
        folderSidebar = d.bool(forKey: "folderSidebar")
        folderPlaces = Set(d.stringArray(forKey: "folderPlaces") ?? ["desktop", "documents", "downloads"])
        styledAppIcons = d.bool(forKey: "styledAppIcons")
        aeroTransparency = d.double(forKey: "aeroTransparency")
        taskbarOnAllScreens = d.bool(forKey: "taskbarOnAllScreens")
        secondaryShowsAll = d.bool(forKey: "secondaryShowsAll")
        weatherPosition = d.string(forKey: "weatherPosition") ?? "left"
        weatherCity = d.string(forKey: "weatherCity") ?? ""
        showSearchButton = d.bool(forKey: "showSearchButton")
        showTaskViewButton = d.bool(forKey: "showTaskViewButton")
        searchStyle = SearchStyle(rawValue: d.string(forKey: "searchStyle") ?? "") ?? .icon
        searchBoxTheme = ThemeMode(rawValue: d.string(forKey: "searchBoxTheme") ?? "") ?? .auto
        taskbarTheme = ThemeMode(rawValue: d.string(forKey: "taskbarTheme") ?? "") ?? .auto
        closeButtonMode = CloseButtonMode(rawValue: d.string(forKey: "closeButtonMode") ?? "") ?? .quitIfLastWindow
        menuBarDelay = d.double(forKey: "menuBarDelay")
        iconSize = d.double(forKey: "iconSize")
        hideDock = d.bool(forKey: "hideDock")
        restoreDockOnQuit = d.bool(forKey: "restoreDockOnQuit")
        alignment = IconAlignment(rawValue: d.string(forKey: "alignment") ?? "center") ?? .center
        showSeconds = d.bool(forKey: "showSeconds")
    }
}

// MARK: - Haupt-Model

final class TaskbarModel: ObservableObject {
    static let shared = TaskbarModel()

    @Published var pinnedTaskbar: [String] { didSet { UserDefaults.standard.set(pinnedTaskbar, forKey: "pinnedTaskbar") } }
    @Published var pinnedStart: [String] { didSet { UserDefaults.standard.set(pinnedStart, forKey: "pinnedStart") } }
    @Published private(set) var running: [NSRunningApplication] = []
    @Published private(set) var frontmostPID: pid_t?
    @Published private(set) var allApps: [AppItem] = []
    /// Finder läuft unter macOS immer – „aktiv“ zeigen wir nur, wenn ein Finder-Fenster offen ist
    @Published private(set) var finderHasWindows = false

    private let myPID = ProcessInfo.processInfo.processIdentifier

    private init() {
        let d = UserDefaults.standard
        pinnedTaskbar = d.stringArray(forKey: "pinnedTaskbar") ?? [
            "com.apple.finder", "com.apple.Safari", "com.apple.mail", "com.apple.Music", "com.apple.AppStore",
        ]
        pinnedStart = d.stringArray(forKey: "pinnedStart") ?? [
            "com.apple.Safari", "com.apple.mail", "com.apple.iCal", "com.apple.Photos", "com.apple.Music",
            "com.apple.Notes", "com.apple.reminders", "com.apple.AppStore", "com.apple.systempreferences",
            "com.apple.finder", "com.apple.MobileSMS", "com.apple.FaceTime", "com.apple.Maps", "com.apple.TextEdit",
            "com.apple.Preview", "com.apple.calculator", "com.apple.Terminal", "com.apple.ActivityMonitor",
        ]
        refreshRunning()
        allApps = AppCatalog.scan()
        prewarmIcons()
        refreshFinderWindows()
        Timer.scheduledTimer(withTimeInterval: 0.7, repeats: true) { [weak self] _ in self?.refreshFinderWindows() }

        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.refreshRunning() }
        }
        nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let self else { return }
            if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
               app.processIdentifier != self.myPID {
                self.frontmostPID = app.processIdentifier
            }
            self.refreshRunning()
        }
    }

    func rescanApps() { allApps = AppCatalog.scan() }

    func prewarmIcons() { IconCache.shared.prewarm(allApps.map(\.url)) }

    /// Hat der Finder ein echtes Fenster (auch minimiert/geparkt)? Der Schreibtisch zählt nicht.
    private func refreshFinderWindows() {
        guard let finder = running.first(where: { $0.bundleIdentifier == "com.apple.finder" }) else {
            if finderHasWindows { finderHasWindows = false }
            return
        }
        var has = false
        if AXIsProcessTrusted() {
            let el = AXUIElementCreateApplication(finder.processIdentifier)
            AXUIElementSetMessagingTimeout(el, 0.2)
            let ws = (el.attr(kAXWindowsAttribute) as? [AXUIElement]) ?? []
            has = ws.contains { $0.string(kAXSubroleAttribute) == (kAXStandardWindowSubrole as String) }
        } else {
            let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
            has = list.contains { ($0[kCGWindowOwnerPID as String] as? pid_t) == finder.processIdentifier && ($0[kCGWindowLayer as String] as? Int) == 0 }
        }
        if has != finderHasWindows { finderHasWindows = has }
    }

    /// Zählt die App als „läuft“? Finder nur mit offenem Fenster.
    func showsRunning(_ app: NSRunningApplication?) -> Bool {
        guard let app else { return false }
        return app.bundleIdentifier != "com.apple.finder" || finderHasWindows
    }

    func refreshRunning() {
        running = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != myPID
        }
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != myPID {
            frontmostPID = front.processIdentifier
        }
    }

    var entries: [TaskbarEntry] {
        var result: [TaskbarEntry] = []
        var used = Set<pid_t>()
        for bid in pinnedTaskbar {
            let app = running.first { $0.bundleIdentifier == bid }
            if let app { used.insert(app.processIdentifier) }
            let url = app?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid)
            guard let url else { continue }
            let name = app?.localizedName ?? FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            result.append(TaskbarEntry(id: bid, url: url, name: name, app: app, pinned: true))
        }
        for app in running where !used.contains(app.processIdentifier) {
            result.append(TaskbarEntry(id: app.bundleIdentifier ?? "pid-\(app.processIdentifier)",
                                       url: app.bundleURL, name: app.localizedName ?? L("App"), app: app, pinned: false))
        }
        return result
    }

    /// Symbole für eine Taskleiste. Zweit-Taskleisten zeigen je nach Einstellung alles oder nur Apps,
    /// die gerade ein Fenster auf ihrem Bildschirm haben.
    func entries(for display: CGDirectDisplayID?) -> [TaskbarEntry] {
        guard let display, !Settings.shared.secondaryShowsAll else { return entries }
        let pids = WindowScreens.shared.pids(on: display)
        return entries.filter { e in e.app.map { pids.contains($0.processIdentifier) } ?? false }
    }

    func startItems() -> [AppItem] {
        pinnedStart.compactMap { bid in allApps.first { $0.bundleID == bid } }
    }

    // MARK: Aktionen

    func click(_ entry: TaskbarEntry) {
        // Klick auf die aktive App: aktuelles Fenster minimieren (wie bei Windows)
        if let app = entry.app, app.processIdentifier == frontmostPID, !app.isHidden, app.isActive,
           Self.hasVisibleWindow(app) {
            let el = AXUIElementCreateApplication(app.processIdentifier)
            if AXIsProcessTrusted(), let ref = el.attr(kAXFocusedWindowAttribute) {
                let w = ref as! AXUIElement
                if Settings.shared.minimizeToTaskbar {
                    MinimizeManager.shared.minimize(w)
                } else {
                    AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
                }
            } else {
                app.hide()
            }
            return
        }
        if let app = entry.app, !Self.hasVisibleWindow(app), MinimizeManager.shared.restoreLatest(pid: app.processIdentifier) {
            app.activate()
            return
        }
        if let app = entry.app { WindowRim.shared.expect(app.processIdentifier) }
        guard let url = entry.url else { entry.app?.activate(); return }
        launch(url)
    }

    /// Hat die App mindestens ein sichtbares (nicht minimiertes) Fenster?
    static func hasVisibleWindow(_ app: NSRunningApplication) -> Bool {
        guard AXIsProcessTrusted() else { return true }
        let el = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(el, 0.2)
        guard let ws = el.attr(kAXWindowsAttribute) as? [AXUIElement] else { return true }
        return ws.contains { w in
            w.string(kAXSubroleAttribute) == (kAXStandardWindowSubrole as String) &&
            ((w.attr(kAXMinimizedAttribute) as? Bool) ?? false) == false &&
            !MinimizeManager.shared.isParked(w)
        }
    }

    func launch(_ url: URL) {
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: cfg) { _, _ in }
    }

    func toggleTaskbarPin(_ bid: String) {
        if let i = pinnedTaskbar.firstIndex(of: bid) { pinnedTaskbar.remove(at: i) } else { pinnedTaskbar.append(bid) }
    }

    func toggleStartPin(_ bid: String) {
        if let i = pinnedStart.firstIndex(of: bid) { pinnedStart.remove(at: i) } else { pinnedStart.append(bid) }
    }

    /// Verschiebt ein angeheftetes Symbol um eine Position nach links (-1) oder rechts (+1).
    @discardableResult
    func movePinnedStep(_ bid: String, _ step: Int) -> Bool {
        let visible = pinnedTaskbar.filter { id in entries.contains { $0.id == id && $0.pinned } }
        guard let i = visible.firstIndex(of: bid) else { return false }
        let j = i + step
        guard j >= 0, j < visible.count else { return false }
        guard let a = pinnedTaskbar.firstIndex(of: bid), let b = pinnedTaskbar.firstIndex(of: visible[j]) else { return false }
        withAnimation(.easeOut(duration: 0.18)) { pinnedTaskbar.swapAt(a, b) }
        return true
    }

    func movePinned(_ bid: String, before target: String) {
        guard bid != target, let from = pinnedTaskbar.firstIndex(of: bid) else { return }
        var list = pinnedTaskbar
        list.remove(at: from)
        if let to = list.firstIndex(of: target) { list.insert(bid, at: to) } else { list.append(bid) }
        pinnedTaskbar = list
    }
}

// MARK: - Dock

enum DockManager {
    private static let d = UserDefaults.standard

    static func apply(hidden: Bool) {
        if hidden {
            if d.object(forKey: "savedDockAutohide") == nil {
                d.set(readDock("autohide") ?? "0", forKey: "savedDockAutohide")
                d.set(readDock("autohide-delay") ?? "", forKey: "savedDockDelay")
            }
            run("/usr/bin/defaults", ["write", "com.apple.dock", "autohide", "-bool", "true"])
            run("/usr/bin/defaults", ["write", "com.apple.dock", "autohide-delay", "-float", "1000"])
            run("/usr/bin/defaults", ["write", "com.apple.dock", "autohide-time-modifier", "-float", "0"])
        } else {
            guard let savedHide = d.string(forKey: "savedDockAutohide") else { return }
            let delay = d.string(forKey: "savedDockDelay") ?? ""
            run("/usr/bin/defaults", ["write", "com.apple.dock", "autohide", "-bool", savedHide == "1" ? "true" : "false"])
            if delay.isEmpty {
                run("/usr/bin/defaults", ["delete", "com.apple.dock", "autohide-delay"])
            } else {
                run("/usr/bin/defaults", ["write", "com.apple.dock", "autohide-delay", "-float", delay])
            }
            run("/usr/bin/defaults", ["delete", "com.apple.dock", "autohide-time-modifier"])
            d.removeObject(forKey: "savedDockAutohide")
            d.removeObject(forKey: "savedDockDelay")
        }
        run("/usr/bin/killall", ["Dock"])
    }

    private static func readDock(_ key: String) -> String? {
        let out = run("/usr/bin/defaults", ["read", "com.apple.dock", key])
        let s = out.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty || s.contains("does not exist") ? nil : s
    }

    @discardableResult
    static func run(_ path: String, _ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        do { try p.run() } catch { return "" }
        p.waitUntilExit()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }
}

// MARK: - Menüleiste

enum MenuBarManager {
    private static let d = UserDefaults.standard

    static var isAutoHidden: Bool {
        // Global gelesen (eine Suite „NSGlobalDomain“ lässt macOS nicht zu)
        (CFPreferencesCopyAppValue("_HIHideMenuBar" as CFString, kCFPreferencesAnyApplication) as? Bool) ?? false
    }

    static func apply(hidden: Bool) {
        if hidden {
            if d.object(forKey: "savedMenuBarHidden") == nil { d.set(isAutoHidden, forKey: "savedMenuBarHidden") }
            set(true)
        } else {
            guard d.object(forKey: "savedMenuBarHidden") != nil else { set(false); return }
            set(d.bool(forKey: "savedMenuBarHidden"))
            d.removeObject(forKey: "savedMenuBarHidden")
        }
    }

    private static func set(_ hide: Bool) {
        // Offizieller Weg (wie in den Systemeinstellungen), wirkt sofort
        var err: NSDictionary?
        NSAppleScript(source: "tell application \"System Events\" to tell dock preferences to set autohide menu bar to \(hide)")?
            .executeAndReturnError(&err)
        if err != nil {
            // Fallback ohne Automations-Erlaubnis
            DockManager.run("/usr/bin/defaults", ["write", "NSGlobalDomain", "_HIHideMenuBar", "-bool", hide ? "true" : "false"])
            DistributedNotificationCenter.default().postNotificationName(
                NSNotification.Name("AppleInterfaceMenuBarHidingChangedNotification"), object: nil, userInfo: nil, deliverImmediately: true)
        }
    }
}

// MARK: - System

enum SystemActions {
    static func appleScript(_ src: String) {
        DispatchQueue.global().async {
            var err: NSDictionary?
            NSAppleScript(source: src)?.executeAndReturnError(&err)
        }
    }

    static func sleep() { DockManager.run("/usr/bin/pmset", ["sleepnow"]) }
    static func restart() { SystemLook.shared.play("off"); appleScript("tell application \"System Events\" to restart") }
    static func shutdown() { SystemLook.shared.play("off"); appleScript("tell application \"System Events\" to shut down") }
    static func logout() { appleScript("tell application \"System Events\" to log out") }
    static func lock() {
        appleScript("tell application \"System Events\" to keystroke \"q\" using {control down, command down}")
    }

    static func missionControl() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Mission Control.app"))
    }

    static func showDesktop() { MinimizeManager.shared.toggleDesktop() }

    static func openSettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:\(pane)") { NSWorkspace.shared.open(url) }
    }

    static func getVolume() -> Double {
        var err: NSDictionary?
        let r = NSAppleScript(source: "output volume of (get volume settings)")?.executeAndReturnError(&err)
        return Double(r?.int32Value ?? 50)
    }

    static func setVolume(_ v: Double) {
        appleScript("set volume output volume \(Int(v))")
    }
}

struct BatteryInfo {
    let percent: Int
    let charging: Bool

    static func current() -> BatteryInfo? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for ps in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
                  (desc[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            let cur = desc[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max = desc[kIOPSMaxCapacityKey] as? Int ?? 100
            let charging = (desc[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            return BatteryInfo(percent: max > 0 ? cur * 100 / max : cur, charging: charging)
        }
        return nil
    }

    var symbol: String {
        if charging { return "battery.100percent.bolt" }
        switch percent {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }
}

/// Welche App gerade Fenster auf welchem Bildschirm hat (für die Zweit-Taskleisten).
final class WindowScreens: ObservableObject {
    static let shared = WindowScreens()
    @Published private(set) var map: [CGDirectDisplayID: Set<pid_t>] = [:]
    private var timer: Timer?

    private init() {
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func pids(on display: CGDirectDisplayID) -> Set<pid_t> { map[display] ?? [] }

    func refresh() {
        let screens = NSScreen.screens.map { ($0.displayID, $0.cgFrame) }
        guard screens.count > 1 else { if !map.isEmpty { map = [:] }; return }
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        var m: [CGDirectDisplayID: Set<pid_t>] = [:]
        for w in list {
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
            let r = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
            guard r.width > 60, r.height > 60 else { continue }
            let c = CGPoint(x: r.midX, y: r.midY)
            if let s = screens.first(where: { $0.1.contains(c) }) { m[s.0, default: []].insert(pid) }
        }
        if m != map { map = m }
    }
}
