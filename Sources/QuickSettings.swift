import AppKit
import SwiftUI
import CoreWLAN
import CoreLocation
import IOBluetooth

// Öffentlich exportierte, aber nicht dokumentierte Funktionen (genutzt u. a. von „blueutil“)
@_silgen_name("IOBluetoothPreferenceGetControllerPowerState") private func _btGetPower() -> Int32
@_silgen_name("IOBluetoothPreferenceSetControllerPowerState") private func _btSetPower(_ state: Int32)

struct WiFiNet: Identifiable, Hashable {
    let ssid: String
    let rssi: Int
    let secure: Bool
    var id: String { ssid }
    var level: Double { min(1, max(0.05, Double(rssi + 90) / 40)) }
}

struct BTDevice: Identifiable, Hashable {
    let address: String
    let name: String
    let connected: Bool
    let symbol: String
    var id: String { address }
}

// MARK: - Zustand von WLAN, Bluetooth, Lautstärke

final class Connectivity: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = Connectivity()

    @Published var wifiOn = false
    @Published var wifiConnected = false
    @Published var ssid: String?
    @Published var wifiLevel: Double = 1
    @Published var networks: [WiFiNet] = []
    @Published var scanning = false
    @Published var needsLocation = false

    @Published var btOn = false
    @Published var btDevices: [BTDevice] = []
    @Published var btBusy: Set<String> = []

    @Published var volume: Double = 50
    @Published var muted = false

    private let wifi = CWWiFiClient.shared()
    private let location = CLLocationManager()
    private var timer: Timer?
    private let queue = DispatchQueue(label: "connectivity", qos: .userInitiated)

    private override init() {
        super.init()
        location.delegate = self
        refreshWiFi()
        refreshVolume()
        timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            self?.refreshWiFi()
            self?.refreshVolume()
        }
    }

    func refreshAll() {
        if location.authorizationStatus == .notDetermined, !Welcome.active { location.requestWhenInUseAuthorization() }
        refreshWiFi()
        refreshVolume()
        refreshBluetooth()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { refreshWiFi() }

    // MARK: WLAN

    func refreshWiFi() {
        guard let iface = wifi.interface() else { wifiOn = false; return }
        let rssi = iface.rssiValue()
        wifiOn = iface.powerOn()
        wifiConnected = wifiOn && rssi < 0
        ssid = iface.ssid()
        wifiLevel = min(1, max(0.1, Double(rssi + 90) / 40))
        let status = location.authorizationStatus
        needsLocation = wifiConnected && ssid == nil && status != .authorizedAlways
    }

    func setWiFi(_ on: Bool) {
        wifiOn = on
        queue.async {
            try? self.wifi.interface()?.setPower(on)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                self.refreshWiFi()
                if on { self.scan() } else { self.networks = [] }
            }
        }
    }

    func scan() {
        guard wifiOn, !scanning, let iface = wifi.interface() else { return }
        scanning = true
        queue.async {
            let found = (try? iface.scanForNetworks(withSSID: nil)) ?? []
            var best: [String: WiFiNet] = [:]
            for n in found {
                guard let s = n.ssid, !s.isEmpty else { continue }
                let net = WiFiNet(ssid: s, rssi: n.rssiValue, secure: !n.supportsSecurity(.none))
                if (best[s]?.rssi ?? -999) < net.rssi { best[s] = net }
            }
            let list = best.values.sorted { $0.rssi > $1.rssi }
            DispatchQueue.main.async {
                self.networks = list
                self.scanning = false
            }
        }
    }

    /// Verbindet mit einem Netzwerk. Ohne eingegebenes Passwort wird das von der Taskleiste gemerkte benutzt.
    func connect(_ target: WiFiNet, password: String, completion: @escaping (String?) -> Void) {
        guard let iface = wifi.interface() else { completion(L("Keine WLAN-Schnittstelle gefunden.")); return }
        let ssid = target.ssid
        queue.async {
            var message: String?
            let key: String? = !target.secure ? nil : (password.isEmpty ? WiFiPasswords.load(ssid) : password)
            if target.secure && key == nil {
                message = L("Bitte das WLAN-Passwort eingeben.")
            } else {
                do {
                    let nets = try iface.scanForNetworks(withName: ssid)
                    if let net = nets.max(by: { $0.rssiValue < $1.rssiValue }) {
                        try iface.associate(to: net, password: key)
                        // Erst merken, wenn die Verbindung damit geklappt hat
                        if target.secure, !password.isEmpty { WiFiPasswords.save(ssid, password) }
                    } else {
                        message = L("Netzwerk gerade nicht in Reichweite.")
                    }
                } catch {
                    message = target.secure ? L("Verbindung fehlgeschlagen. Passwort prüfen.") : L("Verbindung fehlgeschlagen.")
                }
            }
            let result = message
            DispatchQueue.main.asyncAfter(deadline: .now() + (result == nil ? 1 : 0)) {
                self.refreshWiFi()
                completion(result)
            }
        }
    }

    func disconnect() {
        queue.async {
            self.wifi.interface()?.disassociate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.refreshWiFi() }
        }
    }

    func requestLocation() {
        if location.authorizationStatus == .notDetermined {
            location.requestWhenInUseAuthorization()
        } else {
            SystemActions.openSettings("com.apple.preference.security?Privacy_LocationServices")
        }
    }

    // MARK: Bluetooth

    func refreshBluetooth() {
        queue.async {
            let on = _btGetPower() != 0
            let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
            let devices = paired.map { d in
                BTDevice(address: d.addressString ?? UUID().uuidString,
                         name: d.name ?? d.addressString ?? L("Gerät"),
                         connected: d.isConnected(),
                         symbol: Self.symbol(for: d))
            }
            .sorted { ($0.connected ? 0 : 1, $0.name) < ($1.connected ? 0 : 1, $1.name) }
            DispatchQueue.main.async {
                self.btOn = on
                self.btDevices = devices
            }
        }
    }

    func setBluetooth(_ on: Bool) {
        btOn = on
        queue.async {
            _btSetPower(on ? 1 : 0)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.refreshBluetooth() }
        }
    }

    func toggleDevice(_ dev: BTDevice) {
        btBusy.insert(dev.id)
        queue.async {
            if let d = IOBluetoothDevice(addressString: dev.address) {
                if d.isConnected() { d.closeConnection() } else { d.openConnection() }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                self.btBusy.remove(dev.id)
                self.refreshBluetooth()
            }
        }
    }

    private static func symbol(for d: IOBluetoothDevice) -> String {
        switch d.deviceClassMajor {
        case 0x01: return "laptopcomputer"
        case 0x02: return "iphone"
        case 0x04: return "headphones"
        case 0x05:
            if d.deviceClassMinor & 0x10 != 0 { return "keyboard" }
            if d.deviceClassMinor & 0x20 != 0 { return "computermouse" }
            return "gamecontroller"
        default: return "dot.radiowaves.left.and.right"
        }
    }

    // MARK: Lautstärke

    func refreshVolume() {
        queue.async {
            var err: NSDictionary?
            guard let r = NSAppleScript(source: "set s to get volume settings\n{output volume of s, output muted of s}")?
                .executeAndReturnError(&err), r.numberOfItems == 2 else { return }
            let v = Double(r.atIndex(1)?.int32Value ?? 50)
            let m = r.atIndex(2)?.booleanValue ?? false
            DispatchQueue.main.async { self.volume = v; self.muted = m }
        }
    }

    func setVolume(_ v: Double) {
        volume = v
        if muted && v > 0 { muted = false }
        SystemActions.appleScript("set volume output volume \(Int(v)) without output muted")
    }

    func toggleMute() {
        muted.toggle()
        SystemActions.appleScript("set volume output muted \(muted)")
    }
}

