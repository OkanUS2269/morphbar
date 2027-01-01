import AppKit
import ServiceManagement
import SwiftUI

// MARK: - Fenster

enum SettingsWindow {
    private static var window: NSWindow?

    static func show() {
        if window == nil {
            let vis = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 900, height: 700)
            let size = NSSize(width: min(840, vis.width - 40), height: min(640, vis.height - 40))
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Morphbar"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: SettingsView())
            host.sizingOptions = []
            w.contentView = host
            w.contentMinSize = NSSize(width: 700, height: 440)
            w.setContentSize(size)
            w.center()
            // Zuletzt gewählte Größe und Position merken
            w.setFrameAutosaveName("TaskleisteSettingsWindow")
            // Nach dem Wiederherstellen trotzdem auf den Bildschirm passen
            if w.frame.height > vis.height { w.setFrame(NSRect(x: w.frame.minX, y: vis.minY + 20, width: w.frame.width, height: vis.height - 40), display: false) }
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

// MARK: - Seiten

enum SettingsPage: String, CaseIterable, Identifiable {
    case design, behavior, general
    var id: String { rawValue }

    var title: String {
        switch self {
        case .design: return L("Design")
        case .behavior: return L("Fenster & Verhalten")
        case .general: return L("Allgemein")
        }
    }
    var symbol: String {
        switch self {
        case .design: return "paintpalette.fill"
        case .behavior: return "macwindow"
        case .general: return "gearshape.fill"
        }
    }
    var color: Color {
        switch self {
        case .design: return .purple
        case .behavior: return .orange
        case .general: return .gray
        }
    }
    /// Abschnitte, zu denen die Knöpfe oben springen
    var parts: [SettingsPart] {
        switch self {
        case .design: return [.style, .saved, .bar, .colors, .icons, .sounds]
        case .behavior: return [.windows, .hiding, .dock, .screens]
        case .general: return []
        }
    }
}

enum SettingsPart: String, Identifiable {
    case style, saved, bar, colors, icons, sounds, windows, hiding, dock, screens
    var id: String { rawValue }
    var title: String {
        switch self {
        case .style: return L("Stil")
        case .saved: return L("Meine Designs")
        case .bar: return L("Leiste")
        case .colors: return L("Farben & Hintergrund")
        case .icons: return L("Icons & Ordner")
        case .sounds: return L("Töne")
        case .windows: return L("Fenster")
        case .hiding: return L("Ausblenden")
        case .dock: return L("Dock & Menüleiste")
        case .screens: return L("Bildschirme")
        }
    }
}

struct SettingsView: View {
    @AppStorage("settingsPage") private var stored = SettingsPage.design.rawValue
    @ObservedObject private var settings = Settings.shared
    private var page: SettingsPage { SettingsPage(rawValue: stored) ?? .design }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Color.primary.opacity(0.10)).frame(width: 1)
            ScrollViewReader { scroll in
                VStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 11) {
                        Text(page.title).font(.system(size: 24, weight: .bold))
                        if !page.parts.isEmpty {
                            ScrollView(.horizontal) {
                                HStack(spacing: 6) {
                                    ForEach(page.parts) { p in
                                        JumpButton(title: p.title) { withAnimation(.easeInOut(duration: 0.3)) { scroll.scrollTo(p, anchor: .top) } }
                                    }
                                }
                            }
                            .scrollIndicators(.never)
                        }
                    }
                    .frame(maxWidth: 680, alignment: .leading)
                    .padding(.horizontal, 28).padding(.top, 30).padding(.bottom, 12)
                    Rectangle().fill(Color.primary.opacity(0.10)).frame(height: 1)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 26) {
                            if !settings.enabled, page != .general {
                                Label(L("Der Windows-Stil ist aus. Deine Einstellungen sind gespeichert und gelten wieder, sobald du ihn links oben einschaltest."), systemImage: "info.circle")
                                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                            // Aus: Änderungen würden sonst sofort auf macOS wirken
                            content.disabled(!settings.enabled && page != .general).opacity(!settings.enabled && page != .general ? 0.5 : 1)
                        }
                        .frame(maxWidth: 680, alignment: .leading)
                        .padding(.horizontal, 28).padding(.top, 8).padding(.bottom, 28)
                        .frame(maxWidth: .infinity)
                    }
                    .id(page)
                }
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .ignoresSafeArea()
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                StartLogo(size: 30)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Morphbar").font(.system(size: 14, weight: .semibold))
                    Text(L("Einstellungen")).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8).padding(.bottom, 12)
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(L("Windows-Stil")).font(.system(size: 13, weight: .semibold))
                    Text(settings.enabled ? L("Eingeschaltet") : L("Aus, wie normales macOS")).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Toggle(L("Windows-Stil"), isOn: $settings.enabled).toggleStyle(.switch).labelsHidden()
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.06)))
            .padding(.bottom, 12)
            ForEach(SettingsPage.allCases) { p in
                if p == .general { Spacer().frame(height: 10) }
                SidebarRow(page: p, selected: p == page) { stored = p.rawValue }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).padding(.top, 52).padding(.bottom, 12)
        .frame(width: 214)
        .frame(maxHeight: .infinity)
        .background(VisualEffect(material: .sidebar))
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .design: DesignPage()
        case .behavior: BehaviorPage()
        case .general: GeneralPage()
        }
    }
}

