<p align="center">
  <img src="Resources/logo.png" width="96" alt="Wall-E Logo" />
</p>

# Wall-E (`v1.2.0`)

A native macOS live wallpaper engine built with **Swift** (`AppKit` + `SwiftUI` + `WebKit` + `AVFoundation` + `ScreenSaver`) and **Swift Package Manager** — no Xcode project required.

## Install / Update via DMG (Recommended)
1. Quit any running **Wall-E** from the menu bar (`⌘Q`).
2. Open **[Wall-E-v1.2.0.dmg](Wall-E-v1.2.0.dmg)** (mounts as **`Wall-E v1.2.0`**) and drag **`Wall-E.app`** into **`Applications`** (click **Replace** when updating).
3. Launch **Wall-E** from `/Applications` — check the sidebar version badge (`v1.2.0`, click to view full version, build, architecture & changelog) or the menu bar (`Wall-E v1.2.0 (Build 3)`).
   - *First launch on another Mac (Gatekeeper):*
     ```bash
     xattr -cr /Applications/Wall-E.app && open /Applications/Wall-E.app
     ```

## Features
- **Universal macOS 14+ Native Binary** (`arm64` + `x86_64`) with zero Electron overhead.
- **Triple Renderer Support:**
  - **Video (`AVFoundation`):** Gapless `.mp4` / `.mov` / `.m4v` looping (`AVQueuePlayer` + `AVPlayerLooper`, `.resizeAspectFill`) with volume, mute, `0.5x–2.0x` playback speed, **Random Timestamp Shuffle** (`⇧⌘S`), **Random Start Timestamp**, and `.webm` support.
  - **Interactive Web / Three.js (`WKWebView`):** Custom `wallpaper://local/` scheme with full MIME types, zero CORS issues, HTTP Range streaming, and 60fps cursor tracking (`wallpaper:cursor`, `mousemove`, `pointermove`).
  - **Steam Workshop Wallpaper Engine Scenes:** Native `scene.pkg` (`PKGV`) unpacker, `.tex` decoder (LZ4, RGBA8888, RG88, R8, DXT1/3/5, PNG/JPEG), `.mdl` (`MDLS`/`MDLA`) puppet keyframe animator, and live `project.json` property configurator.
- **Smart Pause & Battery Protection:** Auto-pauses each display independently when covered ≥95% by app windows, on Low Power Mode, display sleep, or screen lock.
- **Multi-Display & Menu Bar Tint Sync:** One desktop window per monitor, hot-plug support, and automatic macOS menu bar tint syncing.
- **Launch at Login, Storage Manager & Lock Screen Plugin:** Built-in **Launch at Login** toggle (`SMAppService` + LaunchAgent fallback), **Open Storage Folder** (`⌘O`), per-card **Browse Local Files**, auto folder sync, Library sorting, and bundled `Wall-E.saver` Screen Saver plugin.
- **Minimalist Frosted-Glass UI:** Native macOS vibrancy sidebar, uniform `16:10` edge-to-edge gallery cards, responsive floating glass control dock, and slide-over configurator.

## Building from Source
- **Build Universal `Wall-E-v1.2.0.dmg`:**
  ```bash
  ./package-dmg.sh
  ```
- **Local Dev Build & Launch:**
  ```bash
  ./build.sh
  ```

## Documentation & Changelog
- Read the full user & technical guide in **[docs/Wall-E_Documentation.pdf](docs/Wall-E_Documentation.pdf)**.
- See full release history in **[CHANGELOG.md](CHANGELOG.md)**.
