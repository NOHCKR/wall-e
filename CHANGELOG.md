# Changelog

All notable changes to **Wall-E** are documented in this file.

## [1.2.0] — 2026-12-23
### Added
- **In-App Version Details & Changelog Popover:** Click the `v1.2.0` badge in the Library sidebar to inspect exact Version, Build number, Architecture (`Apple Silicon` / `Intel`), Bundle ID, and full release notes directly inside Wall-E (version + build also shown in the Menu Bar).
- **Play on Lock Screen (`Wall-E.saver`):** Native Universal (`arm64` + `x86_64`) macOS Screen Saver / Lock Screen plugin bundled inside `Wall-E.app` with automatic wallpaper & `project.json` syncing.
- **Video Random Timestamp Shuffle & Random Start:** One-click shuffle button in the floating dock (`⇧⌘S`) and **Random Start Timestamp** toggle so video wallpapers can start at random moments (`5%–88%` duration) instead of `0:00`.
- **Per-Wallpaper Local File Browser:** Hover any card (`folder` icon), right-click → **Browse Local Files…**, or click **Browse Files** in the Configure inspector to open its local folder in Finder.
- **Launch at Login:** Toggle in both the Menu Bar and Library sidebar using native `SMAppService.mainApp` with automatic user LaunchAgent fallback.

### Fixed
- **Uniform 16:10 Card Grid Layout:** Locked all wallpaper cards to an exact `16:10` container using a `GeometryReader` overlay so `16:9` videos and `1:1` Steam Workshop previews never overlap grid columns or distort row heights.
- **Responsive Header, Sidebar & Dock:** Added clipped gallery scrolling, a scrollable sidebar middle section, and `ViewThatFits` adaptive top bar and floating control dock to eliminate UI overlap at any window size.

### Changed
- **Clean Repository & Versioned DMG Installer:** Standardized installer output to a single Universal `Wall-E-v1.2.0.dmg` (mounted volume named `Wall-E v1.2.0`, staged inside `.build/dmg-staging/` with no stray root `Wall-E.app`), and moved documentation cleanly into `docs/Wall-E_Documentation.pdf`.

---

## [1.1.0] — 2026-12-22
### Added
- **Storage Folder Manager:** Human-readable wallpaper folders in `~/Library/Application Support/Wall-E/Wallpapers/`, **Open Storage Folder** (`⌘O`), and automatic **Sync Storage Folder** for files added or removed in Finder.
- **In-App Library Sorting:** Sort wallpapers by **Newest First**, **Oldest First**, **Name (A–Z / Z–A)**, or **Type** (`Scene` / `Video` / `Web`), persisted across launches.
- **Custom Rocket-Orbit App Logo:** Bundled 1024px squircle `AppIcon.icns`, sidebar `logo.png`, and updated PDF documentation cover.

---

## [1.0.0] — 2026-12-22
### Added
- **Core Desktop Window Engine:** Borderless, click-through `NSWindow` per display pinned to `kCGDesktopWindowLevel`, hot-plug multi-display support, and automatic macOS Menu Bar tint syncing (`DesktopBackdropSync`).
- **Triple Renderer Support:**
  - Hardware-accelerated `.mp4` / `.mov` / `.m4v` looping (`AVQueuePlayer` + `AVPlayerLooper`) + `.webm` support with mute, volume, and `0.5x–2.0x` playback speed.
  - Interactive `WKWebView` / Three.js renderer with custom `wallpaper://local/` `WKURLSchemeHandler`, zero-CORS MIME handling, HTTP Range streaming, and 60fps cursor tracking.
  - Native Steam Workshop **Wallpaper Engine** `scene.pkg` (`PKGV`) unpacker, `.tex` decoder (LZ4, RGBA8888, RG88, R8, DXT1/3/5, PNG/JPEG), `.mdl` (`MDLS`/`MDLA`) puppet keyframe animator, batch `431960` import, and live `project.json` property inspector.
- **Smart Pause & Battery Protection:** Per-display ≥95% window occlusion detection (1s timer, exact sweep-line union), Low Power Mode, display sleep/wake, and screen lock/unlock pause.
- **Minimalist Frosted-Glass UI & Bundled 3D Scene:** Wallper-inspired macOS vibrancy UI, `MenuBarExtra` controller, and bundled interactive Three.js *Cosmic Nebula* scene.
