import AppKit
import SwiftUI

final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func cancelOperation(_ sender: Any?) { StartMenuController.shared.close() }
}

final class StartMenuController: ObservableObject {
    static let shared = StartMenuController()
    @Published private(set) var isOpen = false
    @Published var focusToken = 0

    private var panel: KeyPanel?
    private var monitor: Any?
    private var previousApp: NSRunningApplication?
    private let size = NSSize(width: 640, height: 690)

    func toggle() { isOpen ? close() : open(focusSearch: false) }

    func open(focusSearch: Bool) {
        if isOpen { focusToken += 1; return }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        guard let screen = NSScreen.screens.first else { return }
        let f = screen.frame
        let target = NSRect(x: f.midX - size.width / 2, y: f.minY + taskbarHeight + 12, width: size.width, height: size.height)

        previousApp = NSWorkspace.shared.frontmostApplication
        TaskbarModel.shared.rescanApps()
        isOpen = true
        focusToken += 1

        panel.setFrame(target.offsetBy(dx: 0, dy: -40), display: false)
        panel.alphaValue = 0
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.1, 0.9, 0.2, 1)
            panel.animator().setFrame(target, display: true)
            panel.animator().alphaValue = 1
        }

        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.close(restoreFocus: false)
        }
    }

    func close(restoreFocus: Bool = true) {
        guard isOpen, let panel else { return }
        isOpen = false
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
        let frame = panel.frame
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.14
            panel.animator().setFrame(frame.offsetBy(dx: 0, dy: -30), display: true)
            panel.animator().alphaValue = 0
        }, completionHandler: {
            panel.orderOut(nil)
        })
        if restoreFocus, let prev = previousApp, !prev.isTerminated {
            prev.activate()
        }
    }

    func launch(_ app: AppItem) {
        close(restoreFocus: false)
        TaskbarModel.shared.launch(app.url)
    }

    private func makePanel() -> KeyPanel {
        let p = KeyPanel(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.borderless, .fullSizeContentView], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        p.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: StartMenuView())
        host.wantsLayer = true
        host.layer?.cornerRadius = 12
        host.layer?.masksToBounds = true
        p.contentView = host
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.close(restoreFocus: false)
        }
        return p
    }
}

// MARK: - View

struct StartMenuView: View {
    @ObservedObject var model = TaskbarModel.shared
    @ObservedObject var controller = StartMenuController.shared
    @State private var query = ""
    @State private var showAll = false
    @State private var powerHover = false
    @FocusState private var searchFocused: Bool

    private var results: [AppItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        return model.allApps
            .filter { $0.name.localizedCaseInsensitiveContains(q) }
            .sorted { a, b in
                let ap = a.name.lowercased().hasPrefix(q.lowercased()), bp = b.name.lowercased().hasPrefix(q.lowercased())
                return ap != bp ? ap : a.name < b.name
            }
    }

