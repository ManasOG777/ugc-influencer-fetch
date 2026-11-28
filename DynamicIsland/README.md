# Dynamic Island for Mac

A native SwiftUI app that turns the MacBook notch into an iPhone-style Dynamic Island.
On Macs without a notch, it shows as a black pill at the top-center of the screen.

## Features

| | What it does |
|---|---|
| 🎵 **Now Playing** | Shows album art and an animated waveform tinted to the artwork while Apple Music or Spotify plays. Expand it for the title, artist, a scrubbable progress bar, and play/pause/next/previous. Click the artwork to open the player. |
| ⏱ **Timer** | One-tap presets (1 min–1 hr). The countdown stays live beside the notch, with pause, +1 min, and cancel. A chime and alert play when it finishes. |
| 🔋 **Charging** | Pops up "Charging 87%" when you plug in, "On Battery" when you unplug, and warns you at 20%. |
| 🔊 **Volume HUD** | Shows a sleek volume bar in the island whenever the volume or mute changes. |
| 📂 **File Shelf + AirDrop** | Drag files onto the notch to park them. Drag them back out later, double-click to open, or AirDrop them all at once. |
| ✨ **Feel** | Spring animations that follow the notch shape, hover to expand (or click), and click outside to collapse. |
| ⚙️ **Menu bar icon** | Toggles Expand on Hover and Launch at Login, and has Quit. |

## Build & install (about 1 minute)

You need macOS 13 Ventura or later and Apple's free command line tools. You don't need the full Xcode app.

1. Install the command line tools. Skip this if you already have them.
   ```bash
   xcode-select --install
   ```
2. Build the app and install it:
   ```bash
   cd DynamicIsland
   ./build.sh install
   ```

This puts **Dynamic Island.app** in `/Applications` and launches it.
Running only `./build.sh` builds `build/Dynamic Island.app` without installing it.

### First launch
- The first time music plays, macOS asks whether Dynamic Island may control **Music** or **Spotify**. Click **OK**. If you clicked Don't Allow, turn it back on in System Settings → Privacy & Security → Automation.
- To start it automatically, open the capsule icon in the menu bar and choose **Launch at Login**.

## Limitations
- Now Playing supports **Apple Music and Spotify**. Browser audio (YouTube and similar) is only exposed through a private Apple API that's locked down on recent macOS, so it isn't included.
- macOS doesn't let third-party apps read system notifications, so those can't appear in the island. Apple's own HUD also keeps showing alongside the volume HUD.
- Every rebuild changes the ad-hoc signature, so macOS may ask for Automation permission again.
