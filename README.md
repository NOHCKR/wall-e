<p align="center">
  <img src="Resources/logo.png" width="96" alt="Wall-E Logo" />
</p>

# Wall-E

A native macOS live wallpaper engine built with **Swift** (`AppKit` + `SwiftUI` + `WebKit` + `AVFoundation`) and **Swift Package Manager** — no Xcode project required.

## Features
- **Universal macOS 14+ Native Binary** (`arm64` + `x86_64`) with zero Electron overhead.
- **Triple Renderer Support:**
  - **Video (`AVFoundation`):** Gapless `.mp4` / `.mov` / `.m4v` looping via `AVQueuePlayer` + `AVPlayerLooper` (`.resizeAspectFill`) with volume, mute, `0.5x–2.0x` playback speed, **Random Timestamp Shuffle** (`⇧⌘S`), **Random Start** mode, and `.webm` support.
  - **Interactive Web / Three.js (`WKWebView`):** Custom `wallpaper://local/` `WKURLSchemeHandler` with full MIME types, zero CORS errors, HTTP Range support, and 60fps cursor tracking (`wallpaper:cursor`, `mousemove`, `pointermove`).
  - **Steam Workshop Wallpaper Engine Scenes:** Native `scene.pkg` (`PKGV`) unpacker, `.tex` decoder (LZ4, RGBA8888, RG88, R8, DXT1/3/5, PNG/JPEG), `.mdl` (`MDLS`/`MDLA`) puppet keyframe animator, and live `project.json` property inspector.
- **Smart Pause & Battery Protection:** Automatically pauses each display independently when covered ≥95% by app windows, on Low Power Mode, display sleep, or screen lock.
- **Multi-Display & Menu Bar Sync:** One desktop window per connected monitor, hot-plug support, and automatic macOS menu bar tint syncing.
- **Launch at Login & Storage Manager:** Built-in **Launch at Login** toggle (`SMAppService` + LaunchAgent fallback), one-click **Open Storage Folder** (`⌘O`), automatic Finder folder sync, and in-app Library sorting.
- **Play on Lock Screen (`Wall-E.saver`):** Native macOS Screen Saver / Lock Screen plugin bundled inside `Wall-E.app` — toggle **Play on Lock Screen** to auto-sync your active Video, Three.js, or Workshop Scene directly onto the macOS Lock Screen.
- **Minimalist Frosted-Glass UI:** Native macOS vibrancy sidebar, edge-to-edge gallery cards, floating glass control dock, and slide-over `project.json` configurator.

## Quick Start
- **Install from DMG:** Open `Wall-E-1.0.0.dmg` and drag `Wall-E.app` into `Applications`.
  - First launch on another Mac: `xattr -cr /Applications/Wall-E.app && open /Applications/Wall-E.app`
- **Build & Run from Source:**
  ```bash
  chmod +x build.sh
  ./build.sh
  ```
- **Build Universal DMG Installer:**
  ```bash
  chmod +x package-dmg.sh
  ./package-dmg.sh
  ```

See [Wall-E_Documentation.pdf](Wall-E_Documentation.pdf) for the complete user & technical guide.
