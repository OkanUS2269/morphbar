# Taskleiste

A Windows 11–style taskbar for macOS — with a touch of Apple.
*Deutsche Version weiter unten.*

Taskleiste replaces the macOS Dock with a centered taskbar at the bottom of the screen: Start menu, pinned and running apps, window previews, a system tray with quick settings, and Windows-like window management (maximize, minimize to taskbar). It is a native Swift/SwiftUI app with no dependencies.

## Features

**Taskbar**
- Centered (or left-aligned) icons, adjustable size (small → extra large)
- Pinned apps + running apps, with Windows-style indicators (short pill = running, long accent pill = active)
- Drag pinned icons to reorder them
- Click an app to switch to it; click the active app to minimize its window, click again to restore it
- Hover an icon for live **window previews**: click a thumbnail to focus that window, ✕ to close it
- Right-click menus for apps (pin/unpin, show in Finder, hide, quit) and for the taskbar itself
- Translucent background that follows light/dark mode; optional "Mica" mode using your blurred wallpaper
- "Show desktop" strip at the far right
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

**macOS integration**
- Optionally hide the Dock completely and auto-hide the menu bar (both restored when you quit)
- **Menu bar delay:** when the menu bar is auto-hidden, brushing the top edge no longer reveals it; push against the edge for 0.3–10 s to open it, or hold ⌥ (Option) while moving up to open it instantly
- Launch at login

## Requirements

- macOS 14 Sonoma or later (tested on macOS 15 Sequoia, Intel)
- Xcode Command Line Tools (`xcode-select --install`) to build

## Build & run

```bash
./build.sh
open build/Taskleiste.app
```

Copy `build/Taskleiste.app` to `/Applications` to keep it. Right-click the taskbar → *Taskbar settings* for all options; *Quit taskbar* is in the same menu.

## Permissions

macOS will ask for these the first time a feature needs them:

| Permission | Used for |
|---|---|
| Accessibility | keeping windows above the taskbar, green-button maximize, instant minimize, menu-bar app menus, window previews |
| Screen Recording | thumbnails in window previews |
| Bluetooth | listing and connecting Bluetooth devices in quick settings |
| Location Services | macOS only reveals the Wi-Fi network name to apps with location access; the location itself is never used |
| Automation (System Events) | restart / shut down / log out, auto-hiding the menu bar |

## How it works (and limitations)

macOS has no API for third-party taskbars, so some features use workarounds:

- **Hiding the Dock:** the Dock is set to auto-hide with a 1000-second delay, so it practically never appears. The original settings are restored when you quit.
- **Instant minimize:** a real macOS minimize always plays the Dock animation. Instead, the window is moved into the bottom-right corner, leaving only 1 px on screen (macOS doesn't allow fully off-screen windows; the same trick is used by window managers like AeroSpace). Other apps still consider the window open, and Mission Control may show it. If the taskbar ever crashes, the next launch moves stranded windows back on screen.
- **Windows above the taskbar:** macOS reserves no space for third-party bars, so windows are resized after they're maximized.
- A few undocumented system functions are used: changing the cursor from a background app, freezing screen updates during a maximize so it happens in one step, and Bluetooth power on/off (the same function the `blueutil` tool uses).
- Menu-bar apps that show a popover window instead of a menu can't be moved down to the taskbar; their original menu opens at the top.
- **Menu bar delay:** macOS reveals the hidden menu bar when the cursor is within the top ~3 px, with no setting for a delay. The taskbar holds the cursor 5 px below the edge until you've pushed against it for the chosen time.
- Only the main display gets a taskbar.

## Project structure

| File | Contents |
|---|---|
| `Sources/main.swift` | App start, taskbar window, settings window |
| `Sources/TaskbarView.swift` | Taskbar UI, icons, drag to reorder, clock and tray |
| `Sources/StartMenu.swift` | Start menu |
| `Sources/Model.swift` | App catalog, pinned/running apps, settings, Dock and menu-bar control |
| `Sources/QuickSettings.swift` | Wi-Fi / Bluetooth / volume quick settings |
| `Sources/TrayExtras.swift` | Hidden icons: mirrors menu-bar app menus |
| `Sources/WindowPreview.swift` | Hover window previews |
| `Sources/WindowGuard.swift` | Keeps windows above the taskbar |
| `Sources/Maximize.swift` | Green-button maximize, ⌘M / yellow-button interception |
| `Sources/Minimize.swift` | Instant minimize and restore |
| `Sources/Mica.swift` | Optional wallpaper-based background |
| `tools/make_icon.swift` | Generates the app icon |

## License

MIT – see [LICENSE](LICENSE).

---

## Deutsch

**Taskleiste** ist eine Taskleiste im Stil von Windows 11 für macOS, mit Apple-Touch. Sie ersetzt das Dock durch eine zentrierte Leiste am unteren Bildschirmrand: Startmenü, angeheftete und laufende Apps, Fenstervorschau, Infobereich mit Schnelleinstellungen und Fensterverwaltung wie unter Windows.

**Bauen und starten:**

```bash
./build.sh
open build/Taskleiste.app
```

Zum dauerhaften Behalten `build/Taskleiste.app` in den Programme-Ordner kopieren. Alle Optionen findest du per Rechtsklick auf die Taskleiste → *Taskleisteneinstellungen*.

**Die wichtigsten Funktionen:**
- Startmenü mit Suche, angehefteten Apps und Liste aller Apps
- Angeheftete Symbole per Ziehen sortieren; Klick auf die aktive App minimiert, nochmal klicken holt das Fenster zurück
- Fenstervorschau beim Darüberfahren
- Schnelleinstellungen für WLAN, Bluetooth und Lautstärke mit echtem Status
- Pfeil im Infobereich: Menüs von Menüleisten-Apps direkt über der Taskleiste
- Grüne Taste maximiert statt Vollbild (mit ⌥ normales Vollbild), Minimieren ohne Animation
- Dock komplett ausblenden, Menüleiste automatisch ausblenden, mit Verzögerung gegen versehentliches Einblenden (mit gedrückter ⌥ kommt sie sofort)
- Taskleiste automatisch ausblenden, Such- und Mission-Control-Taste ein- und ausblendbar
- Suche wie bei Windows 11 (Symbol, Symbol + „Suchen“ oder breites Suchfeld, hell oder dunkel), Taskleiste hell/dunkel unabhängig von macOS
- Roter Knopf beendet das Programm wie ⌘Q

Voraussetzungen, Berechtigungen und Einschränkungen stehen oben im englischen Teil.
