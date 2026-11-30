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
        if location.authorizationStatus == .notDetermined { location.requestWhenInUseAuthorization() }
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

    /// Verbindet mit einem Netzwerk. Ohne Passwort wird es mit gespeicherten Daten / offenem Netz versucht.
    func connect(_ ssid: String, password: String?, completion: @escaping (String?) -> Void) {
        guard let iface = wifi.interface() else { completion("Keine WLAN-Schnittstelle gefunden."); return }
        queue.async {
            var message: String?
            do {
                let nets = try iface.scanForNetworks(withName: ssid)
                guard let net = nets.max(by: { $0.rssiValue < $1.rssiValue }) else { throw NSError(domain: "", code: 1) }
                try iface.associate(to: net, password: (password?.isEmpty ?? true) ? nil : password)
            } catch {
                // Fallback: macOS-eigenes Werkzeug nutzt gespeicherte Passwörter aus dem Schlüsselbund
                if password?.isEmpty ?? true, let name = iface.interfaceName {
                    let out = DockManager.run("/usr/sbin/networksetup", ["-setairportnetwork", name, ssid])
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !out.isEmpty { message = out }
                } else {
                    message = "Verbindung fehlgeschlagen. Passwort prüfen."
                }
            }
            let result = message
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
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
                         name: d.name ?? d.addressString ?? "Gerät",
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
    enum Page { case main, wifi, bluetooth }
    @ObservedObject private var net = Connectivity.shared
    @State private var page: Page = .main
    private let battery = BatteryInfo.current()

    var body: some View {
        Group {
            switch page {
            case .main: main
            case .wifi: WiFiPage(back: { withAnimation(.easeOut(duration: 0.18)) { page = .main } })
            case .bluetooth: BluetoothPage(back: { withAnimation(.easeOut(duration: 0.18)) { page = .main } })
            }
        }
        .frame(width: 360)
    }

    private var main: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 10) {
                ToggleTile(symbol: net.wifiOn ? "wifi" : "wifi.slash",
                           title: net.wifiOn ? (net.ssid ?? (net.wifiConnected ? "Verbunden" : "Nicht verbunden")) : "WLAN",
                           isOn: net.wifiOn,
                           toggle: { net.setWiFi(!net.wifiOn) },
                           more: { withAnimation(.easeOut(duration: 0.18)) { page = .wifi }; net.scan() })
                ToggleTile(symbol: "dot.radiowaves.left.and.right",
                           title: net.btOn ? (net.btDevices.first { $0.connected }?.name ?? "Bluetooth") : "Bluetooth",
                           isOn: net.btOn,
                           toggle: { net.setBluetooth(!net.btOn) },
                           more: { withAnimation(.easeOut(duration: 0.18)) { page = .bluetooth }; net.refreshBluetooth() })
                LinkTile(symbol: "moon.fill", title: "Fokus", pane: "com.apple.Focus-Settings.extension")
            }
            HStack(alignment: .top, spacing: 10) {
                LinkTile(symbol: "sun.max.fill", title: "Anzeigen", pane: "com.apple.Displays-Settings.extension")
                LinkTile(symbol: "accessibility", title: "Bedienungshilfen", pane: "com.apple.Accessibility-Settings.extension")
                LinkTile(symbol: "bolt.fill", title: "Energie", pane: "com.apple.Battery-Settings.extension")
            }

            HStack(spacing: 10) {
                Button { net.toggleMute() } label: {
                    Image(systemName: net.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", variableValue: net.volume / 100)
                        .frame(width: 22)
                }
                .buttonStyle(HoverButtonStyle(width: 30, height: 30))
                .help(net.muted ? "Ton einschalten" : "Stummschalten")
                Slider(value: Binding(get: { net.muted ? 0 : net.volume }, set: { net.setVolume($0) }), in: 0...100)
                Text("\(net.muted ? 0 : Int(net.volume))").font(.caption).monospacedDigit().frame(width: 24, alignment: .trailing)
            }

            Divider()
            HStack {
                if let b = battery {
                    Image(systemName: b.symbol)
                    Text("\(b.percent) %\(b.charging ? " · lädt" : "")").font(.callout)
                }
                Spacer()
                Button { SystemActions.openSettings("") } label: { Image(systemName: "gearshape") }
                    .buttonStyle(HoverButtonStyle(width: 30, height: 30))
                    .help("Systemeinstellungen")
            }
        }
        .padding(16)
        .transition(.move(edge: .leading).combined(with: .opacity))
    }
}