// MARK: - Schnelleinstellungen (Windows‑11‑Stil)

struct QuickSettingsView: View {
    enum Page { case main, wifi, bluetooth, sound }
    @ObservedObject private var net = Connectivity.shared
    @ObservedObject private var audio = AudioOutputs.shared
    @State private var page: Page = .main
    private let battery = BatteryInfo.current()

    private func go(_ p: Page) { withAnimation(.easeOut(duration: 0.18)) { page = p } }

    var body: some View {
        FlyoutChrome(width: 360, padding: 16, links: links) {
            switch page {
            case .main: if Settings.shared.taskbarStyle == .horizon { HorizonControls(go: go) } else { main }
            case .wifi: WiFiPage(back: { go(.main) })
            case .bluetooth: BluetoothPage(back: { go(.main) })
            case .sound: SoundPage(back: { go(.main) })
            }
        }
    }

    private var links: [FlyoutLink] {
        func link(_ t: String, _ pane: String) -> [FlyoutLink] { [FlyoutLink(title: t) { SystemActions.openSettings(pane); FlyoutController.shared.close() }] }
        switch page {
        case .main: return []
        case .wifi: return link(L("Weitere WLAN-Einstellungen"), "com.apple.wifi-settings-extension")
        case .bluetooth: return link(L("Weitere Bluetooth-Einstellungen"), "com.apple.BluetoothSettings")
        case .sound: return link(L("Weitere Toneinstellungen"), "com.apple.Sound-Settings.extension")
        }
    }

