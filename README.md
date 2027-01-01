# Morphbar

A taskbar for macOS that changes its look: Windows 11, 10, 7, XP, Linux (KDE) or its own Apple-inspired style.
*Deutsche Version weiter unten.*

**Website and download: [morphbar.okanuslu.com](https://morphbar.okanuslu.com)**

Morphbar replaces the macOS Dock with a centered taskbar at the bottom of the screen: Start menu, pinned and running apps, window previews, a system tray with quick settings, and Windows-like window management (maximize, minimize to taskbar). It is a native Swift/SwiftUI app with no dependencies.

## Screenshots

<table>
<tr><td width="50%"><img src="docs/screenshots/horizon.webp" alt="Morphbar in the Horizon style"><br><sub><b>Horizon</b></sub></td><td width="50%"><img src="docs/screenshots/windows-11.webp" alt="Morphbar in the Windows 11 style"><br><sub><b>Windows 11</b></sub></td></tr>
<tr><td width="50%"><img src="docs/screenshots/windows-10.webp" alt="Morphbar in the Windows 10 style"><br><sub><b>Windows 10</b></sub></td><td width="50%"><img src="docs/screenshots/windows-7.webp" alt="Morphbar in the Windows 7 style"><br><sub><b>Windows 7</b></sub></td></tr>
<tr><td width="50%"><img src="docs/screenshots/windows-xp.webp" alt="Morphbar in the Windows XP style"><br><sub><b>Windows XP</b></sub></td><td width="50%"><img src="docs/screenshots/linux-kde.webp" alt="Morphbar in the Linux (KDE) style"><br><sub><b>Linux (KDE)</b></sub></td></tr>
</table>

*The Windows and Linux screenshots show original logos, icons and wallpapers. These are not part of the source code: if you build Morphbar yourself, you get its own hand-drawn versions, so it looks slightly different.*

## Features

**Styles**
- Windows 11, Windows 11 Glass, Windows 10, Windows 7, Windows XP, Linux (KDE) and *Horizon*, an original Apple-inspired design with floating glass islands
- Each style brings its own Start menu, flyouts, window switcher and icons, drawn in code when you build from source
- Optional matching wallpaper, light/dark mode, accent color, Finder folder colors and deeper blacks
- Save complete looks as your own designs and switch with one click
- One master switch turns everything off and brings regular macOS back

**Taskbar**
- Centered (or left-aligned) icons, adjustable size (small → extra large)
- Pinned apps + running apps, with Windows-style indicators (short pill = running, long accent pill = active)
- Drag pinned icons to reorder them
- Click an app to switch to it; click the active app to minimize its window, click again to restore it
- Hover an icon for live **window previews**: click a thumbnail to focus that window, ✕ to close it
- Right-click menus for apps (pin/unpin, show in Finder, hide, quit) and for the taskbar itself
- Translucent background that follows light/dark mode; optional "Mica" mode using your blurred wallpaper
- "Show desktop" strip at the far right
- A taskbar on **every display**: secondary taskbars show either all apps or only the apps with windows on that display
- Optional **weather widget** (current location or a fixed city, data from [Open-Meteo](https://open-meteo.com)) with an hourly and 5-day forecast flyout
- Auto-hide, plus optional hiding in full-screen apps or when two windows are tiled side by side
- **Auto-hide:** slides away and reappears when the mouse touches the bottom edge (stays visible while a menu, the Start menu or a preview is open)
- Search like Windows 11: icon only, icon + "Search" label, or a wide search box — in light or dark
- Light or dark taskbar, independent of the macOS appearance
- Search and Task View buttons can be shown or hidden
- Start button styled like a macOS app icon

**Start menu**
- Search all installed apps (Enter launches the best match, falls back to a web search)
- Pinned apps grid, "Recommended", and an A–Z "All apps" list
- User button and power menu: lock, log out, sleep, restart, shut down

**System tray**
- Wi-Fi, volume and battery icons showing live status
- Quick settings like Windows 11: toggle Wi-Fi and Bluetooth, see the connected network and devices, join networks, connect/disconnect Bluetooth devices, volume slider and mute
- Calendar flyout on the clock
- **Hidden icons (˄):** shows apps that live in the macOS menu bar; clicking one opens *that app's menu* right above the taskbar (e.g. Turbo Boost Switcher on/off)

**Window management**
- Green button **maximizes** (fills the screen above the taskbar) instead of entering full screen; click again to restore. Hold ⌥ for the normal macOS full screen
- Red button **quits the app** like ⌘Q (or only when it's the last window); Finder and dialogs close normally, hold ⌥ for a plain close
- **Instant minimize** with no animation (yellow button, ⌘M or a taskbar click); windows come back just as fast
- Maximized or tiled windows never slide under the taskbar
- **Alt + Tab** (⌥ Tab, optionally ⌘ Tab) with window previews in the chosen style

**macOS integration**
- Optionally hide the Dock completely and auto-hide the menu bar (both restored when you quit)
- **Menu bar delay:** when the menu bar is auto-hidden, brushing the top edge no longer reveals it; it opens after up to 1 s, or only while you hold ⌥ (Option)
- Launch at login

**Languages**
- Follows the macOS language: English, German, French, Spanish, Turkish and Arabic (mirrored, right to left). Any other language falls back to English
- To add one, copy `Resources/Languages/en.lproj` and translate the right-hand side

## Requirements

- macOS 14 Sonoma or later (tested on macOS 15 with Intel and macOS 27 with Apple silicon)
- Xcode Command Line Tools (`xcode-select --install`) to build

## Build & run

```bash
./build.sh
open build/Morphbar.app
```

Copy `build/Morphbar.app` to `/Applications` to keep it. Right-click the taskbar → *Taskbar settings* for all options. To build for the other architecture, run `ARCH=arm64 ./build.sh` or `ARCH=x86_64 ./build.sh`.

## Permissions

A welcome window asks for these on first launch:

| Permission | Used for |
|---|---|
| Accessibility | keeping windows above the taskbar, green-button maximize, instant minimize, menu-bar app menus, window previews |
| Screen Recording | thumbnails in window previews |
| Bluetooth | listing and connecting Bluetooth devices in quick settings |
| Location Services | macOS only reveals the Wi-Fi network name to apps with location access; the weather widget uses your location rounded to ~1 km (or a fixed city you enter) |
| Automation (System Events) | restart / shut down / log out, auto-hiding the menu bar |

## How it works (and limitations)

macOS has no API for third-party taskbars, so some features use workarounds:

- **Hiding the Dock:** the Dock is set to auto-hide with a 1000-second delay, so it practically never appears. The original settings are restored when you quit.
- **Instant minimize:** a real macOS minimize always plays the Dock animation. Instead, the window is moved into the bottom-right corner, leaving only 1 px on screen (macOS doesn't allow fully off-screen windows; the same trick is used by window managers like AeroSpace). Other apps still consider the window open, and Mission Control may show it. If the taskbar ever crashes, the next launch moves stranded windows back on screen.
- **Windows above the taskbar:** macOS reserves no space for third-party bars, so windows are resized after they're maximized.
- A few undocumented system functions are used: changing the cursor from a background app, freezing screen updates during a maximize so it happens in one step, and Bluetooth power on/off (the same function the `blueutil` tool uses).
- **Joining Wi-Fi networks:** macOS doesn't share its saved Wi-Fi passwords with other apps, so you enter a password once in quick settings. After a successful connection it is kept in your login keychain.
- Menu-bar apps that show a popover window instead of a menu can't be moved down to the taskbar; their original menu opens at the top.
- **Menu bar delay:** macOS reveals the hidden menu bar when the cursor is within the top ~3 px, with no setting for a delay. The taskbar holds the cursor 5 px below the edge until the chosen time is up or ⌥ is held.

## Project structure

| File | Contents |
|---|---|
| `Sources/main.swift` | App start, taskbar windows |
| `Sources/SettingsView.swift` | Settings window |
| `Sources/Themes.swift`, `StyledIcons.swift`, `Glass.swift` | Styles, drawn icons and glass effect |
| `Sources/Horizon.swift`, `WindowFloor.swift` | The Horizon style |
| `Sources/StartMenuStyles.swift`, `Flyouts.swift` | Start menus and flyouts of the other styles |
| `Sources/AltTab.swift` | Window switcher |
| `Sources/SystemLook.swift`, `FolderIcons.swift` | Wallpaper, accent color, sounds, folder colors |
| `Sources/Designs.swift` | Saved designs |
| `Sources/Welcome.swift` | First launch and permissions |
| `Sources/Language.swift` | Translations and dates |
| `Sources/TaskbarView.swift` | Taskbar UI, icons, drag to reorder, clock and tray |
| `Sources/StartMenu.swift` | Start menu |
| `Sources/Model.swift` | App catalog, pinned/running apps, settings, Dock and menu-bar control |
| `Sources/QuickSettings.swift` | Wi-Fi / Bluetooth / volume quick settings |
| `Sources/WiFiPasswords.swift` | Remembers Wi-Fi passwords entered in quick settings (login keychain) |
| `Sources/TrayExtras.swift` | Hidden icons: mirrors menu-bar app menus |
| `Sources/WindowPreview.swift` | Hover window previews |
| `Sources/WindowGuard.swift` | Keeps windows above the taskbar |
| `Sources/Maximize.swift` | Green-button maximize, ⌘M / yellow-button interception |
| `Sources/Minimize.swift` | Instant minimize and restore |
| `Sources/Weather.swift` | Weather widget and forecast flyout |
| `Sources/Mica.swift` | Optional wallpaper-based background |
| `tools/make_icon.swift` | Generates the app icon |

## Trademarks

Morphbar is an independent project and not affiliated with Microsoft, Apple or KDE. Windows, macOS and KDE are trademarks of their respective owners. The source code contains no original logos, icons, fonts, wallpapers or sounds. The prebuilt downloads of version 1.0 also contain original logos, icons, fonts and other files that belong to their respective owners and are not covered by this project's MIT license. The same applies to those visible in the screenshots.

## License

MIT – see [LICENSE](LICENSE).

---

## Deutsch

**Morphbar** ist eine Taskleiste für macOS, die ihr Aussehen wechselt: Windows 11, 10, 7, XP, Linux (KDE) oder ein eigener Stil nach Apple-Art. Sie ersetzt das Dock durch eine zentrierte Leiste am unteren Bildschirmrand: Startmenü, angeheftete und laufende Apps, Fenstervorschau, Infobereich mit Schnelleinstellungen und Fensterverwaltung wie unter Windows.

**Bauen und starten:**

```bash
./build.sh
open build/Morphbar.app
```

Zum dauerhaften Behalten `build/Morphbar.app` in den Programme-Ordner kopieren. Alle Optionen findest du per Rechtsklick auf die Taskleiste → *Taskleisteneinstellungen*.

**Die wichtigsten Funktionen:**
- Startmenü mit Suche, angehefteten Apps und Liste aller Apps
- Angeheftete Symbole per Ziehen sortieren; Klick auf die aktive App minimiert, nochmal klicken holt das Fenster zurück
- Fenstervorschau beim Darüberfahren
- Schnelleinstellungen für WLAN, Bluetooth und Lautstärke mit echtem Status
- Pfeil im Infobereich: Menüs von Menüleisten-Apps direkt über der Taskleiste
- Grüne Taste maximiert statt Vollbild (mit ⌥ normales Vollbild), Minimieren ohne Animation
- Dock komplett ausblenden, Menüleiste automatisch ausblenden, auf Wunsch nur mit gedrückter ⌥ einblenden
- Taskleiste automatisch ausblenden, Such- und Mission-Control-Taste ein- und ausblendbar
- Suche wie bei Windows 11 (Symbol, Symbol + „Suchen“ oder breites Suchfeld, hell oder dunkel), Taskleiste hell/dunkel unabhängig von macOS
- Roter Knopf beendet das Programm wie ⌘Q
- Eigene Designs speichern, Alt + Tab, sechs Sprachen passend zu macOS

Voraussetzungen, Berechtigungen und Einschränkungen stehen oben im englischen Teil.