/// Geteilte Kachel wie in Windows 11: links Ein/Aus, rechts „›“ für Details.
struct ToggleTile: View {
    let symbol: String
    let title: String
    let isOn: Bool
    let toggle: () -> Void
    let more: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                Button(action: toggle) {
                    Image(systemName: symbol).font(.system(size: 14, weight: .medium))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Rectangle().fill(isOn ? Color.white.opacity(0.35) : Color.primary.opacity(0.12)).frame(width: 0.5, height: 22)
                Button(action: more) {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                        .frame(width: 30).frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .foregroundStyle(isOn ? Color.white : Color.primary)
            .frame(width: 104, height: 46)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isOn ? Color.accentColor : Color.primary.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(isOn ? 0 : 0.1), lineWidth: 0.5))
            .animation(.easeOut(duration: 0.15), value: isOn)

            Text(title).font(.caption).lineLimit(1).truncationMode(.tail).frame(width: 104)
        }
    }
}

struct LinkTile: View {
    let symbol: String
    let title: String
    let pane: String

    var body: some View {
        Button { SystemActions.openSettings(pane) } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 14))
                    .frame(width: 104, height: 46)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.08)))
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: "arrow.up.forward").font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.secondary).padding(6)
                    }
                Text(title).font(.caption).lineLimit(1).frame(width: 104)
            }
        }
        .buttonStyle(.plain)
        .help("\(title)-Einstellungen öffnen")
    }
}

// MARK: - Detailseiten

struct PageHeader: View {
    let title: String
    let back: () -> Void
    @Binding var isOn: Bool

    var body: some View {
        HStack {
            Button(action: back) { Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold)) }
                .buttonStyle(HoverButtonStyle(width: 28, height: 28))
            Text(title).font(.system(size: 14, weight: .semibold))
            Spacer()
            Toggle("", isOn: $isOn).toggleStyle(.switch).labelsHidden()
        }
    }
}

struct WiFiPage: View {
    let back: () -> Void
    @ObservedObject private var net = Connectivity.shared
    @State private var expanded: String?
    @State private var password = ""
    @State private var connecting = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PageHeader(title: "WLAN", back: back, isOn: Binding(get: { net.wifiOn }, set: { net.setWiFi($0) }))