    private var main: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 10) {
                ToggleTile(symbol: net.wifiOn ? "wifi" : "wifi.slash",
                           title: net.wifiOn ? (net.ssid ?? (net.wifiConnected ? L("Verbunden") : L("Nicht verbunden"))) : L("WLAN"),
                           isOn: net.wifiOn,
                           toggle: { net.setWiFi(!net.wifiOn) },
                           more: { withAnimation(.easeOut(duration: 0.18)) { page = .wifi }; net.scan() })
                ToggleTile(symbol: "dot.radiowaves.left.and.right",
                           title: net.btOn ? (net.btDevices.first { $0.connected }?.name ?? "Bluetooth") : "Bluetooth",
                           isOn: net.btOn,
                           toggle: { net.setBluetooth(!net.btOn) },
                           more: { withAnimation(.easeOut(duration: 0.18)) { page = .bluetooth }; net.refreshBluetooth() })
                LinkTile(symbol: "moon.fill", title: L("Fokus"), pane: "com.apple.Focus-Settings.extension")
            }
            HStack(alignment: .top, spacing: 10) {
                LinkTile(symbol: "sun.max.fill", title: L("Anzeigen"), pane: "com.apple.Displays-Settings.extension")
                LinkTile(symbol: "accessibility", title: L("Bedienungshilfen"), pane: "com.apple.Accessibility-Settings.extension")
                LinkTile(symbol: "bolt.fill", title: L("Energie"), pane: "com.apple.Battery-Settings.extension")
            }

            HStack(spacing: 10) {
                Button { net.toggleMute() } label: { SpeakerGlyph(volume: net.volume, muted: net.muted).frame(width: 30, height: 30) }
                    .buttonStyle(FlyoutIconStyle()).help(net.muted ? L("Ton einschalten") : L("Stummschalten"))
                FlyoutSlider(value: Binding(get: { net.muted ? 0 : net.volume }, set: { net.setVolume($0) }))
                Text(verbatim: "\(net.muted ? 0 : Int(net.volume))").monospacedDigit().frame(width: 24, alignment: .trailing)
                Button { go(.sound) } label: { UISymbol(sf: "chevron.right", code: 0xE76C, size: 11).flipsForRightToLeftLayoutDirection(true).frame(width: 26, height: 30) }
                    .buttonStyle(FlyoutIconStyle())
                    .help(audio.currentName.map { L("Ausgabegerät auswählen (jetzt: \($0))") } ?? L("Ausgabegerät auswählen"))
            }

            FlyoutDivider()
            HStack {
                if let b = battery {
                    Image(systemName: b.symbol)
                    Text(b.charging ? L("\(b.percent) % · lädt") : L("\(b.percent) %"))
                }
                Spacer()
                Button { SystemActions.openSettings("") } label: { UISymbol(sf: "gearshape", code: 0xE713, size: 15).frame(width: 30, height: 30) }
                    .buttonStyle(FlyoutIconStyle())
                    .help(L("Systemeinstellungen"))
            }
        }
        .transition(.move(edge: .leading).combined(with: .opacity))
    }
}

private func tileCode(_ sf: String) -> UInt32 {
    ["wifi": 0xE701, "wifi.slash": 0xF384, "dot.radiowaves.left.and.right": 0xE702, "moon.fill": 0xE708, "sun.max.fill": 0xE706,
     "accessibility": 0xE776, "bolt.fill": 0xE945][sf] ?? 0
}

/// Geteilte Kachel wie in Windows 11 (links Ein/Aus, rechts „›“) bzw. quadratische Kachel wie im Info-Center von Windows 10
struct ToggleTile: View {
    let symbol: String
    let title: String
    let isOn: Bool
    let toggle: () -> Void
    let more: () -> Void

