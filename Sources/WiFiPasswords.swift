import Foundation
import Security

/// Eigene WLAN-Passwörter der Taskleiste im Anmelde-Schlüsselbund.
/// macOS gibt die vom System gespeicherten WLAN-Passwörter nicht an andere Apps weiter, deshalb merkt sich
/// die Taskleiste ein Passwort selbst – aber erst, nachdem die Verbindung damit geklappt hat.
enum WiFiPasswords {
    private static func query(_ ssid: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "Taskleiste WLAN",
         kSecAttrAccount as String: ssid]
    }

    /// Prüft nur, ob ein Eintrag existiert (liest das Passwort nicht).
    static func exists(_ ssid: String) -> Bool {
        SecItemCopyMatching(query(ssid) as CFDictionary, nil) == errSecSuccess
    }

    static func load(_ ssid: String) -> String? {
        var q = query(ssid)
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func save(_ ssid: String, _ password: String) -> Bool {
        let data = Data(password.utf8)
        let status = SecItemUpdate(query(ssid) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var q = query(ssid)
        q[kSecValueData as String] = data
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}