            if net.wifiOn {
                if net.wifiConnected {
                    HStack(spacing: 10) {
                        Image(systemName: "wifi", variableValue: net.wifiLevel).foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(net.ssid ?? "Verbundenes Netzwerk").font(.system(size: 13, weight: .medium))
                            Text("Verbunden, gesichert").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Trennen") { net.disconnect() }.controlSize(.small)
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.12)))
                }

                if net.needsLocation {
                    Button { net.requestLocation() } label: {
                        Label("Netzwerknamen anzeigen: Ortungsdienste erlauben", systemImage: "location")
                            .font(.caption)
                    }
                    .buttonStyle(.link)
                }

                HStack {
                    Text("Verfügbare Netzwerke").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if net.scanning { ProgressView().controlSize(.small) }
                    else {
                        Button { net.scan() } label: { Image(systemName: "arrow.clockwise").font(.caption) }
                            .buttonStyle(HoverButtonStyle(width: 22, height: 22)).help("Aktualisieren")
                    }
                }

                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(net.networks.filter { $0.ssid != net.ssid }) { n in row(n) }
                        if net.networks.isEmpty && !net.scanning {
                            Text("Keine Netzwerke gefunden").font(.caption).foregroundStyle(.secondary).padding(.vertical, 8)
                        }
                    }
                }
                .frame(height: 230)
            } else {
                Text("WLAN ist ausgeschaltet.").font(.callout).foregroundStyle(.secondary).padding(.vertical, 20)
            }

            Divider()
            Button("Weitere WLAN-Einstellungen") { SystemActions.openSettings("com.apple.wifi-settings-extension") }
                .buttonStyle(.link).font(.caption)
        }
        .padding(16)
        .transition(.move(edge: .trailing).combined(with: .opacity))
    }

    private func row(_ n: WiFiNet) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeOut(duration: 0.15)) {
                    expanded = expanded == n.ssid ? nil : n.ssid
                    password = ""; error = nil
                }
                NSApp.activate(ignoringOtherApps: true)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "wifi", variableValue: n.level).frame(width: 20)
                    Text(n.ssid).font(.system(size: 12)).lineLimit(1)
                    Spacer()
                    if n.secure { Image(systemName: "lock.fill").font(.system(size: 9)).foregroundStyle(.secondary) }
                }
                .padding(.horizontal, 8)
            }
            .buttonStyle(HoverButtonStyle(width: nil, height: 32, active: expanded == n.ssid))

            if expanded == n.ssid {
                VStack(alignment: .leading, spacing: 6) {
                    if n.secure {
                        SecureField("Netzwerksicherheitsschlüssel (leer = gespeichert)", text: $password)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { connect(n) }
                    }
                    HStack {
                        if let error { Text(error).font(.caption2).foregroundStyle(.red).lineLimit(2) }
                        Spacer()
                        Button(connecting ? "Verbinde …" : "Verbinden") { connect(n) }
                            .buttonStyle(.borderedProminent).controlSize(.small).disabled(connecting)
                    }
                }
                .padding(.horizontal, 10).padding(.bottom, 6)
            }
        }
    }

    private func connect(_ n: WiFiNet) {
        connecting = true; error = nil
        net.connect(n.ssid, password: password) { err in
            connecting = false
            if let err { error = err } else { expanded = nil; password = ""; net.scan() }
        }
    }
}

struct BluetoothPage: View {
    let back: () -> Void
    @ObservedObject private var net = Connectivity.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PageHeader(title: "Bluetooth", back: back, isOn: Binding(get: { net.btOn }, set: { net.setBluetooth($0) }))

            if net.btOn {
                Text("Gekoppelte Geräte").font(.caption).foregroundStyle(.secondary)
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(net.btDevices) { d in
                            Button { net.toggleDevice(d) } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: d.symbol).frame(width: 20)
                                        .foregroundStyle(d.connected ? Color.accentColor : Color.primary)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(d.name).font(.system(size: 12)).lineLimit(1)
                                        Text(d.connected ? "Verbunden" : "Nicht verbunden").font(.caption2).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if net.btBusy.contains(d.id) { ProgressView().controlSize(.small) }
                                    else {
                                        Text(d.connected ? "Trennen" : "Verbinden").font(.caption).foregroundStyle(Color.accentColor)
                                    }
                                }
                                .padding(.horizontal, 8)
                            }
                            .buttonStyle(HoverButtonStyle(width: nil, height: 40, active: d.connected))
                        }
                        if net.btDevices.isEmpty {
                            Text("Keine gekoppelten Geräte").font(.caption).foregroundStyle(.secondary).padding(.vertical, 8)
                        }
                    }
                }
                .frame(height: 230)
            } else {
                Text("Bluetooth ist ausgeschaltet.").font(.callout).foregroundStyle(.secondary).padding(.vertical, 20)
            }

            Divider()
            Button("Neues Gerät hinzufügen / Weitere Einstellungen") { SystemActions.openSettings("com.apple.BluetoothSettings") }
                .buttonStyle(.link).font(.caption)
        }
        .padding(16)
        .transition(.move(edge: .trailing).combined(with: .opacity))
    }
}