    var body: some View {
        if Settings.shared.taskbarStyle == .win10 {
            Win10Tile(symbol: symbol, title: title, isOn: isOn, action: toggle, more: more)
        } else {
            VStack(spacing: 6) {
                HStack(spacing: 0) {
                    Button(action: toggle) {
                        UISymbol(sf: symbol, code: tileCode(symbol), size: 15).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Rectangle().fill(isOn ? Color.white.opacity(0.35) : Color.primary.opacity(0.12)).frame(width: 0.5, height: 22)
                    Button(action: more) {
                        UISymbol(sf: "chevron.right", code: 0xE76C, size: 10).flipsForRightToLeftLayoutDirection(true).frame(width: 30).frame(maxHeight: .infinity).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .foregroundStyle(isOn ? Color.white : Color.primary)
                .frame(width: 102, height: 48)
                .background(RoundedRectangle(cornerRadius: 4).fill(isOn ? Color.accentColor : Color.primary.opacity(0.07)))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(isOn ? 0 : 0.1), lineWidth: 0.5))
                .animation(.easeOut(duration: 0.15), value: isOn)
                Text(title).font(.ui(size: 12)).lineLimit(1).truncationMode(.tail).frame(width: 102)
            }
        }
    }
}

struct LinkTile: View {
    let symbol: String
    let title: String
    let pane: String
    private func open() { SystemActions.openSettings(pane); FlyoutController.shared.close() }

