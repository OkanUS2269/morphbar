import AppKit
import SwiftUI
import CoreLocation

/// Wetter-Widget wie in Windows 11: Symbol + Temperatur in der Taskleiste, Details im Flyout.
/// Daten: Open-Meteo (kostenlos, ohne Konto). Standort: Ortungsdienste (auf ~1 km gerundet) oder ein fester Ort.
final class WeatherModel: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = WeatherModel()

    struct Hour: Identifiable { let id = UUID(); let time: Date; let temp: Double; let code: Int; let isDay: Bool }
    struct Day: Identifiable { let id = UUID(); let date: Date; let max: Double; let min: Double; let code: Int }

    @Published var place: String?
    @Published var temp: Double?
    @Published var feels: Double?
    @Published var code = 0
    @Published var isDay = true
    @Published var humidity: Double?
    @Published var wind: Double?
    @Published var hours: [Hour] = []
    @Published var days: [Day] = []
    @Published var problem: String?
    @Published var updated: Date?

    private let location = CLLocationManager()
    private var timer: Timer?
    private var coord: CLLocationCoordinate2D?
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyKilometer
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 15 * 60, repeats: true) { [weak self] _ in self?.refresh() }
    }

    private var pendingRefresh: DispatchWorkItem?
    /// Beim Tippen des Orts erst nach einer kurzen Pause suchen
    func refreshSoon() {
        pendingRefresh?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.refresh() }
        pendingRefresh = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: item)
    }

    func refresh() {
        let city = Settings.shared.weatherCity.trimmingCharacters(in: .whitespaces)
        if !city.isEmpty { geocode(city); return }
        switch location.authorizationStatus {
        case .notDetermined:
            if !Welcome.active { location.requestWhenInUseAuthorization() }
        case .denied, .restricted:
            problem = L("Kein Standort: Ortungsdienste für Morphbar erlauben oder in den Einstellungen einen Ort eintragen.")
        default:
            location.requestLocation()
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if Settings.shared.weatherCity.isEmpty, manager.authorizationStatus != .notDetermined { refresh() }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        CLGeocoder().reverseGeocodeLocation(loc) { [weak self] marks, _ in
            DispatchQueue.main.async { self?.place = marks?.first?.locality ?? marks?.first?.name }
        }
        load(loc.coordinate)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if let c = coord { load(c) } else { problem = L("Standort konnte nicht ermittelt werden.") }
    }

    /// Fester Ort über die Ortssuche von Open-Meteo
    private func geocode(_ name: String) {
        var c = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        c.queryItems = [.init(name: "name", value: name), .init(name: "count", value: "1"), .init(name: "language", value: "de")]
        URLSession.shared.dataTask(with: c.url!) { [weak self] data, _, _ in
            guard let self else { return }
            guard let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let r = (json["results"] as? [[String: Any]])?.first,
                  let lat = r["latitude"] as? Double, let lon = r["longitude"] as? Double else {
                DispatchQueue.main.async { self.problem = L("Ort „\(name)“ nicht gefunden.") }
                return
            }
            DispatchQueue.main.async {
                self.place = r["name"] as? String ?? name
                self.load(CLLocationCoordinate2D(latitude: lat, longitude: lon))
            }
        }.resume()
    }

    private func load(_ c: CLLocationCoordinate2D) {
        coord = c
        // Auf zwei Nachkommastellen (~1 km) gerundet – genauer muss der Wetterdienst den Ort nicht kennen
        let lat = String(format: "%.2f", c.latitude), lon = String(format: "%.2f", c.longitude)
        let url = URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)"
            + "&current=temperature_2m,apparent_temperature,weather_code,is_day,relative_humidity_2m,wind_speed_10m"
            + "&hourly=temperature_2m,weather_code,is_day&daily=temperature_2m_max,temperature_2m_min,weather_code"
            + "&timezone=auto&forecast_days=5")!
        URLSession.shared.dataTask(with: url) { [weak self] data, _, error in
            guard let self else { return }
            guard let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let cur = json["current"] as? [String: Any] else {
                DispatchQueue.main.async { self.problem = L("Wetterdaten nicht erreichbar.") }
                return
            }
            let offset = json["utc_offset_seconds"] as? Int ?? 0
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "en_US_POSIX")
            fmt.timeZone = TimeZone(secondsFromGMT: offset)
            fmt.dateFormat = "yyyy-MM-dd'T'HH:mm"
            let dayFmt = DateFormatter()
            dayFmt.locale = fmt.locale; dayFmt.timeZone = fmt.timeZone; dayFmt.dateFormat = "yyyy-MM-dd"

            var hours: [Hour] = []
            if let h = json["hourly"] as? [String: Any], let t = h["time"] as? [String],
               let temps = h["temperature_2m"] as? [Double], let codes = h["weather_code"] as? [Int] {
                let days = h["is_day"] as? [Int] ?? []
                let now = Date()
                for i in t.indices {
                    guard let d = fmt.date(from: t[i]), d > now.addingTimeInterval(-1800), i < temps.count, i < codes.count else { continue }
                    hours.append(Hour(time: d, temp: temps[i], code: codes[i], isDay: i < days.count ? days[i] == 1 : true))
                    if hours.count == 6 { break }
                }
            }
            var days: [Day] = []
            if let d = json["daily"] as? [String: Any], let t = d["time"] as? [String],
               let mx = d["temperature_2m_max"] as? [Double], let mn = d["temperature_2m_min"] as? [Double],
               let codes = d["weather_code"] as? [Int] {
                for i in t.indices where i < mx.count && i < mn.count && i < codes.count {
                    if let date = dayFmt.date(from: t[i]) { days.append(Day(date: date, max: mx[i], min: mn[i], code: codes[i])) }
                }
            }
            DispatchQueue.main.async {
                self.temp = cur["temperature_2m"] as? Double
                self.feels = cur["apparent_temperature"] as? Double
                self.code = cur["weather_code"] as? Int ?? 0
                self.isDay = (cur["is_day"] as? Int ?? 1) == 1
                self.humidity = cur["relative_humidity_2m"] as? Double
                self.wind = cur["wind_speed_10m"] as? Double
                self.hours = hours
                self.days = days
                self.problem = nil
                self.updated = Date()
            }
        }.resume()
    }

    // MARK: WMO-Wettercodes

    static func symbol(_ code: Int, day: Bool) -> String {
        switch code {
        case 0: return day ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: return day ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51, 53, 55, 56, 57: return "cloud.drizzle.fill"
        case 61, 63, 80, 81: return day ? "cloud.sun.rain.fill" : "cloud.rain.fill"
        case 65, 82: return "cloud.heavyrain.fill"
        case 66, 67: return "cloud.sleet.fill"
        case 71, 73, 75, 77, 85, 86: return "cloud.snow.fill"
        case 95, 96, 99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }

    static func text(_ code: Int) -> String {
        switch code {
        case 0: return L("Klar")
        case 1: return L("Überwiegend klar")
        case 2: return L("Teilweise bewölkt")
        case 3: return L("Bewölkt")
        case 45, 48: return L("Nebel")
        case 51, 53, 55: return L("Nieselregen")
        case 56, 57: return L("Gefrierender Niesel")
        case 61, 80: return L("Leichter Regen")
        case 63, 81: return L("Regen")
        case 65, 82: return L("Starker Regen")
        case 66, 67: return L("Eisregen")
        case 71, 85: return L("Leichter Schneefall")
        case 73, 75, 86: return L("Schneefall")
        case 77: return L("Schneegriesel")
        case 95: return L("Gewitter")
        case 96, 99: return L("Gewitter mit Hagel")
        default: return "–"
        }
    }

    var symbol: String { Self.symbol(code, day: isDay) }
    var text: String { Self.text(code) }
}

