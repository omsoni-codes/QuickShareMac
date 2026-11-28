<div align="center">

<img src="Assets/AppIconSource.jpg" alt="QuickShareMac Icon" width="128" height="128" style="border-radius: 28px;" />

# QuickShareMac

**Native Google & Samsung Quick Share for macOS — Zero-Compression, Full-Speed Wi-Fi LAN Transfers**

[![macOS](https://img.shields.io/badge/macOS-14.0%2B-black?style=flat-square&logo=apple)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-6.0%2B-F05138?style=flat-square&logo=swift&logoColor=white)](https://swift.org)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue?style=flat-square)](LICENSE)

</div>

---

QuickShareMac brings native **Google / Samsung Quick Share** (`_FC9F5ED42C8A._tcp`) directly to macOS. Send and receive photos, videos, and files at **original quality with zero compression** between your Android device and Mac over your local Wi-Fi network — no cables, cloud uploads, or third-party Android apps required.

## Features

- **Bidirectional Native Quick Share** — Discoverable by Android's built-in Quick Share sheet and able to discover nearby Android devices on your LAN.
- **End-to-End Encrypted Transport** — Implements Nearby Connections **UKEY2** (ECDH P-256 + SHA-512) key exchange with **AES-256-CBC + HMAC-SHA256** frame encryption.
- **Zero Compression & Adaptive Speed** — Streams raw files at full original quality using `TCP_NODELAY`, `.responsiveData` service class, and adaptive 8–16 chunk TCP pipelining (`512 KB` max chunk size).
- **Liquid Glass UI** — Modern macOS interface with AirDrop-style device avatars, animated transfer progress bar, and native **Accept / Decline** prompts.
- **Always-Ready Background Daemon** — Runs silently in the background (`LSUIElement`) with App Nap disabled, **Launch at Login** (`SMAppService`), and **Finder → Services → Send via Quick Share**.
- **Control Center Integration** — Native macOS `WidgetKit` Control Center toggle and quick-launch controls.
- **Cafe Hotspot Mode** — Optional Wi-Fi helper mode with automatic revert for restricted networks.

---

## Project Structure

```text
QuickShareMac/
├── Assets/
│   └── AppIconSource.jpg              # Liquid Glass app icon source
├── Sources/
│   ├── QuickShareCore/                # Nearby Connections, mDNS, UKEY2, TCP transport & codecs
│   ├── QuickShareMac/                 # SwiftUI Liquid Glass app, daemon & Finder service
│   └── QuickShareControlExtension/    # macOS Control Center WidgetKit extension
├── Tests/
│   └── QuickShareCoreTests/           # Core protocol & codec unit tests
├── Package.swift                      # Swift Package Manager manifest
├── build_app.sh                       # Universal/arm64 .app bundle builder & signer
├── generate_icon.swift                # .icns generator from Assets/AppIconSource.jpg
├── LICENSE                            # MIT License
└── README.md
```

---

## Requirements

- **macOS 14.0+** (Apple Silicon or Intel)
- **Xcode / Swift 6.0+**
- Both devices connected to the same Wi-Fi network (or Hotspot)

## Build & Install

```zsh
git clone https://github.com/omsoni-codes/QuickShareMac.git
cd QuickShareMac
./build_app.sh
cp -R build/QuickShareMac.app /Applications/
open -g /Applications/QuickShareMac.app
```

Run unit tests:

```zsh
swift test
```

---

## Support Me

If **QuickShareMac** saves you time or makes your workflow smoother, consider supporting its development:

- **GitHub Sponsors:** https://github.com/sponsors/omsoni-codes
- **Star this repository** on GitHub to help others discover it!

## Author

**Om Soni** — [@omsoni-codes](https://github.com/omsoni-codes)

## License

This project is licensed under the [MIT License](LICENSE).