    var body: some View {
        Group {
            if Settings.shared.taskbarStyle == .win10 {
                Win10Tile(symbol: symbol, title: title, isOn: false, action: open, more: nil)
            } else {
                Button(action: open) {
                    VStack(spacing: 6) {
                        UISymbol(sf: symbol, code: tileCode(symbol), size: 15)
                            .frame(width: 102, height: 48)
                            .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.07)))
                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
                            .overlay(alignment: .topTrailing) {
                                Image(systemName: "arrow.up.forward").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary).padding(6)
                            }
                        Text(title).font(.ui(size: 12)).lineLimit(1).frame(width: 102)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .help(L("\(title)-Einstellungen öffnen"))
    }
}

private struct Win10Tile: View {
    let symbol: String, title: String, isOn: Bool
    let action: () -> Void
    let more: (() -> Void)?
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading) {
                UISymbol(sf: symbol, code: tileCode(symbol), size: 16)
                Spacer(minLength: 0)
                Text(title).font(.ui(size: 12)).lineLimit(1)
            }
            .padding(8).frame(width: 104, height: 76, alignment: .leading)
            .foregroundStyle(isOn ? Color.white : Color.primary)
            .background(isOn ? Color.accentColor : Color.primary.opacity(0.13))
            .overlay(Rectangle().strokeBorder(Color.primary.opacity(hover ? 0.45 : 0), lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            if let more {
                Button(action: more) { UISymbol(sf: "chevron.right", code: 0xE76C, size: 10).flipsForRightToLeftLayoutDirection(true).frame(width: 28, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(isOn ? Color.white : Color.primary).help(L("Details"))
            }
        }
        .onHover { hover = $0 }
    }
}

// MARK: - Detailseiten

struct PageHeader: View {
    let title: String
    let back: (() -> Void)?
    var isOn: Binding<Bool>?

    var body: some View {
        let style = Settings.shared.taskbarStyle
        HStack(spacing: 8) {
            if let back {
                Button(action: back) { UISymbol(sf: "chevron.left", code: 0xE76B, size: 12).flipsForRightToLeftLayoutDirection(true).frame(width: 28, height: 28) }
                    .buttonStyle(FlyoutIconStyle()).help(L("Zurück"))
            }
            Text(title).font(.ui(size: style == .win7 || style == .xp ? 12 : 14, weight: style == .win7 || style == .win10 ? .regular : .semibold))
                .foregroundStyle(style == .win7 ? Color(hex: 0x003399) : Color.primary)
            Spacer(minLength: 0)
            if let isOn, style != .win7, style != .xp { FlyoutToggle(title: "", isOn: isOn) }
        }
    }
}

struct WiFiPage: View {
    let back: (() -> Void)?
    /// Nur in den getrennten Menüs (nicht in Windows 11): Wechsel zu den Bluetooth-Geräten
    var openBluetooth: (() -> Void)? = nil
    @ObservedObject private var net = Connectivity.shared
    @State private var expanded: String?
    @State private var password = ""
    @State private var connecting = false
    @State private var error: String?
    /// Für das aufgeklappte Netzwerk ist ein Passwort gemerkt → Eingabefeld ausblenden
    @State private var remembered = false

    private var wifiOn: Binding<Bool> { Binding(get: { net.wifiOn }, set: { net.setWiFi($0) }) }

    var body: some View {
        let style = Settings.shared.taskbarStyle, classic = style == .win7 || style == .xp
        let others = net.networks.filter { $0.ssid != net.ssid }
        VStack(alignment: .leading, spacing: 10) {
            PageHeader(title: classic ? (net.wifiConnected ? L("Zurzeit verbunden mit:") : L("Nicht verbunden")) : L("WLAN"), back: back, isOn: wifiOn)

            if net.wifiOn {
                if net.wifiConnected {
                    HStack(spacing: 10) {
                        if style == .xp, let i = Originals.xp("wifi") { Image(nsImage: i).resizable().interpolation(.high).frame(width: 24, height: 24) }
                        else { SignalGlyph(level: net.wifiLevel, size: 20).foregroundStyle(style == .win10 ? Color.primary : style.accent) }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(net.ssid ?? L("Verbundenes Netzwerk")).font(.ui(size: 13, weight: classic || style == .linux ? .bold : .regular)).lineLimit(1)
                            Text(classic ? L("Internetzugriff") : L("Verbunden, gesichert")).font(.ui(size: 11)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(L("Trennen")) { net.disconnect() }.buttonStyle(FlyoutButtonStyle())
                    }
                    .padding(style == .win7 ? 2 : 10)
                    .background(RoundedRectangle(cornerRadius: style == .win10 || style == .xp ? 0 : 4)
                        .fill(style == .xp ? Color.white : style.accent.opacity(style == .win7 ? 0 : (style == .win10 ? 0.35 : 0.14))))
                    .overlay(Rectangle().strokeBorder(Color(hex: 0x7F9DB9).opacity(style == .xp ? 1 : 0), lineWidth: 1))
                }

                if net.needsLocation {
                    LinkText(title: L("Netzwerknamen anzeigen: Ortungsdienste erlauben")) { net.requestLocation() }
                }

                if style == .win7 { FlyoutDivider() }
                HStack {
                    Text(style == .win7 ? L("Drahtlosnetzwerkverbindung") : (style == .xp ? L("Drahtlosnetzwerk auswählen:") : L("Verfügbare Netzwerke")))
                        .font(.ui(size: classic ? 12 : 11)).foregroundStyle(style == .win7 ? Color(hex: 0x003399) : (style == .xp ? Color.primary : Color.secondary))
                    Spacer()
                    if net.scanning { ProgressView().controlSize(.small).frame(width: 22, height: 22) }
                    else {
                        Button { net.scan() } label: { UISymbol(sf: "arrow.clockwise", code: 0xE72C, size: 12).frame(width: 22, height: 22) }
                            .buttonStyle(FlyoutIconStyle()).help(L("Aktualisieren"))
                    }
                }

                FlyoutList(count: others.count + (expanded == nil ? 0 : 3), rowHeight: rowHeight, limit: style == .win10 ? 6 : 8) {
                    ForEach(others) { n in row(n) }
                    if others.isEmpty {
                        Text(net.scanning ? L("Suche Netzwerke …") : L("Keine weiteren Netzwerke gefunden")).font(.ui(size: 11)).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity).padding(.vertical, 8)
                    }
                }
            } else {
                Text(L("WLAN ist ausgeschaltet.")).foregroundStyle(.secondary).padding(.vertical, 12)
            }

            if classic || openBluetooth != nil {
                FlyoutDivider()
                HStack {
                    if classic { FlyoutToggle(title: L("WLAN eingeschaltet"), isOn: wifiOn) }
                    Spacer(minLength: 0)
                    if let openBluetooth { LinkText(title: L("Bluetooth-Geräte"), action: openBluetooth) }
                }
            }
        }
        .transition(.move(edge: .trailing).combined(with: .opacity))
    }

    private var rowHeight: CGFloat {
        switch Settings.shared.taskbarStyle {
        case .win7: return 26
        case .xp: return 40
        case .win10: return 50
        case .win11, .horizon: return 40
        case .linux: return 34
        }
    }

    private func row(_ n: WiFiNet) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeOut(duration: 0.15)) {
                    expanded = expanded == n.ssid ? nil : n.ssid
                    password = ""; error = nil
                    remembered = n.secure && WiFiPasswords.exists(n.ssid)
                }
                NSApp.activate(ignoringOtherApps: true)
            } label: {
                let style = Settings.shared.taskbarStyle, two = style == .win10 || style == .xp
                HStack(spacing: 10) {
                    if style == .xp, let i = Originals.xp("wifi") { Image(nsImage: i).resizable().interpolation(.high).frame(width: 20, height: 20) }
                    else if style != .win7 { SignalGlyph(level: n.level, size: style == .win10 ? 20 : 15).frame(width: 24) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(n.ssid).font(.ui(size: style == .win10 ? 14 : 12, weight: style == .xp ? .bold : .regular)).lineLimit(1)
                        if two { Text(n.secure ? (style == .xp ? L("Sicherheitsaktiviertes Drahtlosnetzwerk") : L("Gesichert")) : L("Offen")).font(.ui(size: 11)).opacity(0.7).lineLimit(1) }
                    }
                    Spacer(minLength: 0)
                    if n.secure && !two { UISymbol(sf: "lock.fill", code: 0xE72E, size: 10).foregroundStyle(.secondary) }
                    if style == .win7 || style == .xp { SignalGlyph(level: n.level, size: 15) }
                }
            }
            .buttonStyle(FlyoutRowStyle(selected: expanded == n.ssid, height: rowHeight))

