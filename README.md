# BandEQ

A lightweight, native macOS menu bar parametric equalizer with a real-time frequency spectrum analyzer, powered by CoreAudio Process Taps.

## Features

- **5-Band Parametric EQ** — Adjustable frequency (`20 Hz`–`20 kHz`), gain (`-12 dB` to `+12 dB`), Q factor, and preamp using RBJ biquad filters.
- **Live Spectrum Graph** — Real-time post-EQ FFT soundwave rendered behind the EQ curve using Apple's `Accelerate` (`vDSP`) framework.
- **System-Wide or Per-App Audio** — Equalize all Mac audio or selectively target Safari, Spotify, Music, Chrome, and Firefox without virtual audio drivers.
- **Custom Profiles & Presets** — Built-in presets (*Flat*, *Bass boost*, *Treble boost*, *Vocal*, *Techno*) plus up to **5 custom saved profiles** persisted across launches.
- **Native macOS Integration** — Menu bar app (`LSUIElement`), automatic output-device switching, **Open at Login** (`ServiceManagement`), and a guided first-launch Setup Assistant.

## Requirements

- **macOS 14.4+** (uses CoreAudio Process Taps)
- **Xcode** supporting the `.xcproj` project format (Xcode 26+)

## Building & Installing

### Option 1: Build a Drag-to-Install `.dmg` (Recommended)

```bash
./scripts/build-installer.sh
```

This builds a signed **Release** `BandEQ.app`, verifies its signature, and outputs `../BandEQ-1.0.dmg`. Open the `.dmg`, drag **BandEQ** into **Applications**, and launch it.

### Option 2: Build & Run in Xcode

1. Open `eq.xcodeproj` in Xcode.
2. Select the **`eq`** scheme and **My Mac** as the run destination.
3. Under **Target `eq` → Signing & Capabilities**, choose your Apple Developer team (recommended so macOS preserves audio capture permission across rebuilds).
4. Press `⌘R` to build and run.

## Permissions & Privacy

On first launch, BandEQ guides you through granting **System Audio Recording Only** permission (`NSAudioCaptureUsageDescription`).

- All audio is processed **100% locally** in real time on your Mac.
- BandEQ never records, stores, or transmits audio, and does **not** require Screen Recording access.
- If macOS blocks capture later, open **System Settings → Privacy & Security → Screen & System Audio Recording** and enable **BandEQ**.

> **Note for prebuilt `.dmg` downloads:** If you download a self-signed or unnotarized `.dmg` from GitHub Releases, macOS Gatekeeper may warn on first launch. Either build from source using the steps above, or clear the quarantine attribute after moving BandEQ to `/Applications`:
> ```bash
> xattr -cr /Applications/BandEQ.app
> ```

## License

MIT License — Copyright © 2026 Grigoris Paschalidis. See [LICENSE](LICENSE) for details.
