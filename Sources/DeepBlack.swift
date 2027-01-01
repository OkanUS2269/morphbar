import AppKit

/// „Tieferes Schwarz“: macht dunkle Grautöne auf dem ganzen Bildschirm schwärzer. macOS kennt dafür keine
/// Einstellung, deshalb läuft es über die Farbtabelle der Bildschirme. Helles bleibt unverändert, und beim
/// Beenden der App (auch bei einem Absturz) stellt macOS die normale Tabelle selbst wieder her.
final class DeepBlack {
    static let shared = DeepBlack()

    private struct Table { var r, g, b: [CGGammaValue] }
    /// Unveränderte Tabellen samt Farbprofil, einmal gelesen und bei Änderungen an den Bildschirmen erneuert
    private var originals: [CGDirectDisplayID: Table] = [:]
    private var active = false
    private var refresh: DispatchWorkItem?

    func start() {
        CGDisplayRegisterReconfigurationCallback({ _, flags, _ in
            if !flags.contains(.beginConfigurationFlag) { DispatchQueue.main.async { DeepBlack.shared.screensChanged() } }
        }, nil)
        let ws = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.screensDidWakeNotification, NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            ws.addObserver(forName: n, object: nil, queue: .main) { _ in self.screensChanged() }
        }
        NotificationCenter.default.addObserver(forName: NSScreen.colorSpaceDidChangeNotification, object: nil, queue: .main) { _ in self.screensChanged() }
        apply()
    }

    /// Nach Anschließen, Aufwachen oder Profilwechsel hat macOS die Tabelle neu gesetzt
    private func screensChanged() {
        guard Settings.shared.deepBlack else { return }
        refresh?.cancel()
        let w = DispatchWorkItem { self.originals = [:]; self.apply() }
        refresh = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: w)
    }

    func apply() {
        let s = Settings.shared
        guard s.enabled, s.deepBlack else {
            if active { CGDisplayRestoreColorSyncSettings(); active = false; originals = [:] }
            return
        }
        if originals.isEmpty { readOriginals() }
        for (id, t) in originals {
            let n = t.r.count
            let at = (0..<n).map { Self.curve(Double($0) / Double(n - 1), s.deepBlackAmount) * Double(n - 1) }
            func bent(_ v: [CGGammaValue]) -> [CGGammaValue] {
                at.map { p in let i = min(n - 2, Int(p)); return v[i] + (v[i + 1] - v[i]) * CGGammaValue(p - Double(i)) }
            }
            CGSetDisplayTransferByTable(id, UInt32(n), bent(t.r), bent(t.g), bent(t.b))
        }
        active = true
    }

    /// Zieht Dunkles nach unten und geht bis zur Mitte glatt in „unverändert“ über
    static func curve(_ x: Double, _ amount: Double) -> Double {
        let knee = 0.5, pull = 0.26 * min(1, max(0, amount))
        guard x < knee else { return x }
        let k = 1 - x / knee
        return max(0, x - pull * k * k)
    }

    private func readOriginals() {
        CGDisplayRestoreColorSyncSettings()
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &n) == .success else { return }
        for id in ids.prefix(Int(n)) {
            let cap = CGDisplayGammaTableCapacity(id)
            guard cap > 1 else { continue }
            var t = Table(r: .init(repeating: 0, count: Int(cap)), g: .init(repeating: 0, count: Int(cap)), b: .init(repeating: 0, count: Int(cap))), got: UInt32 = 0
            guard CGGetDisplayTransferByTable(id, cap, &t.r, &t.g, &t.b, &got) == .success, got > 1 else { continue }
            t.r = Array(t.r.prefix(Int(got))); t.g = Array(t.g.prefix(Int(got))); t.b = Array(t.b.prefix(Int(got)))
            originals[id] = t
        }
    }
}
