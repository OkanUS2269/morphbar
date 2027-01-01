import AppKit

/// Hauptschalter: nimmt alles zurück, was die App an macOS ändert, ohne eine Einstellung zu verlieren.
/// Die einzelnen Funktionen fragen zusätzlich `Settings.enabled` ab; hier steht nur die Reihenfolge.
enum MasterSwitch {
    private static var item: NSStatusItem?
    private static let target = Target()

    static func changed() {
        let s = Settings.shared
        if s.enabled {
            Settings.applyTheme(s.taskbarTheme)
            SystemLook.shared.resume()
            if s.hideDock { DockManager.apply(hidden: true) }
            if s.hideMenuBar { MenuBarManager.apply(hidden: true) }
        } else {
            StartMenuController.shared.close(restoreFocus: false)
            FlyoutController.shared.close()
            PreviewController.shared.hideNow()
            MinimizeManager.shared.restoreAllPositions()
            Settings.applyTheme(.auto)
            SystemLook.shared.pause()
            if s.hideDock { DockManager.apply(hidden: false) }
            if s.hideMenuBar { MenuBarManager.apply(hidden: false) }
        }
        NotificationCenter.default.post(name: .taskbarScreensChanged, object: nil)
        WindowGuard.shared.stop()
        WindowGuard.shared.start(prompt: false)
        MaximizeManager.shared.restart()
        AltTab.shared.restart()
        FolderIcons.shared.apply()
        FinderSidebar.apply()
        DeepBlack.shared.apply()
        WindowRim.shared.apply()
        WindowFloor.shared.apply()
        updateItem()
        if s.enabled, s.hideMenuBar {
            // Maximierte Fenster nutzen den Platz der Menüleiste wieder, sobald sie weg ist
            for delay in [1.0, 2.5] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    guard s.enabled else { return }
                    for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular { WindowGuard.shared.closeTopGaps(of: app.processIdentifier) }
                }
            }
        }
    }

    /// Ohne Taskleiste braucht es einen anderen Weg zurück: ein Symbol in der Menüleiste
    static func updateItem() {
        if Settings.shared.enabled {
            if let i = item { NSStatusBar.system.removeStatusItem(i) }
            item = nil
            return
        }
        guard item == nil else { return }
        let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        i.button?.image = NSImage(systemSymbolName: "square.grid.2x2.fill", accessibilityDescription: "Morphbar")
        let m = NSMenu()
        for (title, action) in [(L("Windows-Stil einschalten"), #selector(Target.on)), (L("Einstellungen …"), #selector(Target.settings)), (L("Morphbar beenden"), #selector(Target.quit))] {
            m.addItem(withTitle: title, action: action, keyEquivalent: "").target = target
        }
        i.menu = m
        item = i
    }

    private final class Target: NSObject {
        @objc func on() { Settings.shared.enabled = true }
        @objc func settings() { SettingsWindow.show() }
        @objc func quit() { NSApp.terminate(nil) }
    }
}
