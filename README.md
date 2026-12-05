<p align="center">
  <img src="Assets/icon-256.png" width="128" alt="Paneless icon">
</p>

<h1 align="center">Paneless</h1>

<p align="center"><b>Windows-like Window Snapping &amp; Alt-Tab Features for Mac</b></p>

<p align="center">
  <img alt="Status: alpha" src="https://img.shields.io/badge/status-alpha-orange">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-blue">
  <img alt="Apple Silicon & Intel" src="https://img.shields.io/badge/Apple%20Silicon%20%26%20Intel-universal-lightgrey">
  <img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-green">
</p>

> **Alpha:** Paneless is in early testing. Expect rough edges, and please [report anything odd](https://github.com/0xUP3K0/paneless/issues/new/choose).

Paneless brings the window-management habits you know from Windows to macOS: snap windows to halves, thirds and quarters, cycle through windows with live previews on Alt-Tab, fill the other half with Snap Assist and clear the desktop with one shortcut. It is a small native app with no network access, no telemetry and no account.

<!-- Add screenshots/GIFs to docs/ and reference them here, e.g.:
<p align="center"><img src="docs/snap.gif" width="720"></p> -->

## Features

**Window snapping**
- Drag a window to a **screen edge or corner** to snap it, with a frosted blue preview of where it lands:
  - left/right edge → half
  - corners → quarter
  - top edge → maximize (or thirds, configurable)
  - bottom edge → thirds
- **Keyboard shortcuts** for halves, quarters, thirds, two-thirds, maximize, center, restore and moving windows between displays. Every shortcut can be changed.
- **Repeat presses like on Windows:**
  - ⌃⌥↑ twice → maximize
  - ⌃⌥↓ on a maximized window → restore
  - ⌃⌥← / → repeatedly → ½ → ⅓ → ⅔
- **Snap Assist:** after snapping to a half or third, the remaining space shows your other windows. Pick one to fill it.
- **Double-click a title bar** to maximize, and double-click again to make the window smaller (previous size or 50–80 %).
- **Maximize really fills the screen** (optionally including the Dock area) on every display and resolution.

**Alt-Tab**
- **⌥ Tab** (or ⌘ Tab / ⌃ Tab) shows **live previews of every window**, not just apps.
- **Navigation:** Tab / ⇧ Tab or the arrow keys to move, release to switch, Esc to cancel. You can also click a preview.
- **Quick tap:** a quick ⌥ Tab jumps straight back to the previous window without showing the switcher.
- **Minimized windows** can be included.

**Show Desktop (like Win + D)**
- ⌃⌥⌘D **minimizes** all windows. Press it again to bring them back in their original order.

**And also:**
- light/dark/system appearance
- launch at login
- runs quietly in the background: the Dock icon is only shown while the settings window is open
- optional menu bar icon
- multi-monitor support

## Requirements

- macOS 14 Sonoma or later
- Apple Silicon or Intel Mac

## Installation

### Option A: Download (recommended for testers)

1. Download the latest `Paneless-x.y.z.zip` from [**Releases**](https://github.com/0xUP3K0/paneless/releases).
2. Unzip it and move **Paneless.app** to your **Applications** folder.
3. Open it. The app isn't notarized by Apple yet, so macOS will block it the first time:
   - **macOS 15 Sequoia and later:** click **Done**, then go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to "Paneless". Confirm with your password.
   - **macOS 14 Sonoma:** right-click the app → **Open** → **Open**.

   Alternatively, in Terminal:
   ```bash
   xattr -dr com.apple.quarantine "/Applications/Paneless.app"
   ```
4. Grant the permissions (see below).

### Option B: Build from source

1. Install the Xcode Command Line Tools (one-time):
   ```bash
   xcode-select --install
   ```
2. Clone the repository:
   ```bash
   git clone https://github.com/0xUP3K0/paneless.git
   cd paneless
   ```
3. Double-click **`build.command`** in Finder (or run `./build.command`).

The script compiles the app, installs it to `~/Applications` and launches it. No password is needed.

<details>
<summary>What does the build script do with signing?</summary>

macOS ties permissions such as Accessibility to an app's code signature. To keep permissions across rebuilds, the first build creates a self-made signing certificate in a small separate keychain (`~/Library/Keychains/paneless-signing.keychain-db`). That keychain has its own password, so your login keychain is never touched and nothing prompts you. It contains only that certificate and is used for nothing else. To remove it: `security delete-keychain ~/Library/Keychains/paneless-signing.keychain-db`.
</details>

## Permissions

| Permission | Needed for | Required? |
|---|---|---|
| **Accessibility** | Moving and resizing windows, the shortcuts, Alt-Tab and title-bar double-click | Yes |
| **Screen Recording** | Live window previews in Alt-Tab and Snap Assist (otherwise app icons are shown) | Optional |

Grant both in **System Settings → Privacy & Security**. After granting Screen Recording, use **General → Relaunch** in the app.

- **Screen Recording reminders:** macOS 15 asks again from time to time whether apps may keep recording the screen. That is a macOS feature.
- **Nothing leaves your Mac:** previews stay in memory only. Nothing is saved to disk or sent anywhere, because the app has no network access.

### Recommended: turn off macOS's own tiling

Since macOS 15, macOS has its own edge tiling. It reacts to the same screen edges, draws a grey preview and adds margins around windows. Paneless offers to turn it off on first launch. You can also do it in **System Settings → Desktop & Dock**: switch off *"Drag windows to screen edges to tile"* and *"Drag windows to menu bar to fill screen"*.

## Default shortcuts

| Action | Shortcut | Action | Shortcut |
|---|---|---|---|
| Left / Right Half | ⌃⌥ ← / → | Left / Center / Right Third | ⌃⌥ D / F / G |
| Top / Bottom Half | ⌃⌥ ↑ / ↓ | Left / Right Two Thirds | ⌃⌥ E / T |
| Top Left / Top Right | ⌃⌥ U / I | Maximize | ⌃⌥ ↩ (or ⌃⌥ ↑ ↑) |
| Bottom Left / Bottom Right | ⌃⌥ J / K | Center | ⌃⌥ C |
| Next / Previous Display | ⌃⌥⌘ → / ← | Restore | ⌃⌥ ⌫ |
| Show Desktop | ⌃⌥⌘ D | Alt-Tab | ⌥ Tab |

All of them can be changed in **Settings → Snapping**.

## Troubleshooting

- **Permission is ticked but nothing happens:** open **General → Reset Permissions…** and grant them again. This removes stale entries left over from an older version.
- **Alt-Tab previews show only app icons:** grant Screen Recording, then **General → Relaunch**.
- **Shortcuts don't react in some places:** while a password field has focus, macOS blocks all global shortcuts (Secure Input). This is expected.
- **A window doesn't fill the area exactly:** some apps (e.g. Terminal) only resize in steps. Each maximize is logged to `~/Library/Logs/Paneless.log`, so please attach that file to your bug report.

## Uninstall

1. Quit Paneless (⌘Q) and delete **Paneless.app**.
2. Optionally remove permissions and settings:
   ```bash
   tccutil reset All io.github.up3k0.paneless
   defaults delete io.github.up3k0.paneless
   ```

## Alpha testing: how to help

Use it like you normally would. When something feels off, [open an issue](https://github.com/0xUP3K0/paneless/issues/new/choose) and include:
- what you did, what you expected and what happened
- your macOS version and Mac model (Apple Silicon or Intel), and your display setup
- the app involved (e.g. "Chrome window doesn't maximize")
- `~/Library/Logs/Paneless.log` if it's about sizing

## For maintainers: making a release

```bash
./release.command
```

This builds a universal app (Apple Silicon + Intel), signs it with your local certificate and writes `dist/Paneless-<version>.zip` plus a SHA-256 checksum. Then create a GitHub Release with the tag `v<version>` and attach the zip. Bump `CFBundleShortVersionString` in `Info.plist` for each release. Testers keep their permissions across updates as long as releases are signed with the same certificate.

## Project layout

```
Sources/          Swift sources (AppKit + SwiftUI, no dependencies)
AppIcon.iconset/  App icon
Assets/           Icon artwork for the README
Info.plist        App metadata and version
build.command     Build, sign and install from source
release.command   Universal release zip for GitHub Releases
```

## License

[MIT](LICENSE) © 2026 [0xUP3K0](https://github.com/0xUP3K0)

*Paneless is an independent project and not affiliated with Apple or Microsoft. Windows is a trademark of Microsoft Corporation; macOS is a trademark of Apple Inc.*