private struct SidebarRow: View {
    let page: SettingsPage, selected: Bool
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: page.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(page.color.gradient))
                Text(page.title).foregroundStyle(selected ? Color.white : Color.primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(selected ? Color.accentColor : Color.primary.opacity(hover ? 0.07 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Bausteine

/// Springt auf einer langen Seite zum Abschnitt
private struct JumpButton: View {
    let title: String, action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1).fixedSize()
                .padding(.horizontal, 10).frame(height: 24)
                .background(Capsule().fill(Color.primary.opacity(hover ? 0.14 : 0.07))).contentShape(Capsule())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
    }
}

/// Abschnitt einer Seite mit großer Überschrift
private struct Part<Content: View>: View {
    let part: SettingsPart
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(part.title).font(.system(size: 17, weight: .semibold)).padding(.leading, 4).accessibilityAddTraits(.isHeader)
            content
        }
        .padding(.top, 14)
        .id(part)
    }
}

/// Gruppe zusammengehöriger Einstellungen mit Überschrift
private struct Card<Content: View>: View {
    var title: String? = nil
    var note: String? = nil
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title { Text(title).font(.system(size: 13, weight: .semibold)).padding(.leading, 4) }
            VStack(spacing: 0) { content }
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
            if let note { Text(note).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4) }
        }
    }
}

/// Zeile: links Name und kurze Erklärung, rechts das Bedienelement
private struct Row<Control: View>: View {
    let title: String
    var detail: String? = nil
    var first = false
    @ViewBuilder var control: Control
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            .opacity(enabled ? 1 : 0.5)
            Spacer(minLength: 8)
            control.labelsHidden()
        }
        .padding(.horizontal, 14).padding(.vertical, 9).frame(minHeight: 42)
        .overlay(alignment: .top) { if !first { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1).padding(.leading, 14) } }
    }
}

private struct SwitchRow: View {
    let title: String
    var detail: String? = nil
    var first = false
    @Binding var isOn: Bool
    var body: some View {
        Row(title: title, detail: detail, first: first) { Toggle(title, isOn: $isOn).toggleStyle(.switch).controlSize(.small) }
    }
}

private struct MenuRow<T: Hashable, Options: View>: View {
    let title: String
    var detail: String? = nil
    var first = false
    @Binding var selection: T
    @ViewBuilder var options: Options
    var body: some View {
        Row(title: title, detail: detail, first: first) { Picker(title, selection: $selection) { options }.pickerStyle(.menu).fixedSize() }
    }
}

private struct SegmentRow<T: Hashable, Options: View>: View {
    let title: String
    var detail: String? = nil
    var first = false
    @Binding var selection: T
    @ViewBuilder var options: Options
    var body: some View {
        Row(title: title, detail: detail, first: first) { Picker(title, selection: $selection) { options }.pickerStyle(.segmented).fixedSize() }
    }
}

// MARK: - Design