            if expanded == n.ssid {
                VStack(alignment: .leading, spacing: 6) {
                    if n.secure && !remembered {
                        SecureField(L("WLAN-Passwort"), text: $password)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { if !password.isEmpty && !connecting { connect(n) } }
                        Text(L("Nur einmal nötig, wird danach im Schlüsselbund gemerkt."))
                            .font(.ui(size: 11)).foregroundStyle(.secondary)
                    }
                    if let error {
                        Text(error).font(.ui(size: 11)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack {
                        if n.secure && !remembered {
                            LinkText(title: L("Passwort vergessen?")) { SystemActions.openSettings("com.apple.wifi-settings-extension") }
                                .help(L("Öffnet die WLAN-Einstellungen. Dort verbindet macOS mit seinem eigenen gespeicherten Passwort."))
                        }
                        Spacer()
                        Button(connecting ? L("Verbinde …") : L("Verbinden")) { connect(n) }
                            .buttonStyle(FlyoutButtonStyle(prominent: true))
                            .disabled(connecting || (n.secure && !remembered && password.isEmpty))
                    }
                }
                .padding(.horizontal, 10).padding(.bottom, 6)
            }
        }
    }

    private func connect(_ n: WiFiNet) {
        connecting = true; error = nil
        net.connect(n, password: password) { err in
            connecting = false
            // Gemerktes Passwort passt nicht (mehr) → Eingabefeld wieder zeigen
            if let err { error = err; remembered = false } else { expanded = nil; password = ""; net.scan() }
        }
    }
}

struct BluetoothPage: View {
    let back: () -> Void
    @ObservedObject private var net = Connectivity.shared

    var body: some View {
        let style = Settings.shared.taskbarStyle, classic = style == .win7 || style == .xp
        let on = Binding(get: { net.btOn }, set: { net.setBluetooth($0) })
        VStack(alignment: .leading, spacing: 10) {
            PageHeader(title: classic ? L("Gekoppelte Geräte:") : "Bluetooth", back: back, isOn: on)
            if net.btOn {
                FlyoutList(count: net.btDevices.count, rowHeight: 42, limit: 6) {
                    ForEach(net.btDevices) { d in
                        Button { net.toggleDevice(d) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: d.symbol).frame(width: 22)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(d.name).lineLimit(1)
                                    Text(d.connected ? L("Verbunden") : L("Nicht verbunden")).font(.ui(size: 11)).opacity(0.65)
                                }
                                Spacer(minLength: 0)
                                if net.btBusy.contains(d.id) { ProgressView().controlSize(.small) }
                                else { Text(d.connected ? L("Trennen") : L("Verbinden")).font(.ui(size: 11)).foregroundStyle(style == .xp && d.connected ? Color.white : style.linkColor) }
                            }
                        }
                        .buttonStyle(FlyoutRowStyle(selected: d.connected, height: 42))
                    }
                    if net.btDevices.isEmpty { Text(L("Keine gekoppelten Geräte")).font(.ui(size: 11)).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 8) }
                }
            } else {
                Text(L("Bluetooth ist ausgeschaltet.")).foregroundStyle(.secondary).padding(.vertical, 12)
            }
            if classic { FlyoutDivider(); FlyoutToggle(title: L("Bluetooth eingeschaltet"), isOn: on) }
        }
        .transition(.move(edge: .trailing).combined(with: .opacity))
    }
}