    var body: some View {
        ZStack {
            VisualEffect(material: .hudWindow)
            Color.primary.opacity(0.02)
            VStack(spacing: 0) {
                searchField.padding(.horizontal, 32).padding(.top, 28).padding(.bottom, 20)
                Group {
                    if !query.isEmpty { searchResults }
                    else if showAll { allApps }
                    else { pinned }
                }
                .frame(maxHeight: .infinity, alignment: .top)
                footer
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5))
        .onChange(of: controller.focusToken) { _, _ in
            query = ""; showAll = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { searchFocused = true }
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Nach Apps, Einstellungen und Dokumenten suchen", text: $query)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .onSubmit { if let first = results.first { controller.launch(first) } }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 14)
        .frame(height: 36)
        .background(Capsule().fill(Color.primary.opacity(0.07)))
        .overlay(Capsule().strokeBorder(searchFocused ? Color.accentColor.opacity(0.8) : Color.primary.opacity(0.1), lineWidth: searchFocused ? 1.5 : 0.5))
    }

    private func header(_ title: String, button: String, action: @escaping () -> Void) -> some View {
        HStack {
            Text(title).font(.system(size: 13, weight: .semibold))
            Spacer()
            Button(action: action) {
                HStack(spacing: 4) {
                    Text(button).font(.system(size: 12))
                    Image(systemName: button.hasPrefix("Zurück") ? "chevron.left" : "chevron.right").font(.system(size: 9, weight: .semibold))
                }
            }
            .buttonStyle(HoverButtonStyle(width: nil, height: 24))
        }
        .padding(.horizontal, 48)
        .padding(.bottom, 10)
    }

    private var pinned: some View {
        VStack(spacing: 0) {
            header("Angeheftet", button: "Alle Apps") { withAnimation(.easeOut(duration: 0.2)) { showAll = true } }
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(88), spacing: 4), count: 6), spacing: 6) {
                    ForEach(model.startItems()) { app in tile(app) }
                }
                .padding(.horizontal, 28)
            }
            .frame(height: 330)

            HStack {
                Text("Empfohlen").font(.system(size: 13, weight: .semibold))
                Spacer()
            }
            .padding(.horizontal, 48).padding(.top, 8).padding(.bottom, 6)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 2) {
                ForEach(recentlyRunning.prefix(4)) { app in row(app, subtitle: "Zuletzt verwendet") }
            }
            .padding(.horizontal, 36)
        }
        .transition(.move(edge: .leading).combined(with: .opacity))
    }

    private var recentlyRunning: [AppItem] {
        model.running.compactMap { r in model.allApps.first { $0.bundleID == r.bundleIdentifier } }
    }

    private var allApps: some View {
        VStack(spacing: 0) {
            header("Alle Apps", button: "Zurück") { withAnimation(.easeOut(duration: 0.2)) { showAll = false } }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: []) {
                    let groups = Dictionary(grouping: model.allApps) { String($0.name.prefix(1)).uppercased() }
                    ForEach(groups.keys.sorted(), id: \.self) { letter in
                        Text(letter).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                            .padding(.leading, 14).padding(.top, 10).padding(.bottom, 4)
                        ForEach(groups[letter] ?? []) { app in row(app, subtitle: nil) }
                    }
                }
                .padding(.horizontal, 34)
            }
        }
        .transition(.move(edge: .trailing).combined(with: .opacity))
    }

    private var searchResults: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(results.isEmpty ? "Keine Ergebnisse" : "Beste Übereinstimmung")
                .font(.system(size: 13, weight: .semibold)).padding(.horizontal, 48).padding(.bottom, 8)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(results) { app in row(app, subtitle: "App") }
                }
                .padding(.horizontal, 34)
            }
            if results.isEmpty {
                Button {
                    let q = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                    if let u = URL(string: "https://www.google.com/search?q=\(q)") { NSWorkspace.shared.open(u) }
                    controller.close(restoreFocus: false)
                } label: {
                    Label("„\(query)“ im Web suchen", systemImage: "globe")
                }
                .buttonStyle(HoverButtonStyle(width: nil, height: 32))
                .padding(.horizontal, 40)
            }
        }
    }

    private func tile(_ app: AppItem) -> some View {
        Button { controller.launch(app) } label: {
            VStack(spacing: 6) {
                Image(nsImage: IconCache.shared.icon(for: app.url)).resizable().interpolation(.high).frame(width: 36, height: 36)
                Text(app.name).font(.system(size: 11)).lineLimit(1).truncationMode(.tail).frame(maxWidth: 80)
            }
        }
        .buttonStyle(HoverButtonStyle(width: 88, height: 76))
        .contextMenu { appMenu(app) }
    }

    private func row(_ app: AppItem, subtitle: String?) -> some View {
        Button { controller.launch(app) } label: {
            HStack(spacing: 12) {
                Image(nsImage: IconCache.shared.icon(for: app.url)).resizable().interpolation(.high).frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(app.name).font(.system(size: 12))
                    if let subtitle { Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary) }
                }
                Spacer()
            }
            .padding(.horizontal, 10)
        }
        .buttonStyle(HoverButtonStyle(width: nil, height: 44))
        .contextMenu { appMenu(app) }
    }

    @ViewBuilder
    private func appMenu(_ app: AppItem) -> some View {
        if let bid = app.bundleID {
            Button(model.pinnedStart.contains(bid) ? "Von Start lösen" : "An Start anheften") { model.toggleStartPin(bid) }
            Button(model.pinnedTaskbar.contains(bid) ? "Von Taskleiste lösen" : "An Taskleiste anheften") { model.toggleTaskbarPin(bid) }
        }
        Button("Im Finder anzeigen") { NSWorkspace.shared.activateFileViewerSelecting([app.url]) }
    }

    private var footer: some View {
        HStack {
            Button {
                SystemActions.openSettings("com.apple.Users-Groups-Settings.extension")
                controller.close(restoreFocus: false)
            } label: {
                HStack(spacing: 10) {
                    ZStack {
                        Circle().fill(LinearGradient(colors: [.gray.opacity(0.6), .gray.opacity(0.35)], startPoint: .top, endPoint: .bottom))
                        Text(initials).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                    }
                    .frame(width: 32, height: 32)
                    Text(NSFullUserName()).font(.system(size: 12))
                }
            }
            .buttonStyle(HoverButtonStyle(width: nil, height: 44))

            Spacer()

            Button { SettingsWindow.show(); controller.close(restoreFocus: false) } label: {
                Image(systemName: "gearshape").font(.system(size: 15))
            }
            .buttonStyle(HoverButtonStyle(width: 40, height: 40)).help("Taskleisteneinstellungen")

            Menu {
                Button { SystemActions.lock() } label: { Label("Sperren", systemImage: "lock") }
                Button { SystemActions.logout() } label: { Label("Abmelden", systemImage: "rectangle.portrait.and.arrow.right") }
                Divider()
                Button { SystemActions.sleep() } label: { Label("Ruhezustand", systemImage: "moon") }
                Button { SystemActions.restart() } label: { Label("Neu starten", systemImage: "arrow.clockwise") }
                Button { SystemActions.shutdown() } label: { Label("Herunterfahren", systemImage: "power") }
                Divider()
                Button("Taskleiste beenden") { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "power").font(.system(size: 15))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 40, height: 40)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(powerHover ? 0.09 : 0)))
            .onHover { powerHover = $0 }
            .help("Ein/Aus")
        }
        .padding(.horizontal, 40)
        .frame(height: 64)
        .background(Color.primary.opacity(0.05))
        .overlay(Rectangle().fill(Color.primary.opacity(0.1)).frame(height: 0.5), alignment: .top)
    }

    private var initials: String {
        NSFullUserName().split(separator: " ").prefix(2).compactMap { $0.first }.map(String.init).joined()
    }
}