/// Alles, was das Aussehen betrifft, auf einer Seite
private struct DesignPage: View {
    @ObservedObject private var settings = Settings.shared
    @ObservedObject private var folders = FolderIcons.shared
    var body: some View {
        let dark = SystemLook.wantsDark(settings.taskbarStyle), tones = SystemLook.shared.hasSounds
        Part(part: .style) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 12)], alignment: .leading, spacing: 12) {
                StyleCard(style: .win11, originals: settings.originalLogos, selected: settings.taskbarStyle == .win11 && !settings.glass) { settings.glass = false; settings.taskbarStyle = .win11 }
                StyleCard(style: .win11, glass: true, originals: settings.originalLogos, selected: settings.liquid) { settings.glass = true; settings.taskbarStyle = .win11 }
                ForEach(TaskbarStyle.allCases.filter { $0 != .win11 }) { s in
                    StyleCard(style: s, originals: settings.originalLogos, selected: settings.taskbarStyle == s) { settings.taskbarStyle = s }
                }
            }
        }
        Part(part: .saved) { SavedDesigns() }
        Part(part: .bar) {
        Card {
            SegmentRow(title: L("Symbolgröße"), detail: L("Die Höhe der Taskleiste passt sich an."), first: true, selection: $settings.iconSize) {
                Text(L("Klein")).tag(28.0); Text(L("Mittel")).tag(32.0); Text(L("Groß")).tag(36.0); Text(L("Sehr groß")).tag(42.0)
            }
            SegmentRow(title: L("Ausrichtung"), detail: settings.taskbarStyle.forcesLeft ? L("Im Stil „\(settings.taskbarStyle.label)“ stehen die Symbole immer links.") : nil, selection: $settings.alignment) {
                ForEach(IconAlignment.allCases) { Text($0.label).tag($0) }
            }
            .disabled(settings.taskbarStyle.forcesLeft)
            SwitchRow(title: L("„Aktive Anwendungen“ anzeigen"), detail: L("Öffnet Mission Control."), isOn: $settings.showTaskViewButton)
            SwitchRow(title: L("Sekunden in der Uhr"), isOn: $settings.showSeconds)
        }
        if !settings.taskbarStyle.searchOptions.isEmpty {
        Card(title: L("Suche")) {
            SwitchRow(title: L("Suche anzeigen"), first: true, isOn: $settings.showSearchButton)
            if let shown = settings.search {
                MenuRow(title: L("Darstellung"), selection: Binding(get: { shown }, set: { settings.search = $0 })) { ForEach(settings.taskbarStyle.searchOptions) { Text($0.label).tag($0) } }
                if shown != .icon, !settings.liquid {
                    MenuRow(title: L("Farbe des Suchfelds"), selection: $settings.searchBoxTheme) {
                        ForEach(ThemeMode.allCases) { Text($0 == .auto ? L("Wie Taskleiste") : $0.label).tag($0) }
                    }
                }
            }
        }
        }
        Card(title: L("Wetter"), note: L("Wetterdaten von Open-Meteo. Dein Standort wird dafür auf etwa 1 km gerundet.")) {
            SwitchRow(title: L("Wetter in der Taskleiste anzeigen"), first: true, isOn: $settings.showWeather)
            if settings.showWeather {
                MenuRow(title: L("Position"), detail: settings.alignment == .left || settings.taskbarStyle.forcesLeft ? L("Stehen die Symbole links, ist das Wetter immer rechts.") : nil, selection: $settings.weatherPosition) {
                    Text(L("Links am Rand")).tag("left")
                    Text(L("Rechts neben dem Infobereich")).tag("right")
                }
                Row(title: L("Ort"), detail: L("Leer lassen für den aktuellen Standort.")) {
                    TextField(L("Ort"), text: $settings.weatherCity, prompt: Text(L("Aktueller Standort"))).textFieldStyle(.roundedBorder).frame(width: 190)
                }
            }
        }
        Tip(L("Mit einem Rechtsklick auf ein Symbol heftest du Apps an oder löst sie. Angeheftete Symbole lassen sich ziehen."))
        }
        Part(part: .colors) {
        Card(title: L("Taskleiste")) {
            SegmentRow(title: L("Farbschema"), first: true, selection: $settings.taskbarTheme) {
                ForEach(ThemeMode.allCases) { Text($0.label).tag($0) }
            }
            if settings.taskbarStyle == .horizon {
                SwitchRow(title: L("Bei maximierten Fenstern in Fensterfarbe"), detail: CGPreflightScreenCaptureAccess() ? L("Der Bereich hinter der Leiste nimmt die Hintergrundfarbe des Fensters an.") : L("Braucht die Erlaubnis „Bildschirmaufnahme“ in den Systemeinstellungen."), isOn: $settings.barWindowColor)
            }
            if settings.taskbarStyle == .win7 {
                Row(title: L("Glas-Transparenz"), detail: L("Links kräftiges Glas, rechts fast durchsichtig.")) {
                    Slider(value: $settings.aeroTransparency, in: 0...1).frame(width: 190)
                }
            }
            if settings.taskbarStyle == .win11, !settings.glass {
                SwitchRow(title: L("Mica-Hintergrund"), detail: L("Färbt die Leiste nach deinem Hintergrundbild, statt durchsichtig zu sein."), isOn: $settings.micaBackground)
            }
        }
        Card(title: "macOS", note: L("Beim Ausschalten kommt zurück, was vorher eingestellt war.")) {
            SwitchRow(title: L("Hintergrundbild zum Stil"), detail: settings.originalLogos && settings.taskbarStyle != .linux && settings.taskbarStyle != .horizon ? L("Das Original von \(settings.taskbarStyle.label).") : L("Ein eigenes, gezeichnetes Bild."), first: true, isOn: $settings.lookWallpaper)
            SwitchRow(title: L("Hell oder Dunkel zum Stil"), detail: settings.taskbarStyle.followsMac ? L("Diesen Stil gibt es hell und dunkel, deine Wahl bleibt.") : dark ? L("\(settings.taskbarStyle.label) ist dunkel. Gilt für ganz macOS.") : L("\(settings.taskbarStyle.label) ist hell. Gilt für ganz macOS."), isOn: $settings.lookAppearance)
            SwitchRow(title: L("Blaue Akzentfarbe"), detail: L("Knöpfe und Auswahl in allen Apps. Manche Apps übernehmen das erst nach einem Neustart."), isOn: $settings.lookAccent)
            SwitchRow(title: L("Hellen Rand bei maximierten Fenstern verdecken"), detail: L("macOS zeichnet im dunklen Modus eine helle Linie um jedes Fenster. Bei maximierten Fenstern liegt darüber eine dunkle, kleine Fenster behalten ihren Rand."), isOn: $settings.hideRim)
        }
        Card(title: L("Tieferes Schwarz"), note: settings.deepBlack ? L("Gilt auch für Videos, Fotos und Spiele: Je stärker, desto mehr Details gehen in dunklen Szenen verloren. Auf Bildschirmfotos sieht man es nicht.") : nil) {
            SwitchRow(title: L("Dunkles Grau schwärzer machen"), detail: L("Auf dem ganzen Bildschirm und in allen Apps. Helle Farben bleiben gleich."), first: true, isOn: $settings.deepBlack)
            if settings.deepBlack {
                Row(title: L("Stärke")) { Slider(value: $settings.deepBlackAmount, in: 0.1...1).frame(width: 190) }
            }
        }
        }
        Part(part: .icons) {
        Card(title: L("Icons"), note: L("Windows, macOS und KDE sind Marken ihrer Inhaber.")) {
            SwitchRow(title: L("Original-Logos und -Icons"), detail: L("Ausgeschaltet werden eigene, nachgezeichnete Symbole verwendet."), first: true, isOn: $settings.originalLogos)
            SwitchRow(title: L("App-Icons an den Stil anpassen"), detail: L("Mac-Apps bekommen ihr Gegenstück im gewählten Stil, andere werden freigestellt."), isOn: $settings.styledAppIcons)
        }
        Card(title: L("Ordner"), note: L("Auch neue Ordner werden gefärbt. Eigene Ordnersymbole und Git-Projekte bleiben, wie sie sind. In jedem gefärbten Ordner liegt eine unsichtbare Datei „Icon“.")) {
            SwitchRow(title: L("Ordner im Stil färben"), detail: settings.taskbarStyle == .linux || settings.taskbarStyle == .horizon ? L("In diesem Stil bleiben die Ordner blau.") : settings.folderIcons ? L("Gefärbte Ordner: \(folders.count)") : L("Im Finder gelb wie in \(settings.taskbarStyle.label)."), first: true, isOn: $settings.folderIcons)
            if settings.folderIcons {
                ForEach(FolderPlace.allCases) { p in
                    SwitchRow(title: p.label, detail: folders.blocked.contains(p) ? L("Kein Zugriff. Erlaube ihn in den Systemeinstellungen unter „Datenschutz & Sicherheit“ → „Dateien & Ordner“.") : nil, isOn: Binding(
                        get: { settings.folderPlaces.contains(p.rawValue) },
                        set: { if $0 { settings.folderPlaces.insert(p.rawValue) } else { settings.folderPlaces.remove(p.rawValue) } }))
                }
            }
        }
        Card(title: L("Finder-Seitenleiste"), note: L("Auch die Markierung ausgewählter Dateien wird im Finder gelb. Andere Apps bleiben, wie sie sind.")) {
            SwitchRow(title: L("Gelbe Symbole in der Seitenleiste"), detail: settings.taskbarStyle.blueFolders ? L("In diesem Stil bleiben sie blau.") : L("Schreibtisch, Downloads, Dokumente und alle anderen Einträge."), first: true, isOn: $settings.folderSidebar)
        }
        }
        Part(part: .sounds) {
        Card(note: tones ? nil : L("Für diesen Stil gibt es keine Töne, es bleibt bei denen von macOS.")) {
            SwitchRow(title: L("Systemtöne zum Stil"), detail: L("Warnton, Laufwerk anschließen und auswerfen, Herunterfahren."), first: true, isOn: $settings.lookSounds)
            SwitchRow(title: L("Startmelodie"), detail: L("Nach dem Hochfahren und beim Wechseln des Stils."), isOn: $settings.lookStartSound)
            Row(title: L("Anhören")) {
                HStack(spacing: 8) {
                    Button(L("Startmelodie")) { SystemLook.shared.play("start", force: true) }
                    Button(L("Warnton")) { SystemLook.shared.play("alert", force: true) }
                }
                .disabled(!tones)
            }
        }
        }
    }
}

