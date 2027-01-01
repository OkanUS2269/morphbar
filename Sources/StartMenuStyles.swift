import AppKit
import SwiftUI

/// Startmenüs im Stil von Windows 10, 7, XP und KDE. Nachempfunden – ohne Original-Logos.
struct ClassicStartMenu: View {
    let style: TaskbarStyle
    @ObservedObject var model = TaskbarModel.shared
    @ObservedObject var controller = StartMenuController.shared
    @Environment(\.colorScheme) private var scheme
    @State private var query = ""
    @State private var showAll = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        Group {
            switch style {
            case .win10: win10
            case .win7: win7
            case .xp: xp
            default: linux
            }
        }
        .onChange(of: controller.focusToken) { _, _ in
            query = ""; showAll = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { searchFocused = true }
        }
    }

    // MARK: Gemeinsames

    private var results: [AppItem] { model.searchApps(query) }

    private var recent: [AppItem] {
        model.running.compactMap { r in model.allApps.first { $0.bundleID == r.bundleIdentifier } }
    }

    /// Angeheftete, dann zuletzt verwendete Apps ohne Doppelte
    private var favorites: [AppItem] {
        var seen = Set<String>()
        return (model.startItems() + recent).filter { seen.insert($0.url.path).inserted }
    }

    /// Je nach Zustand: Suchergebnisse, alle Apps oder Favoriten
    private var listedApps: [AppItem] {
        if !query.isEmpty { return results }
        if showAll { return model.allApps }
        return favorites
    }

    private func searchBox(_ prompt: String, light: Bool = false, square: Bool = false) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(light ? Color.black.opacity(0.5) : Color.secondary)
            TextField(prompt, text: $query)
                .textFieldStyle(.plain)
                .font(.ui(size: 12))
                .foregroundStyle(light ? Color.black : Color.primary)
                .focused($searchFocused)
                .onSubmit { if let first = results.first { controller.launch(first) } }
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(RoundedRectangle(cornerRadius: square ? 0 : 3).fill(light ? Color.white : Color.primary.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: square ? 0 : 3)
            .strokeBorder(searchFocused ? Color.accentColor : (light ? Color.black.opacity(0.25) : Color.primary.opacity(0.15)), lineWidth: 1))
    }

    private func appList(iconSize: CGFloat, rowHeight: CGFloat, text: Color, hover: Color, hoverText: Color? = nil,
                         font: Font = .system(size: 12)) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 1) {
                if listedApps.isEmpty {
                    Text(query.isEmpty ? L("Keine Apps") : L("Keine Ergebnisse")).font(font).foregroundStyle(text.opacity(0.6)).padding(8)
                }
                ForEach(listedApps) { app in
                    ClassicRow(app: app, iconSize: iconSize, height: rowHeight, text: text, hover: hover,
                               hoverText: hoverText, font: font, radius: style.menuCornerRadius > 0 ? 3 : 0) {
                        controller.launch(app)
                    }
                    .contextMenu { appMenu(app) }
                }
            }
            .padding(4)
        }
    }

    @ViewBuilder private func appMenu(_ app: AppItem) -> some View {
        if let bid = app.bundleID {
            Button(model.pinnedStart.contains(bid) ? L("Von Start lösen") : L("An Start anheften")) { model.toggleStartPin(bid) }
            Button(model.pinnedTaskbar.contains(bid) ? L("Von Taskleiste lösen") : L("An Taskleiste anheften")) { model.toggleTaskbarPin(bid) }
        }
        Button(L("Im Finder anzeigen")) { NSWorkspace.shared.activateFileViewerSelecting([app.url]) }
    }

    private enum Place: CaseIterable {
        case user, documents, pictures, music, downloads, computer, settings
        var title: String {
            switch self {
            case .user: return NSFullUserName()
            case .documents: return L("Dokumente")
            case .pictures: return L("Bilder")
            case .music: return L("Musik")
            case .downloads: return L("Downloads")
            case .computer: return L("Computer")
            case .settings: return L("Systemeinstellungen")
            }
        }
        /// Windows XP: „Eigene Bilder“, „Arbeitsplatz“
        var xpTitle: String {
            switch self {
            case .documents: return L("Eigene Dokumente")
            case .pictures: return L("Eigene Bilder")
            case .music: return L("Eigene Musik")
            case .downloads: return L("Eigene Downloads")
            case .computer: return L("Arbeitsplatz")
            default: return title
            }
        }
        /// Original-Icon im XP-Startmenü
        var xpIcon: String {
            switch self {
            case .documents: return "documents"
            case .pictures: return "pictures"
            case .music: return "music"
            case .downloads: return "downloads"
            case .computer: return "computer"
            default: return "control"
            }
        }
        var symbol: String {
            switch self {
            case .user: return "person.crop.circle"
            case .documents: return "doc.text"
            case .pictures: return "photo"
            case .music: return "music.note"
            case .downloads: return "arrow.down.circle"
            case .computer: return "desktopcomputer"
            case .settings: return "gearshape"
            }
        }
    }

    private func open(_ place: Place) {
        let fm = FileManager.default
        func dir(_ d: FileManager.SearchPathDirectory) -> URL? { fm.urls(for: d, in: .userDomainMask).first }
        let url: URL?
        switch place {
        case .user: url = fm.homeDirectoryForCurrentUser
        case .documents: url = dir(.documentDirectory)
        case .pictures: url = dir(.picturesDirectory)
        case .music: url = dir(.musicDirectory)
        case .downloads: url = dir(.downloadsDirectory)
        case .computer: url = URL(fileURLWithPath: "/")
        case .settings: url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.systempreferences")
        }
        controller.close(restoreFocus: false)
        if let url { NSWorkspace.shared.open(url) }
    }

    private var initials: String {
        NSFullUserName().split(separator: " ").prefix(2).compactMap { $0.first }.map(String.init).joined()
    }

    private func avatar(_ size: CGFloat, square: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: square ? size * 0.12 : size / 2, style: .continuous)
        return ZStack {
            shape.fill(LinearGradient(colors: [Color(red: 0.55, green: 0.72, blue: 0.95), Color(red: 0.25, green: 0.45, blue: 0.80)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
            Text(initials).font(.ui(size: size * 0.38, weight: .semibold)).foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .overlay(shape.strokeBorder(Color.white.opacity(square ? 0.9 : 0.3), lineWidth: square ? 2 : 1))
        .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
    }

    // MARK: Windows 10

    private var win10: some View {
        let dark = scheme == .dark
        return HStack(spacing: 0) {
            // Schmale Leiste links
            VStack(spacing: 0) {
                Spacer()
                railButton("person.crop.circle", L("Benutzerordner")) { open(.user) }
                railButton("doc", L("Dokumente")) { open(.documents) }
                railButton("photo", L("Bilder")) { open(.pictures) }
                railButton("gearshape", L("Taskleisteneinstellungen")) { SettingsWindow.show(); controller.close(restoreFocus: false) }
                railButton("power", L("Ein/Aus")) { PowerMenu.show() }
                    .padding(.bottom, 4)
            }
            .frame(width: 48)

            // Alphabetische App-Liste mit Suche
            VStack(spacing: 6) {
                searchBox(L("Suchen"), square: true).padding(.horizontal, 8).padding(.top, 10)
                if query.isEmpty && !showAll {
                    Text(L("Meistverwendet")).font(.ui(size: 12, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 12)
                }
                appList(iconSize: 26, rowHeight: 36, text: .primary, hover: Color.primary.opacity(0.10))
                Button { withAnimation(.easeOut(duration: 0.15)) { showAll.toggle() } } label: {
                    Text(showAll ? L("Zurück") : L("Alle Apps")).font(.ui(size: 12)).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 12)
                }
                .buttonStyle(HoverButtonStyle(width: nil, height: 30))
                .padding(.bottom, 8)
            }
            .frame(width: 250)

            // Kacheln
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Angeheftet")).font(.ui(size: 12, weight: .semibold)).padding(.top, 14)
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(100), spacing: 4), count: 3), spacing: 4) {
                        ForEach(model.startItems()) { app in Win10Tile(app: app) { controller.launch(app) }.contextMenu { appMenu(app) } }
                    }
                }
            }
            .padding(.horizontal, 14)
        }
        .background(ZStack {
            VisualEffect(material: .hudWindow)
            (dark ? Color(white: 0.13) : Color(white: 0.90)).opacity(0.93)
        })
    }

    private func railButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 15)) }
            .buttonStyle(HoverButtonStyle(themed: true, width: 48, height: 46))
            .help(help)
    }

    // MARK: Windows 7

    private var win7: some View {
        let darkText = Color(red: 0.12, green: 0.15, blue: 0.20)
        return HStack(alignment: .top, spacing: 0) {
            // Helle Programmliste mit Suche unten
            VStack(spacing: 0) {
                appList(iconSize: 28, rowHeight: 38, text: darkText,
                        hover: Color(red: 0.80, green: 0.90, blue: 0.99))
                Rectangle().fill(Color.black.opacity(0.12)).frame(height: 1).padding(.horizontal, 8)
                Button { withAnimation(.easeOut(duration: 0.15)) { showAll.toggle() } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: showAll ? "arrowtriangle.left.fill" : "arrowtriangle.right.fill").font(.system(size: 8))
                        Text(showAll ? L("Zurück") : L("Alle Programme")).font(.ui(size: 12))
                        Spacer()
                    }
                    .foregroundStyle(darkText)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                searchBox(L("Programme/Dateien durchsuchen"), light: true).padding(10)
            }
            .frame(width: 250)
            .background(RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.96)))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.black.opacity(0.35), lineWidth: 1))
            .padding(.leading, 8).padding(.vertical, 8)

            // Glas-Spalte mit Orten und Herunterfahren
            VStack(alignment: .leading, spacing: 2) {
                avatar(48, square: true).frame(maxWidth: .infinity).padding(.top, -2).padding(.bottom, 8)
                ForEach([Place.user, .documents, .pictures, .music, .downloads], id: \.self) { p in
                    GlassLink(title: p.title) { open(p) }
                }
                Rectangle().fill(Color.white.opacity(0.25)).frame(height: 1).padding(.vertical, 4).padding(.horizontal, 6)
                GlassLink(title: Place.computer.title) { open(.computer) }
                GlassLink(title: L("Systemsteuerung")) { open(.settings) }
                GlassLink(title: L("Taskleiste")) { SettingsWindow.show(); controller.close(restoreFocus: false) }
                Spacer()
                HStack(spacing: 0) {
                    Button { SystemActions.shutdown() } label: {
                        Text(L("Herunterfahren")).font(.ui(size: 12)).foregroundStyle(.white).padding(.horizontal, 10).frame(height: 26)
                    }
                    .buttonStyle(.plain)
                    Rectangle().fill(Color.black.opacity(0.35)).frame(width: 1, height: 26)
                    Button { PowerMenu.show() } label: {
                        Image(systemName: "chevron.right").flipsForRightToLeftLayoutDirection(true).font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 24, height: 26).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .background(RoundedRectangle(cornerRadius: 3).fill(LinearGradient(colors: [Color(red: 0.85, green: 0.45, blue: 0.35), Color(red: 0.65, green: 0.18, blue: 0.10)],
                                                                                 startPoint: .top, endPoint: .bottom)))
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.black.opacity(0.45), lineWidth: 1))
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 8)
            .padding(.top, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(\.colorScheme, .dark)
        }
        .background(AeroGlass())
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.45), lineWidth: 1))
    }

    // MARK: Windows XP

    private var xp: some View {
        let darkBlue = Color(red: 0.05, green: 0.15, blue: 0.45)
        return VStack(spacing: 0) {
            // Kopf mit Benutzer
            HStack(spacing: 10) {
                avatar(44, square: true)
                Text(NSFullUserName()).font(.ui(size: 15, weight: .bold)).foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.5), radius: 0.5, x: 1, y: 1)
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(height: 62)
            .background(XPPanel(name: "user"))
            .overlay(Rectangle().fill(LinearGradient(colors: [.clear, Color.orange, .clear], startPoint: .leading, endPoint: .trailing))
                .frame(height: 2), alignment: .bottom)

            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    appList(iconSize: 28, rowHeight: 36, text: .black, hover: Color(red: 0.19, green: 0.41, blue: 0.77), hoverText: .white,
                            font: .ui(size: 12))
                    Rectangle().fill(LinearGradient(colors: [.clear, Color.black.opacity(0.2), .clear], startPoint: .leading, endPoint: .trailing))
                        .frame(height: 1)
                    Button { withAnimation(.easeOut(duration: 0.15)) { showAll.toggle() } } label: {
                        HStack(spacing: 6) {
                            Spacer()
                            Text(showAll ? L("Zurück") : L("Alle Programme")).font(.ui(size: 12, weight: .bold)).foregroundStyle(.black)
                            if let arrow = Originals.xp("more") {
                                Image(nsImage: arrow).resizable().interpolation(.high).frame(width: 14, height: 21).rotationEffect(.degrees(showAll ? 180 : 0))
                            } else { ZStack {
                                RoundedRectangle(cornerRadius: 3).fill(Color(red: 0.25, green: 0.62, blue: 0.20))
                                Image(systemName: showAll ? "arrow.left" : "arrow.right").flipsForRightToLeftLayoutDirection(true).font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
                            }
                            .frame(width: 18, height: 18) }
                        }
                        .padding(.horizontal, 10).frame(height: 32).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    searchBox(L("Suchen"), light: true).padding(.horizontal, 8).padding(.bottom, 8)
                }
                .frame(width: 210)
                .background(Color.white)

                VStack(alignment: .leading, spacing: 1) {
                    ForEach([Place.documents, .pictures, .music, .downloads, .computer], id: \.self) { p in
                        XPPlaceRow(title: p.xpTitle, symbol: p.symbol, icon: p.xpIcon, text: darkBlue, bold: true) { open(p) }
                    }
                    Rectangle().fill(Color(red: 0.6, green: 0.7, blue: 0.9)).frame(height: 1).padding(.vertical, 4)
                    XPPlaceRow(title: L("Systemsteuerung"), symbol: "slider.horizontal.3", icon: "control", text: darkBlue, bold: false) { open(.settings) }
                    XPPlaceRow(title: L("Taskleiste"), symbol: "menubar.dock.rectangle", icon: "taskbar", text: darkBlue, bold: false) {
                        SettingsWindow.show(); controller.close(restoreFocus: false)
                    }
                    Spacer()
                }
                .padding(6)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(red: 0.83, green: 0.89, blue: 0.98))
                .overlay(Rectangle().fill(Color(red: 0.58, green: 0.70, blue: 0.92)).frame(width: 1), alignment: .leading)
            }

            // Fuß mit Abmelden / Ausschalten
            HStack(spacing: 14) {
                Spacer()
                XPFooterButton(title: L("Abmelden"), symbol: "key.fill", icon: "logoff", color: Color(red: 0.95, green: 0.65, blue: 0.15)) { SystemActions.logout() }
                Button { PowerMenu.show() } label: {
                    HStack(spacing: 5) {
                        if let off = Originals.xp("power") { Image(nsImage: off).resizable().interpolation(.high).frame(width: 24, height: 24) }
                        else { ZStack {
                            RoundedRectangle(cornerRadius: 3).fill(Color(red: 0.85, green: 0.25, blue: 0.12))
                            Image(systemName: "power").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                        }
                        .frame(width: 20, height: 20) }
                        Text(L("Ausschalten")).font(.ui(size: 11)).foregroundStyle(.white)
                    }
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(XPPanel(name: "foot"))
        }
        .environment(\.colorScheme, .light)
    }

    // MARK: Linux (KDE-Stil)

    private var linux: some View {
        let dark = scheme == .dark
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                avatar(34, square: false)
                Text(NSFullUserName()).font(.ui(size: 13, weight: .semibold))
                Spacer()
                searchBox(L("Suchen …")).frame(width: 260)
            }
            .padding(.horizontal, 12)
            .frame(height: 56)
            .background(Color.primary.opacity(0.04))
            .overlay(Rectangle().fill(Color.primary.opacity(0.1)).frame(height: 1), alignment: .bottom)

            Group {
                if query.isEmpty && !showAll {
                    ScrollView {
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(96), spacing: 6), count: 5), spacing: 6) {
                            ForEach(favorites) { app in
                                Button { controller.launch(app) } label: {
                                    VStack(spacing: 6) {
                                        Image(nsImage: IconCache.shared.icon(for: app.url)).resizable().interpolation(.high).frame(width: 40, height: 40)
                                        Text(app.name).font(.ui(size: 11)).lineLimit(2).multilineTextAlignment(.center).frame(maxWidth: 88)
                                    }
                                }
                                .buttonStyle(HoverButtonStyle(themed: true, width: 96, height: 90))
                                .contextMenu { appMenu(app) }
                            }
                        }
                        .padding(12)
                    }
                } else {
                    appList(iconSize: 26, rowHeight: 34, text: .primary, hover: Color.accentColor.opacity(0.22))
                }
            }
            .frame(maxHeight: .infinity)

            HStack(spacing: 2) {
                tab(L("Favoriten"), "star", selected: !showAll) { showAll = false }
                tab(L("Alle Anwendungen"), "square.grid.2x2", selected: showAll) { showAll = true }
                Spacer()
                railButton("lock", L("Sperren")) { SystemActions.lock() }
                railButton("moon", L("Ruhezustand")) { SystemActions.sleep() }
                railButton("arrow.clockwise", L("Neu starten")) { SystemActions.restart() }
                railButton("power", L("Herunterfahren")) { SystemActions.shutdown() }
            }
            .padding(.horizontal, 8)
            .frame(height: 50)
            .overlay(Rectangle().fill(Color.primary.opacity(0.1)).frame(height: 1), alignment: .top)
        }
        .background((dark ? Color(red: 0.16, green: 0.17, blue: 0.19) : Color(red: 0.94, green: 0.95, blue: 0.96)).opacity(0.98))
    }

    private func tab(_ title: String, _ symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.easeOut(duration: 0.15)) { action() } } label: {
            Label(title, systemImage: symbol).font(.ui(size: 12))
                .foregroundStyle(selected ? Color.accentColor : Color.primary)
        }
        .buttonStyle(HoverButtonStyle(themed: true, width: nil, height: 36, active: selected))
    }
}

