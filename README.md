<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/bunrecord-light.svg">
  <img src="assets/bunrecord-dark.svg" width="390" alt="bunrecord">
</picture>

A quiet canvas recorder for Photoshop. **by lidbun**

[English](README.md) · [简体中文](README.zh-CN.md)

bunrecord is a lightweight macOS utility for making drawing timelapses from your Photoshop canvas. It prioritizes a smooth creative workflow over capturing at an exact timestamp.

## Features

- Quiet interval capture: automatic capture waits for a pause in drawing rather than forcing a snapshot mid-stroke.
- Canvas pixels only, not the desktop, toolbars, zoom level or cursor.
- Optional ten-second inactivity pause with automatic resumption.
- Local JPEG frames and MP4 export; no cloud storage or recording-time network service.
- Dark frosted macOS interface, English and Simplified Chinese.

## Status and compatibility

**0.6.0 beta • source release.** Tested by the author on Photoshop 2025 (26.5.0) with the existing Bridge. Other Macs, clean installations and other versions of Photoshop are not yet verified. macOS 12 or later is the app's minimum deployment target, not a guarantee of compatibility.

This is a two-part project: a native Swift app and a Photoshop UXP Bridge. An existing 0.4/0.5 installation can use the supplied upgrade script. A fresh installation requires building the app and loading or packaging the Bridge with Adobe's official UXP development tools. A verified one-click public installer is not yet available.

### Build the app from source (fresh installation)

1. Install Apple's command-line developer tools if needed: `xcode-select --install`.
2. From this project directory run `bash Build.command`. It compiles and runs local self-tests, then creates `dist/bunrecord.app` and the dedicated local Bridge directory. It does not install Photoshop plugins or overwrite an installed app.
3. In Adobe UXP Developer Tool, load the existing plugin in `plugin/` using its `manifest.json`, with a supported Photoshop host. For a distributable CCX, follow Adobe's official [plugin packaging guide](https://developer.adobe.com/photoshop/uxp/guides/distribution/packaging-your-plugin/). Do not bypass Adobe installation or licensing checks. Developer tooling and first-time installation can require Adobe software/sign-in; local recording itself does not use Creative Cloud.
4. In Photoshop, open a saved local PSD/PSB. Choose Plugins → bunrecord Bridge → Connect to bunrecord and select `~/Library/Application Support/bunrecord/bridge-v1`.
5. Open the built `dist/bunrecord.app`, select a new project folder, and test **Capture frame**. Confirm a frame is saved and no window or document changes. Then start interval recording.

These fresh-install instructions are a developer workflow, not yet a certified end-user installer. If you have a previously installed Bridge, don't install both the development copy and the external copy simultaneously.

### Upgrade from existing 0.4 / 0.5

Fully quit Photoshop and bunrecord, then run `bash Install.command` from this directory. It checks known Bridge versions, compiles and self-tests on the Mac, backs up the old app and Bridge, and preserves existing authorization. This script is only for known prior local installations, not a fresh install.

## Usage

Test with a disposable PSD first. Start with Interval 30–60 seconds, Long edge 1280 px, FPS 24, and Auto-pause after 10s enabled. Capture may be deferred or skipped while drawing; frame count can therefore be lower than fixed-timestamp recording.

## Performance and privacy

Direct pixel extraction uses Photoshop's local Imaging API, which can require a brief modal scope. The app waits for approximately two seconds of input quiet, limits outstanding requests and performs JPEG encoding in its own background worker. It does not create temporary PSDs, change layers or switch document windows. This cannot guarantee zero lag, especially with large layered documents or unverified tablet drivers.

The app checks aggregate OS input timing/button state only. It does not record keystroke content or pointer coordinates. Project frames remain in the chosen folder; the bridge exchanges temporary pixel data in its dedicated local directory. It does not send network requests.

## Project structure

- `source/` — Swift/AppKit app.
- `plugin/` — UXP Bridge, manifest and pixel capture implementation.
- `tests/` — bridge simulation tests (run `node tests/bridge.test.js`).
- `assets/` — official black and white wordmarks.
- `Build.command` — developer source build.
- `Install.command` — upgrade only for an existing known Bridge.

The bridge keeps its legacy plugin ID/version to preserve the existing local authorization; this repository version describes the app release, not an Adobe Marketplace listing.

Not affiliated with or endorsed by Adobe. Photoshop is a trademark of Adobe.

## License

Released under the [MIT License](LICENSE). The wordmark uses Space Grotesk Regular; the typeface license is documented in [assets/TYPEFACE-LICENSE.txt](assets/TYPEFACE-LICENSE.txt).