/// Auswahlkarte mit kleiner Vorschau der Taskleiste
private struct StyleCard: View {
    let style: TaskbarStyle
    var glass = false
    let originals: Bool, selected: Bool
    /// Für gespeicherte Designs: eigener Name und eigenes Hintergrundbild
    var title: String? = nil
    var picture: NSImage? = nil
    let action: () -> Void
    @State private var hover = false

    private static var cache: [String: NSImage] = [:]
    private func icon(_ k: StyledAppIcon.Kind) -> NSImage {
        let key = "\(style.rawValue)/\(k.rawValue)/\(originals)"
        if let i = Self.cache[key] { return i }
        let i = (originals ? StyledAppIcon.originalFile(k, style: style) : nil) ?? StyledAppIcon.draw(k, style: style)
        Self.cache[key] = i
        return i
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                ZStack(alignment: .bottom) {
                    Color.clear.overlay { if let t = picture ?? SystemLook.shared.thumbnail(style) { Image(nsImage: t).resizable().interpolation(.high).scaledToFill() } else { wallpaper } }.clipped()
                    miniBar.frame(height: 22)
                }
                .frame(height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.15), lineWidth: 1))
                .padding(3)
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(selected ? Color.accentColor : Color.primary.opacity(hover ? 0.18 : 0), lineWidth: 3))
                HStack(spacing: 5) {
                    if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
                    Text(label).fontWeight(selected ? .semibold : .regular).lineLimit(1)
                }
                .font(.system(size: 12))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .accessibilityLabel(label).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var label: String { title ?? styleLabel }
    private var styleLabel: String { glass ? L("\(style.label) Glas") : style.label }

    private var wallpaper: some View {
        let c: [UInt32]
        switch style {
        case .win11: c = [0x9CC8F5, 0x2F6FE0]
        case .win10: c = [0x0B2A4A, 0x1C86D1]
        case .win7: c = [0x1B6FB5, 0x6CC3E8]
        case .xp: c = [0x5B94E8, 0xB9D6F7]
        case .linux: c = [0x3B2A6B, 0x2A8FB5]
        case .horizon: c = [0x9CC4F4, 0xFBDCCB]
        }
        return LinearGradient(colors: c.map { Color(hex: $0) }, startPoint: .topLeading, endPoint: .bottomTrailing).overlay(alignment: .bottom) {
            if style == .xp { Ellipse().fill(LinearGradient(colors: [Color(hex: 0x8CC84B), Color(hex: 0x4E8F25)], startPoint: .top, endPoint: .bottom)).frame(width: 300, height: 90).offset(x: 40, y: 48) }
        }
    }

    @ViewBuilder private var miniBar: some View {
        if style == .horizon { HorizonMini() } else { windowsBar }
    }
    private var windowsBar: some View {
        HStack(spacing: 5) {
            start
            ForEach([StyledAppIcon.Kind.folder, .browser, .mail], id: \.self) { Image(nsImage: icon($0)).resizable().interpolation(.high).frame(width: 15, height: 15) }
        }
        .padding(.horizontal, style == .xp ? 0 : 5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: style == .win11 ? .center : .leading)
        .background(barFill)
    }

    @ViewBuilder private var barFill: some View {
        switch style {
        case .win11 where glass:
            LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.14), .white.opacity(0.28)], startPoint: .top, endPoint: .bottom)
                .overlay(Rectangle().fill(Color.white.opacity(0.9)).frame(height: 1), alignment: .top)
        case .win11: Color(white: 0.95).opacity(0.88)
        case .win10: Color(white: 0.09).opacity(0.94)
        case .win7:
            LinearGradient(colors: [.white.opacity(0.45), Color(hex: 0x2A5C8C).opacity(0.55), Color(hex: 0x1D4A78).opacity(0.6)], startPoint: .top, endPoint: .bottom)
                .overlay(Rectangle().fill(Color.white.opacity(0.5)).frame(height: 0.5), alignment: .top)
        case .xp: LinearGradient(colors: [Color(hex: 0x4A8BF5), Color(hex: 0x245EDC), Color(hex: 0x1C4BBD)], startPoint: .top, endPoint: .bottom)
        case .linux: Color(hex: 0x232629)
        case .horizon: Color.clear
        }
    }

    @ViewBuilder private var start: some View {
        switch style {
        case .win11:
            if originals, OriginalLogo.win11.image != nil { OriginalLogo.win11.view(size: 12) } else { StartLogo(size: 14) }
        case .win10:
            if originals, OriginalLogo.win10.image != nil { OriginalLogo.win10.view(size: 11, tint: .white) } else { GridGlyph(size: 10, color: .white) }
        case .win7:
            if originals, let orb = OriginalOrb.image(0) { Image(nsImage: orb).resizable().interpolation(.high).frame(width: 30, height: 30).frame(width: 21, height: 21) }
            else { StartOrb(size: 19, glow: false) }
        case .xp: XPStartButton(height: 22, pressed: false, hover: false, flag: originals)
        case .horizon: EmptyView()
        case .linux:
            if originals, OriginalLogo.kde.image != nil { OriginalLogo.kde.view(size: 15) }
            else { Circle().fill(Color.accentColor).overlay(GridGlyph(size: 7)).frame(width: 14, height: 14) }
        }
    }
}

