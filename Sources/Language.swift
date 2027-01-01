import SwiftUI

/// Text in der Sprache, die in macOS eingestellt ist. Der deutsche Text ist der Schlüssel,
/// die Übersetzungen liegen in Resources/Languages/<Sprache>.lproj. Fehlt eine Sprache, gilt Englisch.
func L(_ text: String.LocalizationValue) -> String { String(localized: text, locale: appLocale) }

/// Datum und Uhrzeit wie in macOS eingestellt, aber immer im gregorianischen Kalender, weil der Monatskalender so rechnet
let appLocale: Locale = {
    var c = Locale.Components(locale: .current)
    c.calendar = .gregorian
    c.numberingSystem = Locale.NumberingSystem("latn")
    return Locale(components: c)
}()

/// Arabisch läuft von rechts nach links: Startknopf rechts, Infobereich links
let rightToLeft = Locale.Language(identifier: Bundle.main.preferredLocalizations.first ?? "en").characterDirection == .rightToLeft

/// Muss vor dem ersten Zugriff auf NSApplication laufen. macOS spiegelt Fenster sonst nur, wenn das ganze System so läuft.
func applyReadingDirection() {
    var args = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
    args["AppleTextDirection"] = rightToLeft
    args["NSForceRightToLeftWritingDirection"] = rightToLeft
    UserDefaults.standard.setVolatileDomain(args, forName: UserDefaults.argumentDomain)
}

/// Datum nach Vorlage („EEEE“, „jmm“ …), Reihenfolge und 12 oder 24 Stunden passend zur Region
func localDate(_ template: String, _ d: Date) -> String {
    let f = DateFormatter()
    f.locale = appLocale
    f.setLocalizedDateFormatFromTemplate(template)
    return f.string(from: d)
}
