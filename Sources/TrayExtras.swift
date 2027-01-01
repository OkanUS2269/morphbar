import AppKit
import SwiftUI
import ApplicationServices

// MARK: - AX-Helfer

extension AXUIElement {
    func attr(_ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(self, name as CFString, &v) == .success ? v : nil
    }
    func string(_ name: String) -> String? { attr(name) as? String }
    var role: String? { string(kAXRoleAttribute) }
    var children: [AXUIElement] { (attr(kAXChildrenAttribute) as? [AXUIElement]) ?? [] }
    var submenu: AXUIElement? { children.first { $0.role == (kAXMenuRole as String) } }
    @discardableResult func press() -> AXError { AXUIElementPerformAction(self, kAXPressAction as CFString) }
}

// MARK: - Menüleisten-Symbole anderer Apps

struct TrayExtra: Identifiable {
    let id: String
    let app: NSRunningApplication
    let element: AXUIElement
    let title: String
}

final class TrayExtrasModel: ObservableObject {
    static let shared = TrayExtrasModel()
    @Published var items: [TrayExtra] = []
    @Published var loading = false

    private let queue = DispatchQueue(label: "tray-extras", qos: .userInitiated)
    private let myPID = ProcessInfo.processInfo.processIdentifier

    func reload() {
        guard AXIsProcessTrusted() else { items = []; return }
        loading = true
        let apps = NSWorkspace.shared.runningApplications.filter { app in
            guard app.processIdentifier != myPID, let path = app.bundleURL?.path else { return false }
            // Apple-eigene Symbole (WLAN, Kontrollzentrum …) stecken schon in den Schnelleinstellungen
            return !path.hasPrefix("/System") && !path.hasPrefix("/usr") && !path.hasPrefix("/Library/Apple")
        }
        queue.async {
            var result: [TrayExtra] = []
            for app in apps {
                let el = AXUIElementCreateApplication(app.processIdentifier)
                AXUIElementSetMessagingTimeout(el, 0.3)
                guard let barRef = el.attr("AXExtrasMenuBar") else { continue }
                let bar = barRef as! AXUIElement
                for (i, item) in bar.children.enumerated() {
                    let t = [item.string(kAXTitleAttribute), item.string(kAXDescriptionAttribute), item.string(kAXHelpAttribute)]
                        .compactMap { $0 }.first { !$0.isEmpty }
                    let name = app.localizedName ?? L("App")
                    let title = (t == nil || t == name) ? name : "\(name) – \(t!)"
                    result.append(TrayExtra(id: "\(app.processIdentifier)-\(i)", app: app, element: item, title: title))
                }
            }
            result.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            DispatchQueue.main.async {
                self.items = result
                self.loading = false
            }
        }
    }

    /// Öffnet das Menü einer App als eigenes Menü an der Mausposition (über der Taskleiste).
    func showMenu(for extra: TrayExtra, at point: NSPoint) {
        queue.async {
            var menuEl = extra.element.submenu
            var entries = menuEl?.children ?? []

            if entries.isEmpty {
                // Manche Apps füllen ihr Menü erst beim Öffnen: kurz öffnen, auslesen, wieder schließen.
                extra.element.press()
                usleep(250_000)
                menuEl = extra.element.submenu
                entries = menuEl?.children ?? []
                guard let m = menuEl, !entries.isEmpty else {
                    // Kein klassisches Menü (z. B. ein Popover-Fenster) – das Original ist jetzt oben geöffnet.
                    return
                }
                AXUIElementPerformAction(m, kAXCancelAction as CFString)
                usleep(80_000)
            }

            guard let source = menuEl else { return }
            DispatchQueue.main.async {
                let menu = self.mirror(source, bar: extra.element, path: [])
                if !menu.items.isEmpty { menu.addItem(.separator()) }
                let original = ClosureMenuItem(title: L("Originalmenü in der Menüleiste öffnen")) { extra.element.press() }
                original.image = NSImage(systemSymbolName: "menubar.arrow.up.rectangle", accessibilityDescription: nil)
                menu.addItem(original)
                menu.popUp(positioning: nil, at: point, in: nil)
            }
        }
    }

    // MARK: Menü spiegeln