// MARK: - Meine Designs

private struct SavedDesigns: View {
    @ObservedObject private var settings = Settings.shared
    @ObservedObject private var store = DesignStore.shared
    @State private var name = ""
    @State private var renaming: Design?
    @State private var newName = ""
    @State private var replacing: Design?
    @State private var deleting: Design?

    var body: some View {
        if let p = store.problem {
            Label(p, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        }
        VStack(alignment: .leading, spacing: 7) {
            if store.designs.isEmpty {
                Text(L("Noch keine. Stell dir alles so ein, wie es dir gefällt, und speichere es hier.")).foregroundStyle(.secondary).padding(.leading, 4)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 12)], alignment: .leading, spacing: 12) {
                    ForEach(store.designs) { x in
                        StyleCard(style: x.style, glass: x.glass, originals: x.values["originalLogos"] == .flag(true), selected: store.isActive(x), title: x.name, picture: store.thumbnail(x)) { store.apply(x) }
                            .overlay(alignment: .topTrailing) {
                                Menu { actions(x) } label: {
                                    Image(systemName: "ellipsis").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                                        .frame(width: 24, height: 20).background(Capsule().fill(.black.opacity(0.55))).contentShape(Capsule())
                                }
                                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().padding(9)
                                .accessibilityLabel(L("Optionen für \(x.name)"))
                            }
                            .contextMenu { actions(x) }
                    }
                }
                Text(L("Ein Klick wendet das Design an. Über die drei Punkte kannst du es umbenennen, aktualisieren oder löschen."))
                    .font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 4)
            }
        }
        Card(title: L("Aktuelles Aussehen speichern"), note: L("Merkt sich das ganze Aussehen samt Dock, Menüleiste und Hintergrundbild.")) {
            HStack(spacing: 10) {
                TextField(L("Name"), text: $name, prompt: Text(store.suggestion)).textFieldStyle(.roundedBorder).onSubmit(save)
                Button(L("Speichern"), action: save).buttonStyle(.borderedProminent).disabled(store.saving)
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
        }
        .alert(L("Design umbenennen"), isPresented: shown($renaming), presenting: renaming) { x in
            TextField(L("Name"), text: $newName)
            Button(L("Umbenennen")) { store.rename(x, newName) }
            Button(L("Abbrechen"), role: .cancel) {}
        }
        .alert(L("Design überschreiben?"), isPresented: shown($replacing), presenting: replacing) { x in
            Button(L("Überschreiben")) { store.overwrite(x) }
            Button(L("Abbrechen"), role: .cancel) {}
        } message: { x in Text(L("„\(x.name)“ bekommt das Aussehen, das gerade eingestellt ist.")) }
        .alert(L("Design löschen?"), isPresented: shown($deleting), presenting: deleting) { x in
            Button(L("Löschen"), role: .destructive) { store.delete(x) }
            Button(L("Abbrechen"), role: .cancel) {}
        } message: { x in Text(L("„\(x.name)“ wird gelöscht. Dein aktuelles Aussehen ändert sich nicht.")) }
    }

    @ViewBuilder private func actions(_ x: Design) -> some View {
        Button(L("Anwenden")) { store.apply(x) }
        Button(L("Umbenennen …")) { newName = x.name; renaming = x }
        Button(L("Mit aktuellem Aussehen überschreiben …")) { replacing = x }
        Divider()
        Button(L("Löschen …"), role: .destructive) { deleting = x }
    }

    private func save() {
        guard !store.saving else { return }
        store.save(name: name)
        name = ""
    }

    private func shown(_ b: Binding<Design?>) -> Binding<Bool> { Binding(get: { b.wrappedValue != nil }, set: { if !$0 { b.wrappedValue = nil } }) }
}