// MARK: - Bausteine

private struct ClassicRow: View {
    let app: AppItem
    let iconSize: CGFloat
    let height: CGFloat
    let text: Color
    let hover: Color
    var hoverText: Color?
    var font: Font
    var radius: CGFloat
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(nsImage: IconCache.shared.icon(for: app.url)).resizable().interpolation(.high).frame(width: iconSize, height: iconSize)
                Text(app.name).font(font).lineLimit(1).foregroundStyle(hovering ? (hoverText ?? text) : text)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: height)
            .background(RoundedRectangle(cornerRadius: radius).fill(hovering ? hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Windows 10: farbige, quadratische Kachel
private struct Win10Tile: View {
    let app: AppItem
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                Rectangle().fill(Color.accentColor.opacity(0.85))
                Image(nsImage: IconCache.shared.icon(for: app.url)).resizable().interpolation(.high)
                    .frame(width: 40, height: 40).frame(maxWidth: .infinity, maxHeight: .infinity)
                Text(app.name).font(.ui(size: 10)).foregroundStyle(.white).lineLimit(1).padding(6)
            }
            .frame(width: 100, height: 100)
            .overlay(Rectangle().strokeBorder(Color.white.opacity(hovering ? 0.6 : 0), lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Windows 7: Link in der Glas-Spalte, beim Darüberfahren hell umrandet
private struct GlassLink: View {
    let title: String
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            Text(title).font(.ui(size: 12)).foregroundStyle(.white).lineLimit(1)
                .shadow(color: .black.opacity(0.6), radius: 1)
                .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 3).fill(LinearGradient(colors: [.white.opacity(hovering ? 0.30 : 0), .white.opacity(hovering ? 0.10 : 0)],
                                                                                 startPoint: .top, endPoint: .bottom)))
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.white.opacity(hovering ? 0.5 : 0), lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Blaue Kopf- und Fußleiste des XP-Startmenüs
private struct XPPanel: View {
    let name: String
    var body: some View {
        if let img = Originals.xp(name) {
            Image(nsImage: img).resizable(capInsets: EdgeInsets(top: 8, leading: 8, bottom: 4, trailing: 8)).interpolation(.high)
        } else {
            LinearGradient(colors: [Color(red: 0.16, green: 0.42, blue: 0.86), Color(red: 0.09, green: 0.30, blue: 0.75)], startPoint: .top, endPoint: .bottom)
        }
    }
}

private struct XPPlaceRow: View {
    let title: String
    let symbol: String
    var icon = ""
    let text: Color
    let bold: Bool
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let img = Originals.xp(icon) {
                    Image(nsImage: img).resizable().interpolation(.high).frame(width: 24, height: 24)
                } else {
                    Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(hovering ? .white : Color(red: 0.15, green: 0.40, blue: 0.80))
                        .frame(width: 22)
                }
                Text(title).font(.ui(size: 11.5, weight: bold ? .bold : .regular)).lineLimit(1)
                    .foregroundStyle(hovering ? .white : text)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6).frame(height: 30)
            .background(Rectangle().fill(hovering ? Color(red: 0.19, green: 0.41, blue: 0.77) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct XPFooterButton: View {
    let title: String
    let symbol: String
    var icon = ""
    let color: Color
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let img = Originals.xp(icon) { Image(nsImage: img).resizable().interpolation(.high).frame(width: 24, height: 24) }
                else { ZStack {
                    RoundedRectangle(cornerRadius: 3).fill(color)
                    Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                }
                .frame(width: 20, height: 20) }
                Text(title).font(.ui(size: 11)).foregroundStyle(.white).underline(hovering)
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

extension TaskbarModel {
    /// Apps passend zur Suche, Treffer am Wortanfang zuerst
    func searchApps(_ query: String) -> [AppItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        return allApps
            .filter { $0.name.localizedCaseInsensitiveContains(q) }
            .sorted { a, b in
                let ap = a.name.lowercased().hasPrefix(q.lowercased()), bp = b.name.lowercased().hasPrefix(q.lowercased())
                return ap != bp ? ap : a.name < b.name
            }
    }
}

/// Ein/Aus-Menü als echtes macOS-Menü an der Mausposition – zuverlässig klickbar in jedem Stil
@MainActor
enum PowerMenu {
    private final class Item: NSMenuItem {
        let run: () -> Void
        init(_ title: String, _ symbol: String?, _ run: @escaping () -> Void) {
            self.run = run
            super.init(title: title, action: #selector(fire), keyEquivalent: "")
            target = self
            if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        }
        required init(coder: NSCoder) { fatalError() }
        @objc func fire() { run() }
    }

    static func show() {
        let m = NSMenu()
        m.addItem(Item(L("Sperren"), "lock") { SystemActions.lock() })
        m.addItem(Item(L("Abmelden"), "rectangle.portrait.and.arrow.right") { SystemActions.logout() })
        m.addItem(.separator())
        m.addItem(Item(L("Ruhezustand"), "moon") { SystemActions.sleep() })
        m.addItem(Item(L("Neu starten"), "arrow.clockwise") { SystemActions.restart() })
        m.addItem(Item(L("Herunterfahren"), "power") { SystemActions.shutdown() })
        m.addItem(.separator())
        m.addItem(Item(L("Morphbar beenden"), nil) { NSApp.terminate(nil) })
        m.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
}
