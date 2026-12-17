# Tidy

A window overview for macOS where **tiles stay put when you close windows**.

In Mission Control, closing a window makes every other tile jump to a new place, so closing
ten windows means hunting for the next one ten times. Tidy shows every window on every
Space and display in one grid. When you close one, its tile turns into an empty outline and
nothing else moves. You can close a whole row in a few clicks without looking.

Tidy sits next to Mission Control. It does not replace Spaces management (adding,
removing or reordering desktops), because macOS gives other apps no way to do that.

## Use

| Action | How |
|---|---|
| Open or close the overview | `⌃⌥Space` (change it in Settings), or the menu bar icon |
| Switch to a window (and its Space) | Click its tile, or select it and press `Return` |
| Close a window | Hover and click `×`, `⌥`-click the tile, or press `⌫` / `W` |
| Quit the app a window belongs to | Press `Q` on the selected tile, or right-click › Quit |
| More actions | Right-click a tile: Switch to Window, Close Window, Quit App |
| Move the selection | Arrow keys (closed slots are skipped) |
| Leave | `Esc` or click the background |

If an app asks something when you close a window ("Save changes?"), the tile gets an orange
border. Click it to go to that window and answer.

**Windows an app hides from Accessibility.** Some apps don't let other apps reach their
windows' close buttons. Their tiles show a yellow `⌘W` button instead of `×`: Tidy brings
that window forward under the overview, checks it is really the app's front window, and
presses ⌘W for you. If a different window of that app ends up in front, Tidy stops rather
than risk closing the wrong one, and the tile says so. In some apps ⌘W hides the window
instead of closing it (Spotify, for one); Tidy counts that as closed too.

**Quitting** asks the app to quit the same way ⌘Q does, so it still asks about unsaved work.
It never force-quits. Tidy asks you to confirm first (you can turn that off). All of that app's tiles turn into empty slots at once.

## Settings

Open them from the menu bar icon › **Settings…** (or `⌘,` while the menu is open).

| Setting | Default |
|---|---|
| Shortcut that opens the overview (click, then press the new keys) | `⌃⌥Space` |
| Open Tidy when you log in | Off |
| Top of the overview: nothing, window count, or count and shortcuts | Nothing |
| Show windows from all desktops or only the current one | All desktops |
| Show minimised windows | On |
| Ask before quitting an app | On |
| Use ⌘W when an app hides a window's close button | On |

The Settings page also shows whether Tidy has its two permissions, and lists the keyboard
shortcuts you can use in the overview.

## Build

Needs macOS 14 or later and Xcode (or the Swift 6 toolchain).

```sh
swift test                 # layout and tile-state tests
scripts/build-app.sh       # builds build/Tidy.app
open build/Tidy.app
```

On first launch macOS asks for two permissions:

- **Accessibility**, to press a window's close button and bring windows forward.
- **Screen Recording**, to draw thumbnails. Nothing is recorded or sent anywhere.

macOS ties these permissions to the code signature. With the default ad-hoc signature you
have to turn them on again after every rebuild. Sign with your own identity to avoid that:

```sh
SIGN_IDENTITY="Apple Development: Your Name (TEAMID)" scripts/build-app.sh
```

Developer checks:

```sh
swift build
.build/debug/Tidy --snapshot /tmp/overview.png   # renders the overview off screen; closes nothing
.build/debug/Tidy --why-unclosable               # says why each window can or can't be closed

# Drives the real overview against three throwaway windows only (⌘W fallback, Delete, Q):
swiftc scripts/testwindows/TestWindows.swift -o /tmp/TestWindows && /tmp/TestWindows &
.build/debug/Tidy --click-test
```

Tidy logs what it does to `~/Library/Logs/Tidy.log`.

## How it works

| Part | File | Notes |
|---|---|---|
| Grid layout and tile states | `Sources/TidyCore` | Pure Swift, unit-tested. The layout is computed once per opening and never recomputed while open. |
| Window list | `System/WindowCatalog.swift` | ScreenCaptureKit lists windows on all Spaces; a read-only SkyLight call says which Space each is on. |
| Thumbnails | `System/Thumbnails.swift` | ScreenCaptureKit, six at a time, cached between openings. |
| Closing | `System/AXWindows.swift` | Presses the window's own close button through Accessibility. For windows on other Spaces, which the normal Accessibility list leaves out, it uses the remote-token lookup that AltTab uses. |
| Switching | `System/PrivateAPI.swift` | Makes the exact window key, switching Space if needed (technique from yabai). Falls back to plain app activation. |
| Overlay | `Overlay/` | A full-screen non-activating panel with a SwiftUI grid. |

Private macOS calls are looked up at runtime. If Apple removes one, that feature switches off
instead of the app failing to start. No part of Tidy needs System Integrity Protection
turned off.

## Known limits

- For apps that hide their windows from Accessibility, the `⌘W` fallback only works on the
  app's front window. For the others, click to switch to the window and close it there.
- Some apps keep closed windows in memory. Tidy skips them on the Space you are looking
  at, but can't tell them apart on other Spaces, so they can show up there as blank tiles.
- Thumbnails of some windows on other Spaces can come back blank. The tile still works.
- No zoom animation from real window positions yet, and no trackpad gesture trigger.

## Licence

MIT. See [LICENSE](LICENSE).