// MARK: - Fenster & Verhalten

private struct BehaviorPage: View {
    @ObservedObject private var settings = Settings.shared
    var body: some View {
        Part(part: .windows) {
        if settings.altTab || settings.keepWindowsAbove || settings.greenButtonMaximizes || settings.minimizeToTaskbar { AccessRow(onlyIfMissing: true) }
        Card(title: L("Fensterknöpfe")) {
            Row(title: L("Roter Knopf"), detail: L("Mit ⌥ schließt er nur das Fenster. Finder und Dialoge schließen immer normal."), first: true) {
                HStack(spacing: 8) { dot(.red); Picker(L("Roter Knopf"), selection: $settings.closeButtonMode) { Text(L("Nur Fenster schließen")).tag(CloseButtonMode.normal)
                    Text(L("Beenden beim letzten Fenster")).tag(CloseButtonMode.quitIfLastWindow)
                    Text(L("App immer beenden")).tag(CloseButtonMode.alwaysQuit) }.fixedSize() }
            }
            Row(title: L("Gelber Knopf: ohne Animation minimieren"), detail: L("Das Fenster verschwindet sofort in die Taskleiste.")) {
                HStack(spacing: 8) { dot(.yellow); Toggle(L("Ohne Animation minimieren"), isOn: $settings.minimizeToTaskbar).toggleStyle(.switch).controlSize(.small) }
            }
            Row(title: L("Grüner Knopf: maximieren statt Vollbild"), detail: L("Noch ein Klick stellt die alte Größe wieder her. Mit ⌥ gibt es normales Vollbild.")) {
                HStack(spacing: 8) { dot(.green); Toggle(L("Maximieren statt Vollbild"), isOn: $settings.greenButtonMaximizes).toggleStyle(.switch).controlSize(.small) }
            }
        }
        Card(title: L("Fenster wechseln"), note: settings.altTab ? L("Alt heißt auf der Mac-Tastatur ⌥. Pfeiltasten wählen, Esc bricht ab, Entf schließt das Fenster.") : nil) {
            SwitchRow(title: L("Alt + Tab wie in Windows"), detail: L("⌥ halten und Tab drücken. Zeigt alle Fenster im gewählten Stil."), first: true, isOn: $settings.altTab)
            if settings.altTab {
                SwitchRow(title: L("Auch für ⌘ Tab"), detail: L("Ersetzt den App-Wechsler von macOS."), isOn: $settings.altTabCommand)
                if !CGPreflightScreenCaptureAccess() {
                    Row(title: L("Vorschaubilder"), detail: L("Dafür braucht Morphbar die Freigabe „Bildschirmaufnahme“. Ohne sie siehst du App-Symbole.")) {
                        Button(L("Erlauben …")) { CGRequestScreenCaptureAccess(); SystemActions.openSettings("com.apple.preference.security?Privacy_ScreenCapture") }
                    }
                }
            }
        }
        }
        Part(part: .hiding) {
        Card(note: L("Fahr mit der Maus an den unteren Bildschirmrand, um die Taskleiste zurückzuholen.")) {
            SwitchRow(title: L("Immer automatisch ausblenden"), first: true, isOn: $settings.autoHide)
            SwitchRow(title: L("Bei Vollbild ausblenden"), isOn: $settings.hideInFullscreen)
            SwitchRow(title: L("Bei angehefteten oder maximierten Fenstern ausblenden"), detail: L("Diese Fenster reichen dann bis ganz nach unten."), isOn: $settings.hideWhenTiled)
        }
        Card {
            SwitchRow(title: L("Fenster über der Taskleiste halten"), detail: L("Maximierte Fenster enden oberhalb der Taskleiste, statt dahinter zu verschwinden."), first: true, isOn: $settings.keepWindowsAbove)
        }
        }
        Part(part: .dock) {
        Card(title: "Dock") { SwitchRow(title: L("Dock vollständig ausblenden"), first: true, isOn: $settings.hideDock) }
        Card(title: L("Menüleiste"), note: L("Die Menüleiste enthält die Menüs der Apps und lässt sich deshalb nicht ganz abschalten.")) {
            SwitchRow(title: L("Menüleiste automatisch ausblenden"), detail: settings.menuBarDelay >= Settings.optionOnly ? L("Halte ⌥ (Option) gedrückt und fahr an den oberen Rand, dann erscheint sie.") : L("Sie erscheint, wenn du mit der Maus an den oberen Rand fährst."), first: true, isOn: $settings.hideMenuBar)
            MenuRow(title: L("Einblenden"), detail: settings.menuBarDelay > 0 && settings.menuBarDelay < Settings.optionOnly ? L("Mit gedrückter Option-Taste (⌥) kommt sie sofort.") : nil, selection: $settings.menuBarDelay) {
                Text(L("Sofort (macOS-Standard)")).tag(0.0)
                Text(L("Nach 0,3 Sekunden")).tag(0.3)
                Text(L("Nach 0,5 Sekunden")).tag(0.5)
                Text(L("Nach 1 Sekunde")).tag(1.0)
                Text(L("Mit Option-Taste einblenden")).tag(Settings.optionOnly)
            }
        }
        Card(title: L("Beim Beenden")) {
            SwitchRow(title: L("Dock und Menüleiste wiederherstellen"), first: true, isOn: $settings.restoreDockOnQuit)
                .disabled(!settings.hideDock && !settings.hideMenuBar)
        }
        }
        Part(part: .screens) {
        Card(note: L("Die Haupt-Taskleiste zeigt immer alle Apps. Infobereich und Wetter gibt es nur dort.")) {
            SwitchRow(title: L("Taskleiste auf allen Bildschirmen"), first: true, isOn: $settings.taskbarOnAllScreens)
            if settings.taskbarOnAllScreens {
                MenuRow(title: L("Symbole auf weiteren Bildschirmen"), selection: $settings.secondaryShowsAll) {
                    Text(L("Nur Apps mit Fenstern dort")).tag(false)
                    Text(L("Alle Symbole")).tag(true)
                }
            }
        }
        }
    }
    private func dot(_ c: Color) -> some View { Circle().fill(c.gradient).frame(width: 12, height: 12) }
}

