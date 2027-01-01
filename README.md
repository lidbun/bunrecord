<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/bunrecord-light.svg">
  <img src="assets/bunrecord-dark.svg" width="310" alt="bunrecord">
</picture>

<h1><img src="assets/readme/en-headline.svg" alt="A quiet canvas recorder for Photoshop."></h1>

[English](README.md) · [简体中文](README.zh-CN.md)

I draw in Photoshop a lot and wanted a simple way to record how an illustration comes together. I didn't want to record my entire screen, and I didn't want the recorder to interrupt my brushwork. That's why I made bunrecord.

It saves snapshots of your canvas while you work, then turns them into a timelapse. If you're in the middle of drawing, it waits for a quieter moment instead of insisting on a frame.

**1.0** · macOS · [MIT License](LICENSE)

**[Download bunrecord 1.0 for macOS — installation preview (ZIP)](https://raw.githubusercontent.com/lidbun/bunrecord/main/downloads/bunrecord-1.0-macOS-test.zip)**

This first-install package is available for anyone who'd like to try it. The recorder works on my own Mac with Photoshop 2025; the complete installer hasn't been tested on another Mac yet.

<h2><img src="assets/readme/en-features.svg" alt="What it does"></h2>

- Records the canvas itself, not the Photoshop toolbars, desktop, cursor or canvas zoom.
- Takes a frame at a chosen interval when you're not actively drawing.
- Automatically pauses after 10 seconds of inactivity and resumes when you go back to drawing.
- Saves frames as JPEGs and exports an MP4. Your files stay on your Mac.
- English and Simplified Chinese interface.

<h2><img src="assets/readme/en-requirements.svg" alt="Before you install"></h2>

- **macOS only.** The app is written in Swift using AppKit and macOS-specific APIs. Its minimum deployment target is macOS 12.
- I've tested it with Photoshop 2025 (26.5.0) on my own Mac using an existing Bridge installation. Other setups are not yet verified.
- Windows and Linux are **not supported**. If you'd like to run it on another platform, you'll need to port the macOS-specific code and build it yourself against a compatible Photoshop environment. Simply compiling the current source on those systems won't work.

<h2><img src="assets/readme/en-installation.svg" alt="Getting started"></h2>

### Installation preview (download ZIP)

Download the test ZIP above and extract it anywhere you like. Save your work and quit Photoshop and bunrecord completely.

1. Open Terminal and type `bash` followed by a space (don't press Return yet).
2. Drag `Install.command` from the extracted folder in Finder into Terminal. Finder fills in the full path for you.
3. Press Return.

For example, if you extracted the ZIP into Downloads:

```bash
bash ~/Downloads/bunrecord-1.0/Install.command
```

Downloads is only an example; the extracted folder can be anywhere. Keep the files inside that folder together. The app is installed in `~/Applications/bunrecord.app`, regardless of where the ZIP was extracted.

The script builds bunrecord on your Mac and uses Adobe's official UPIA tool to install the included CCX candidate when needed. If Apple's Command Line Tools are missing, run `xcode-select --install` and try again. Adobe may require its own installer or sign-in; don't bypass its checks. The new installer and CCX package have not yet been validated on a clean Mac. See the bilingual README included in the ZIP for the full steps, including the one-time Bridge connection.

### Alternative: build from the repository

If you prefer to build the app and load the Bridge yourself, follow these steps.

1. Download the repository (Code → Download ZIP) or clone it. Open its folder in Terminal. If Apple's Command Line Tools aren't installed, run:

   ```bash
   xcode-select --install
   ```

2. Build the app:

   ```bash
   bash Build.command
   ```

   The script builds and tests the app locally, then creates `dist/bunrecord.app`. It doesn't install or replace any Photoshop plugins.

3. Load `plugin/manifest.json` with Adobe's UXP Developer Tool. If you need to package the plugin, follow Adobe's [CCX packaging guide](https://developer.adobe.com/photoshop/uxp/guides/distribution/packaging-your-plugin/). The first-time Adobe setup may require its own tools or sign-in; bunrecord itself does not send your recordings to Creative Cloud.
4. Open a saved local PSD or PSB in Photoshop. Go to **Plugins → bunrecord Bridge → Connect to bunrecord** and select the following folder (press Command-Shift-G in the folder picker):

   ```text
   ~/Library/Application Support/bunrecord/bridge-v1
   ```

5. Open `dist/bunrecord.app`, choose a recording folder and click **Capture frame** to check that it works.

### Already installed a compatible bunrecord Bridge?

Quit Photoshop and bunrecord completely, then run:

```bash
bash Install.command
```

This is for existing installations only. It checks the Bridge, builds the app and backs up the previous version. Don't load a second developer copy of the Bridge alongside the installed one.

<h2><img src="assets/readme/en-usage.svg" alt="Recording"></h2>

Try it on a spare PSD first. These are the settings I'd start with:

| Setting | Suggested value |
| --- | --- |
| Interval | 30–60 seconds |
| Long edge | 1280 px |
| FPS | 24 |
| Auto-pause after 10s | On |

Choose a separate project folder for each painting. Start recording, switch back to Photoshop and draw as usual. When you're done, pause the recording and export an MP4. The original JPEG frames are kept.

The interval isn't a promise to take a picture at an exact second. bunrecord waits for about two seconds without input and may skip a frame if you start drawing again. I'd rather miss a few frames than interrupt a stroke.

<h2><img src="assets/readme/en-privacy.svg" alt="Performance and privacy"></h2>

The Bridge reads the canvas pixels through Photoshop's Imaging API. It doesn't duplicate, close or save your document, merge any layers, or switch document windows. The separate app handles file writing and JPEG encoding.

Photoshop still has to process the pixel read, so I can't promise that every document will be completely free of lag. Large layered files and different tablet drivers may behave differently.

bunrecord only checks basic system input timing and button state to avoid drawing interruptions. It doesn't log keystrokes, cursor coordinates or brush pressure, and it doesn't make network requests.

If you try this on a different setup, feel free to [open an issue](https://github.com/lidbun/bunrecord/issues) with your macOS and Photoshop versions and what happened. Please don't include private artwork or personal file paths.

<h2><img src="assets/readme/en-license.svg" alt="License"></h2>

Released under the [MIT License](LICENSE). The wordmark uses Space Grotesk Regular ([font license](assets/TYPEFACE-LICENSE.txt)).

[Changelog](CHANGELOG.md) · [Source](source/) · [Bridge](plugin/)

An independent project by [lidbun](https://github.com/lidbun). Not affiliated with Adobe.