private func deg(_ v: Double?) -> String { v.map { "\(Int($0.rounded()))°" } ?? "–" }

// MARK: - Taskleisten-Widget

struct WeatherWidget: View {
    let iconSize: CGFloat
    @ObservedObject private var w = WeatherModel.shared
    @State private var open = false

    var body: some View {
        Button { open.toggle(); if open { w.refresh() } } label: {
            HStack(spacing: 7) {
                Image(systemName: w.temp == nil ? "cloud.sun" : w.symbol)
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: iconSize * 0.62))
                VStack(alignment: .leading, spacing: 0) {
                    Text(w.temp == nil ? L("Wetter") : "\(deg(w.temp))C").font(.ui(size: 12, weight: .semibold))
                    Text(w.temp == nil ? L("lädt …") : w.text).font(.ui(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .buttonStyle(HoverButtonStyle(themed: true, width: nil, height: 40, active: open))
        .help(w.place.map { L("Wetter in \($0)") } ?? L("Wetter"))
        .flyout(isPresented: $open) { WeatherFlyout() }
        .onReceive(NotificationCenter.default.publisher(for: .closeTaskbarPopovers)) { _ in open = false }
        .onAppear { w.start() }
    }
}

struct WeatherFlyout: View {
    @ObservedObject private var w = WeatherModel.shared

    var body: some View {
        FlyoutChrome(title: L("Wetter"), width: 340, padding: 16, links: [FlyoutLink(title: L("Wetter-App öffnen")) {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Weather.app")); FlyoutController.shared.close()
        }]) {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(w.place ?? L("Wetter")).font(.ui(size: 15, weight: .semibold))
                    if let u = w.updated {
                        Text(L("Aktualisiert \(localDate("jmm", u))")).font(.ui(size: 11)).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button { w.refresh() } label: { UISymbol(sf: "arrow.clockwise", code: 0xE72C, size: 13).frame(width: 26, height: 26) }
                    .buttonStyle(FlyoutIconStyle()).help(L("Aktualisieren"))
            }

            if let p = w.problem, w.temp == nil {
                Text(p).font(.ui(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button(L("Ortungsdienste öffnen")) { SystemActions.openSettings("com.apple.preference.security?Privacy_LocationServices") }.buttonStyle(FlyoutButtonStyle())
            } else {
                HStack(alignment: .center, spacing: 14) {
                    Image(systemName: w.symbol).symbolRenderingMode(.multicolor).font(.system(size: 46))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(deg(w.temp))C").font(.ui(size: 34, weight: .semibold))
                        Text(w.text).font(.ui(size: 13))
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(L("Gefühlt \(deg(w.feels))")).font(.ui(size: 11))
                        if let h = w.humidity { Text(L("Luftfeuchte \(Int(h)) %")).font(.ui(size: 11)) }
                        if let v = w.wind { Text(L("Wind \(Int(v.rounded())) km/h")).font(.ui(size: 11)) }
                        if let d = w.days.first { Text(L("H \(deg(d.max))  T \(deg(d.min))")).font(.ui(size: 11)) }
                    }
                    .foregroundStyle(.secondary)
                }

                if !w.hours.isEmpty {
                    FlyoutDivider()
                    HStack(spacing: 0) {
                        ForEach(w.hours) { h in
                            VStack(spacing: 5) {
                                Text(localDate("j", h.time)).font(.ui(size: 11)).foregroundStyle(.secondary)
                                Image(systemName: WeatherModel.symbol(h.code, day: h.isDay)).symbolRenderingMode(.multicolor).font(.system(size: 17))
                                    .frame(height: 22)
                                Text(deg(h.temp)).font(.ui(size: 12, weight: .medium))
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                }

                if w.days.count > 1 {
                    FlyoutDivider()
                    VStack(spacing: 6) {
                        ForEach(Array(w.days.prefix(5).enumerated()), id: \.element.id) { i, d in
                            HStack {
                                Text(i == 0 ? L("Heute") : localDate("EEEE", d.date))
                                    .font(.ui(size: 12)).frame(width: 90, alignment: .leading)
                                Image(systemName: WeatherModel.symbol(d.code, day: true)).symbolRenderingMode(.multicolor)
                                    .font(.system(size: 14)).frame(width: 26)
                                Spacer()
                                Text(deg(d.max)).font(.ui(size: 12, weight: .medium))
                                Text(deg(d.min)).font(.ui(size: 12)).foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
                            }
                        }
                    }
                }
            }

            Text(L("Daten: Open-Meteo")).font(.ui(size: 10)).foregroundStyle(.tertiary)
        }
        }
    }
}