    private func mirror(_ axMenu: AXUIElement, bar: AXUIElement, path: [String]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        for child in axMenu.children where child.role == (kAXMenuItemRole as String) {
            let title = child.string(kAXTitleAttribute) ?? ""
            if title.isEmpty {
                // Trennlinie (oder eigene Ansicht, die sich nicht nachbauen lässt)
                if menu.items.last.map({ !$0.isSeparatorItem }) ?? false { menu.addItem(.separator()) }
                continue
            }
            let itemPath = path + [title]
            let item = ClosureMenuItem(title: title) { [weak self] in self?.activate(child, bar: bar, path: itemPath) }
            item.isEnabled = (child.attr(kAXEnabledAttribute) as? Bool) ?? true
            if let mark = child.string("AXMenuItemMarkChar"), !mark.isEmpty { item.state = .on }

            if let key = child.string("AXMenuItemCmdChar"), !key.isEmpty, key.count == 1 {
                item.keyEquivalent = key.lowercased()
                let mods = (child.attr("AXMenuItemCmdModifiers") as? Int) ?? 0
                var flags: NSEvent.ModifierFlags = []
                if mods & 1 != 0 { flags.insert(.shift) }
                if mods & 2 != 0 { flags.insert(.option) }
                if mods & 4 != 0 { flags.insert(.control) }
                if mods & 8 == 0 { flags.insert(.command) }
                item.keyEquivalentModifierMask = flags
            }

            if let sub = child.submenu, !sub.children.isEmpty {
                item.submenu = mirror(sub, bar: bar, path: itemPath)
                item.action = nil
            }
            menu.addItem(item)
        }
        while menu.items.last?.isSeparatorItem == true { menu.removeItem(at: menu.items.count - 1) }
        return menu
    }

    /// Löst den Original-Menüeintrag aus. Klappt das bei geschlossenem Menü nicht,
    /// wird das Originalmenü kurz geöffnet und der Eintrag über seinen Pfad gesucht.
    private func activate(_ item: AXUIElement, bar: AXUIElement, path: [String]) {
        queue.async {
            if item.press() == .success { return }
            bar.press()
            usleep(250_000)
            var current = bar.submenu
            for (i, title) in path.enumerated() {
                guard let menu = current,
                      let match = menu.children.first(where: { $0.string(kAXTitleAttribute) == title }) else { return }
                if i == path.count - 1 { match.press() } else { current = match.submenu }
            }
        }
    }
}

final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void
    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func run() { handler() }
}

// MARK: - Ausgeblendete Symbole

struct HiddenAppsView: View {
    @Binding var isPresented: Bool
    @ObservedObject private var model = TrayExtrasModel.shared

    var body: some View {
        FlyoutChrome(title: L("Ausgeblendete Symbole"), width: nil, padding: 10) { VStack(alignment: .leading, spacing: 8) {
            if !AXIsProcessTrusted() {
                Text(L("Für die App-Menüs braucht Morphbar Zugriff unter\nDatenschutz & Sicherheit → Bedienungshilfen."))
                    .font(.ui(size: 11)).foregroundStyle(.secondary)
                Button(L("Einstellungen öffnen")) {
                    SystemActions.openSettings("com.apple.preference.security?Privacy_Accessibility")
                }
                .buttonStyle(FlyoutButtonStyle())
            } else if model.items.isEmpty {
                HStack(spacing: 8) {
                    if model.loading { ProgressView().controlSize(.small) }
                    Text(model.loading ? L("Suche Symbole …") : L("Keine Menüleisten-Symbole gefunden")).font(.ui(size: 11))
                }
                .padding(.vertical, 6)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(40), spacing: 4), count: min(5, model.items.count)), spacing: 4) {
                    ForEach(model.items) { extra in
                        Button {
                            isPresented = false
                            let p = NSEvent.mouseLocation
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                                model.showMenu(for: extra, at: p)
                            }
                        } label: {
                            Image(nsImage: extra.app.icon ?? NSImage()).resizable().frame(width: 24, height: 24).frame(width: 40, height: 40)
                        }
                        .frame(width: 40, height: 40).buttonStyle(FlyoutIconStyle())
                        .help(extra.title)
                        .contextMenu {
                            Text(extra.title)
                            Button(L("Originalmenü in der Menüleiste öffnen")) { isPresented = false; extra.element.press() }
                            Divider()
                            Button(L("\(extra.app.localizedName ?? "App") beenden")) { extra.app.terminate() }
                        }
                    }
                }
            }
        }
        }
        .onAppear { model.reload() }
    }
}
