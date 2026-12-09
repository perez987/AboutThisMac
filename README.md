# About This Mac

**English** | [Русский](README.ru.md)

**Your Mac. At a glance**

A native macOS utility styled after the classic "About This Mac" window, expanded with real-time hardware sensors, power consumption metrics, custom fan curve controls, and detailed audio/display management.

## Preface

The user *iTGower* has worked on an alternative version of [About This Hack](https://github.com/perez987/About-This-Hack), called AboutThisMac.

Although it is based on my project, it has managed to distinguish itself enough that I consider it a very good version of my app; in fact, we have even collaborated on some of the contributions. It is aesthetically very well-executed and includes new features—some of which I have ported over to About This Hack, as I found them to be significant improvements.

The main difference compared to the original repo is that, in mine, the app is notarized by Apple—unlike the original, which is not, leading to warnings from Gatekeeper.

## Screenshots

| System Overview |
| :---: |
| ![Overview](Images/Overview.png) | 

| Displays |  |
| :---: | :---: |
| ![Overview](Images/Displays1.png) | ![Displays](Images/Displays2.png) |

| Disks |  |
| :---: | :---: |
| ![Storage](Images/Disk1.png) | ![Audio](Images/Disk2.png) |

| Audio |
| :---: |
| ![Overview](Images/Audio.png) | 

| Sensors & Power |
| :---: |
| ![Sensors](Images/Sensors.png) |

| Network |
| :---: |
| ![Network](Images/Network.png) |

| Bluetooth Devices |
| :---: |
| ![Bluetooth](Images/Bluetooth.png) |

| Popover |
| :---: |
| ![Bluetooth](Images/Popover.png) |

| Support |
| :---: |
| ![Support](Images/Support.png) |

| Language Switcher |
| :---: |
| ![Support](Images/Languages.png) |

## Features

* **Comprehensive System Overview:** Displays macOS version & build, exact Mac model identifier, CPU cores, RAM type, GPU (Metal version), display resolution, startup disk, bootloader (Apple iBoot), and toggleable serial number visibility.
* **Real-Time Sensors & Power Monitoring:** Live temperature tracking for CPU, GPU, Apple SSD, RAM, Wi-Fi module, and airflow, alongside real-time CPU/GPU/Total wattage metrics and temperature history graphs.
* **Advanced Cooling Control (`FanHelper`):** View live fan RPM and switch between **Auto**, **Manual**, or a customizable **4-point temperature/speed curve**.
* **Audio Device Manager:** Switch input/output devices (Bluetooth, DisplayPort, HDMI, USB, built-in speakers), adjust volume, and inspect device connection details.
* **Bluetooth Manager:** Inspect local Bluetooth controller status & MAC address, paired devices, connection states, battery levels, and signal strength (RSSI).
* **Displays, Storage, Network & Support:** Dedicated tabs for quick hardware diagnostics.
* **Built-in Multi-Language Support:** Instant in-app language switching (English, Français, Deutsch, Italiano, Русский, Español).

## System Requirements

* **OS:** macOS 15.0 (Sequoia) or later
* **Architecture:** Apple Silicon or Intel processors

## Installation

1. Go to the Releases page and download the `.dmg` installer: compatible with all Macs
2. Open the downloaded `.dmg` file and drag **About This Mac** into your **Applications** folder.

The app and the `.dmg` are signed with a Developer ID certificate and notarized by Apple, so the app opens with no Gatekeeper warnings.

<p align="center">
  <img src="Images/DMG-finder.png" alt="DMG installer" width="600">
</p>

## Building from Source

You can build the `.dmg` installers locally using the included `build.sh` script.

### Prerequisites

* Xcode (with macOS 15 SDK)
* Python 3 and `dmgbuild`:
   * Python installed via Homebrew:
   ```bash
	brew install pipx
	pipx ensurepath
    pipx install dmgbuild
  ```
   * Python standalone installation:
  ```bash
  pip3 install dmgbuild
  ```

### Signing and Notarization (one-time setup)

`build.sh` signs the app and the `.dmg` with a **Developer ID Application** certificate, submits the `.dmg` to Apple for notarization and staples the ticket. Before running it for the first time:

1. Install the team's **Developer ID Application** certificate in your login keychain (Xcode → Settings → Accounts → Manage Certificates) and check that it is available:
   ```bash
   security find-identity -v -p codesigning
   ```
2. Create the `AC_PASSWORD` notarization profile in your keychain. It needs an app-specific password, generated at [account.apple.com](https://account.apple.com) (Sign-In and Security → App-Specific Passwords):
   ```bash
   xcrun notarytool store-credentials "AC_PASSWORD" --apple-id "<your Apple ID>" --team-id ER43ZD2S4U
   ```
   Check that the profile works:
   ```bash
   xcrun notarytool history --keychain-profile "AC_PASSWORD"
   ```

The script checks the certificate and the profile before building and stops if either one is missing.

To build with a different account, override the defaults with environment variables:

```bash
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" TEAM_ID="TEAMID" NOTARY_PROFILE="MY_PROFILE" ./build.sh
```

Without a Developer ID account, build unsigned (no notarization). Users will then need to allow the app in **System Settings → Privacy & Security → "Open Anyway"** on first launch:

```bash
SIGN_IDENTITY="" ./build.sh
```

### Build Instructions

Clone the repository and execute `build.sh`:

```bash
git clone https://github.com
cd About-This-Mac
chmod +x build.sh
./build.sh
```

By default, `build.sh` builds only the **universal** version (`arm64` + `x86_64` in a single app). Pass an argument to build one specific architecture or all three:

| Command | Output |
|---|---|
| `./build.sh` | Universal `.dmg` (default) |
| `./build.sh universal` | Universal `.dmg` (same as the default) |
| `./build.sh arm64` | Apple Silicon `.dmg` only |
| `./build.sh x86_64` | Intel `.dmg` only |
| `./build.sh all` | The three `.dmg` files: `arm64`, `x86_64` and `universal` |

The compiled `.dmg` packages will be generated inside the `Build/` directory.

### Publishing a Release

`Scripts/publish.sh` publishes the universal `.dmg` made by `build.sh` in [perez987/AboutThisMac](https://github.com/perez987/AboutThisMac): it creates the GitHub Release with its notes, signs the update for Sparkle and updates `appcast.xml` on `main`. It needs `gh` signed in (`gh auth login`) and the Sparkle EdDSA private key in the keychain.

1. Raise `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in the project (Sparkle compares the build number), then commit and push to `main`.
2. Run `./build.sh`.
3. Publish, with one change per line in the notes:

```bash
# Optional: run all the checks without publishing anything
DRY_RUN=1 RELEASE_NOTES=$'First change\nSecond change' ./Scripts/publish.sh
# Publish
RELEASE_NOTES=$'First change\nSecond change' ./Scripts/publish.sh
```

## License

This project is licensed under the MIT License — see the [LICENSE](LICENSE) file for details.

## Author

**Made by opusiT** **2026 iTGower**([@iTGower](https://github.com/iTGower)) & **2024 Perez987** ([@Perez987](https://github.com/perez987))
