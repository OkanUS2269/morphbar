import AppKit
import SwiftUI
import CoreAudio

/// Soundausgabe wie in den Windows-11-Schnelleinstellungen: Ausgabegeräte auflisten und umschalten.
final class AudioOutputs: ObservableObject {
    static let shared = AudioOutputs()

    struct Device: Identifiable, Hashable {
        let id: AudioDeviceID
        let name: String
        let symbol: String
    }

    @Published private(set) var devices: [Device] = []
    @Published private(set) var current: AudioDeviceID = 0

    private let system = AudioObjectID(kAudioObjectSystemObject)

    private init() {
        refresh()
        // Geräte kommen und gehen (AirPods, Monitor) – Liste und Auswahl aktuell halten
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] {
            var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                  mElement: kAudioObjectPropertyElementMain)
            AudioObjectAddPropertyListenerBlock(system, &addr, DispatchQueue.main) { [weak self] _, _ in self?.refresh() }
        }
    }

    var currentName: String? { devices.first { $0.id == current }?.name }

    func refresh() {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr else { return }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return }

        let list = ids.compactMap { id -> Device? in
            guard hasOutput(id), let name = name(id) else { return nil }
            return Device(id: id, name: name, symbol: symbol(id, name: name))
        }
        if list != devices { devices = list }
        let def = defaultOutput()
        if def != current { current = def }
    }

    func select(_ device: Device) {
        var id = device.id
        let size = UInt32(MemoryLayout<AudioDeviceID>.size)
        for selector in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultSystemOutputDevice] {
            var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                  mElement: kAudioObjectPropertyElementMain)
            AudioObjectSetPropertyData(system, &addr, 0, nil, size, &id)
        }
        current = device.id
        // Lautstärke-Anzeige an das neue Gerät anpassen
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { Connectivity.shared.refreshVolume() }
    }

    // MARK: CoreAudio-Helfer

    private func defaultOutput() -> AudioDeviceID {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &id)
        return id
    }

    private func hasOutput(_ id: AudioDeviceID) -> Bool {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioDevicePropertyScopeOutput,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return false }
        // Versteckte/aggregierte Hilfsgeräte (z. B. von Zoom oder Teams) nicht anzeigen
        var hidden: UInt32 = 0
        var hs = UInt32(MemoryLayout<UInt32>.size)
        var haddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyIsHidden, mScope: kAudioObjectPropertyScopeGlobal,
                                               mElement: kAudioObjectPropertyElementMain)
        if AudioObjectGetPropertyData(id, &haddr, 0, nil, &hs, &hidden) == noErr, hidden != 0 { return false }
        return true
    }

    private func name(_ id: AudioDeviceID) -> String? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &name) == noErr, let n = name?.takeRetainedValue() else { return nil }
        return n as String
    }

    private func transport(_ id: AudioDeviceID) -> UInt32 {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType, mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var t: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &t)
        return t
    }

    private func symbol(_ id: AudioDeviceID, name: String) -> String {
        let n = name.lowercased()
        if n.contains("airpods max") { return "airpodsmax" }
        if n.contains("airpods pro") { return "airpodspro" }
        if n.contains("airpods") { return "airpods" }
        switch transport(id) {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "headphones"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "tv"
        case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
        case kAudioDeviceTransportTypeUSB: return "cable.connector"
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate: return "waveform"
        default: return n.contains("kopfhörer") || n.contains("headphone") ? "headphones" : "hifispeaker.fill"
        }
    }
}

/// Unterseite der Schnelleinstellungen: Ausgabegerät wählen.
struct SoundPage: View {
    let back: () -> Void
    @ObservedObject private var audio = AudioOutputs.shared
    @ObservedObject private var net = Connectivity.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PageHeader(title: L("Soundausgabe"), back: back)
            Text(L("Ausgabegerät auswählen")).font(.ui(size: 11)).foregroundStyle(.secondary)
            DeviceList()
            HStack(spacing: 10) {
                Button { net.toggleMute() } label: { SpeakerGlyph(volume: net.volume, muted: net.muted).frame(width: 30, height: 30) }.buttonStyle(FlyoutIconStyle())
                FlyoutSlider(value: Binding(get: { net.muted ? 0 : net.volume }, set: { net.setVolume($0) }))
            }
        }
        .onAppear { audio.refresh() }
        .transition(.move(edge: .trailing).combined(with: .opacity))
    }
}
