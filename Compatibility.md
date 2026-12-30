# Connecting your P2S, H2D and A1 mini

Start with the printers’ current network and security settings. The Mac can read local status while Bambu Studio is closed. You can check all three connections without starting a print, touching the lights or interrupting a job.

## Pair one printer at a time

1. Connect the Mac to the same trusted local network as the printers. Allow **Local Network** access if macOS asks. On macOS 15 or later you can review this under **System Settings → Privacy & Security → Local Network**.
2. For a P2S or H2D, read the IP address and **Access Code** under **Settings → Network**. For the A1 mini, check its Wi-Fi details for the IP address and use the access code on the printer screen. Leave the network mode unchanged.
3. Click the printer icon in the Mac menu bar. Open **Settings → Printers**, choose **P2S**, **H2D** or **A1 mini**, then select the matching discovery result or enter the local IPv4 address. Check the serial number against the printer if prompted.
4. Enter the access code in the secure field and press **Connect**. The app saves the code in macOS Keychain. Keep it out of chat, source files and screenshots.
5. Compare the card with the printer screen. If it’s printing, watch for an updated layer or percentage and compare the remaining time. If it’s idle, compare the state and temperatures. Repeat for any other printer with its own address and access code. Adding a printer leaves existing pairings in place. Leave any physical controls alone during this check.

## What the printer can report

| Model | Local readings |
| --- | --- |
| [P2S · N7](https://github.com/bambulab/BambuStudio/blob/f37d54a3179954f85202d52178d4ff7497bb61f5/resources/printers/N7.json) | One nozzle, bed and chamber temperature. The chamber has no adjustable heating target. |
| [H2D · O1D](https://github.com/bambulab/BambuStudio/blob/f37d54a3179954f85202d52178d4ff7497bb61f5/resources/printers/O1D.json) | Separate left and right nozzles, bed and heated chamber when reported. |
| [A1 mini · N1](https://github.com/bambulab/BambuStudio/blob/f37d54a3179954f85202d52178d4ff7497bb61f5/resources/printers/N1.json) | One nozzle, bed, single light, external spool or AMS Lite slots. The mini has an open frame. AMS Lite has no temperature or humidity sensor. |

All three profiles come from Bambu Studio. [Bambu Bar’s compatibility notes](https://github.com/clever-mechanisms/bambu-bar/blob/177a8d4c5ddcaa8307326aa5d635c6952b6f9e4f/README.md#compatibility) report hardware testing on these models. This evidence covers upstream support. Your printers’ firmware, accessories and local connections still need the checks above.

Bambu Control compares filenames and job titles in memory to detect when a print changes. It keeps both out of the dashboard, notifications and confirmation dialogs. Finish time depends on the printer’s estimate. AMS humidity, temperature and filament quantity depend on the unit and spool. Grams are approximate when calculated from a reported percentage and full spool weight.

## When a feature is unavailable

- **Missing printer** — Discovery uses local UDP traffic on ports 1990 and 2021. Guest Wi-Fi or network isolation can block it. Try the printer’s current IP address. Monitoring needs local MQTT over TLS on TCP 8883. Keep these ports private.
- **Access denied or certificate mismatch** — Check the address, serial number and access code on that printer. A changed address may now point to a different device. Keep certificate verification enabled.
- **Locked controls** — [Bambu Lab distinguishes status and LED control from protected operations](https://blog.bambulab.com/firmware-update-introducing-new-authorization-control-system-2/). [Bambu Bar reports](https://github.com/clever-mechanisms/bambu-bar/blob/177a8d4c5ddcaa8307326aa5d635c6952b6f9e4f/README.md#controlling-prints) that direct pause, resume, stop and speed commands require LAN Only with Developer Mode. LAN discovery alone cannot establish permission. [Developer Mode changes network protections](https://blog.bambulab.com/updates-and-third-party-integration-with-bambu-connect/). The app hides print controls whenever permission is missing or locked. Leave security settings in place and use the printer screen or Bambu Studio in that case. The Light button remains available when the printer reports its state.
- **A1 mini authorization** — Some [A1 mini reports](https://github.com/clever-mechanisms/bambu-bar/blob/177a8d4c5ddcaa8307326aa5d635c6952b6f9e4f/shared/ModelReports/N1.json) omit the usual `fun` field. The app checks [the alternate `flag3` policy](https://github.com/greghesp/ha-bambulab/blob/f68d1d3a58fb8f871b51065f0c412b3b0df71194/tests/pybambu/test_print_fun.py#L14-L48) only for the mini. Print controls stay hidden when the policy is missing, ambiguous or locked, or when discovery reports cloud mode.
- **Laser or cutting work** — This app is for 3D printing. Follow the H2D’s on-device instructions for other tasks. [Bambu Studio also restricts remote resume](https://github.com/bambulab/BambuStudio/blob/f37d54a3179954f85202d52178d4ff7497bb61f5/src/slic3r/GUI/DeviceManager.cpp#L1692-L1699) for safety.