private struct Tip: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "lightbulb.fill").foregroundStyle(.yellow)
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 12)).padding(.horizontal, 4)
    }
}

/// Zeigt, ob die Bedienungshilfen freigegeben sind
private struct AccessRow: View {
    var onlyIfMissing = false
    @State private var trusted = AXIsProcessTrusted()
    private let timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()
    var body: some View {
        Group {
            if !(onlyIfMissing && trusted) {
                Card(title: onlyIfMissing ? nil : L("Berechtigungen")) {
                    Row(title: L("Bedienungshilfen"), detail: trusted ? L("Erlaubt. Damit kann Morphbar Fenster steuern.") : L("Fehlt noch. Ohne diese Freigabe kann Morphbar keine Fenster steuern."), first: true) {
                        if trusted { Image(systemName: "checkmark.circle.fill").font(.system(size: 17)).foregroundStyle(.green) }
                        else {
                            Button(L("Erlauben …")) {
                                WindowGuard.shared.start(prompt: true)
                                SystemActions.openSettings("com.apple.preference.security?Privacy_Accessibility")
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                }
            }
        }
        .onReceive(timer) { _ in trusted = AXIsProcessTrusted() }
    }
}

// MARK: - Allgemein

private struct GeneralPage: View {
    @State private var loginItem = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    var body: some View {
        Card(title: L("Start")) {
            SwitchRow(title: L("Bei der Anmeldung starten"), detail: loginError, first: true, isOn: Binding(get: { loginItem }, set: setLogin))
        }
        AccessRow()
        Card { Row(title: L("Alle Berechtigungen"), detail: L("Zeigt, was erlaubt ist, und fragt nach, was fehlt."), first: true) { Button(L("Anzeigen …")) { Welcome.shared.show() } } }
        Card(title: L("App")) {
            Row(title: L("Morphbar beenden"), detail: L("Dock und Menüleiste kommen zurück, wenn das unter „Fenster & Verhalten“ eingeschaltet ist."), first: true) {
                Button(L("Beenden")) { NSApp.terminate(nil) }
            }
        }
    }
    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch { loginError = L("Hat nicht geklappt: \(error.localizedDescription)") }
        loginItem = SMAppService.mainApp.status == .enabled
    }
}
