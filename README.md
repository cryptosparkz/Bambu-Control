<p align="center"><img src="artwork/AppIcon.svg" alt="" width="104"></p>

# Bambu Control

Monitor a Bambu Lab **P2S**, **H2D** or **A1 mini** from the macOS menu bar. See the percentage and estimated finish time for each active print, then click the printer icon for temperatures, layer counts, filament and controls. Bambu Studio can stay closed.

**[Download Bambu Control 1.8.1](https://raw.githubusercontent.com/cryptosparkz/Bambu-Control/refs/heads/release-assets/Bambu-Control-1.8.1.zip)** · [Releases](https://github.com/cryptosparkz/Bambu-Control/releases) · [Source ZIP](https://github.com/cryptosparkz/Bambu-Control/archive/refs/heads/main.zip) · [Pairing and firmware guide](Compatibility.md)

## Install

You need macOS 14 Sonoma or later on Apple silicon or Intel, plus Apple Command Line Tools with Swift 6 or Xcode 16 or later. The app builds locally on your Mac. There is no prebuilt, Apple-notarized app in the ZIP.

1. Download and unzip the project. Keep the extracted folder together.
2. Open **Install Bambu Control.command** inside that folder. Terminal shows the build progress. If macOS offers to install Command Line Tools, let it finish and then open the installer again.
3. Allow Local Network access when prompted. Look for the printer icon near the clock.
4. Open **Settings → Printers**. Choose a printer model, select the discovered device or enter its local IPv4 address, and enter the access code displayed by that printer. Click **Connect**.

The installer checks the app offline before opening it. It installs one copy at `~/Applications/Bambu Control/Bambu Control.app`. If you prefer building from a reviewed checkout, run `/bin/bash "Install Bambu Control.command"` in the project directory. You can also [build without installing](#build-and-test).

## What you can do

| Printer | Readings and lighting |
| --- | --- |
| P2S | Nozzle, bed and chamber temperatures, plus a single chamber light |
| H2D | Separate left and right nozzle readings, bed and chamber temperatures, and one button for both chamber lights |
| A1 mini | Nozzle and bed temperatures, single light, external spool or AMS Lite slots |

You can pair one printer of each model. Features depend on your printer’s firmware, installed accessories and what the printer reports over your local network.

- **Choose your view.** Click the menu bar icon, open **Printers** and tick the cards you want. Use **Show All Printers** to restore them. In **Settings → Menu Bar**, choose separately which printers contribute to the text and progress icon. Each Mac saves its own choices. Hidden printers stay connected.
- **Check a print.** The menu can show, for example, `P2S 64% → 3:45 PM`. The dropdown adds the current stage, layers, time remaining and temperatures. A paused job has no finish estimate. Expand the filament row to see active slots, materials, colours and available quantities. AMS Lite has no humidity or temperature sensor.
- **Control one printer.** Use **Light** on its card. On supported jobs, use pause, resume or stop, or right-click the progress bar to change speed. Stopping requires confirmation. The app hides protected controls if authorization is unknown or locked. Keep your printer’s safeguards enabled. For unavailable actions, use the printer screen or Bambu Studio.
- **Get notifications.** Pick the events you want in **Settings → Notifications**, including pause, failure, completion and ten minutes remaining. Monitoring runs while the Mac is awake. Enable launch at login under **Settings → Menu Bar**.

For first-time setup, compare a card with the printer display before using any control. There is no need to start a test print. See [Compatibility.md](Compatibility.md) for connection troubleshooting and model limitations.

## Privacy and updates

Discovery uses local UDP. Each printer connection uses MQTT over TLS, checks a bundled Bambu certificate authority and verifies the printer’s serial number. The Mac stores access codes in the login Keychain and connection details in local preferences. Job names are used in memory to detect a new print and are omitted from the dashboard and notifications.

Bambu Control checks saved codes silently at launch and reuses each connection’s code after sleep. If a printer shows **Needs access**, unlock your Mac and click the printer’s refresh button. If it still needs access, open **Settings → Printers**, select that printer, leave the code blank and click **Connect**. macOS may request permission for this build. If you trust this copy, **Always Allow** remembers access to that printer’s saved code. If you see **Needs code**, enter the access code shown on the printer.

**Check for Updates** requests the signed manifest from the public GitHub `release-assets` branch only when you click it. If an update is available, **Install & Restart** downloads the public source ZIP, verifies its signature metadata, size and SHA-256 digest, then builds and checks it locally. The app does not send printer information or access codes to GitHub. Updates affect the Mac app only. A short monitoring gap occurs during restart.

To disconnect permanently, choose the model in **Settings → Printers** and click **Forget Printer**. To uninstall, forget each printer, turn off launch at login, quit the app and move its installation folder to the Trash.

## Build and test

From the project directory on a Mac, run the following command to build a standalone app ZIP under `build/` without starting a monitoring session.

```sh
/bin/bash scripts/build-mac.sh --build
```

The build runs offline tests when a full Xcode installation is available. It also renders the dashboard, settings and model fixtures offscreen and verifies the local signature. Run `swift test -c release` for just the unit tests. Linux with Swift 6 supports the portable parser, networking format, safety and presentation tests. Native UI and video checks need macOS.

No test needs a live printer. Please use synthetic examples for bug reports. Remove serial numbers, local addresses, access codes, Wi-Fi names, job names and QR codes from screenshots and logs.

## Credits and license

This independent project adapts [Bambu Bar](https://github.com/clever-mechanisms/bambu-bar/tree/177a8d4c5ddcaa8307326aa5d635c6952b6f9e4f) under its [MIT license](LICENSE). The network clients, report handling, menu icon, model information, test fixtures and catalogs draw on that project. See [third-party notices](Resources/Notices.txt) and the [ha-bambulab license](Resources/ha-bambulab-LICENSE.txt) for credits and data sources. The app bundles these notices.

Bambu Lab and its product names are trademarks of their respective owners. Bambu Control is independent of Bambu Lab.
