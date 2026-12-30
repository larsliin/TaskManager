# Taskmanager

A native macOS menu bar utility that monitors network throughput and processor usage.

## Features

- **Menu bar:** live upload and download rates, and optionally CPU usage, with a popover for a quick overview.
- **Overview:** current network and processor activity at a glance.
- **Network**
  - **Activity:** live upload and download chart with up to 24 hours of history.
  - **Interfaces:** per-interface details and counters.
  - **Data Usage:** hourly totals, stored locally and exportable as CSV.
  - **Connections:** open TCP and UDP sockets and the apps that own them.
- **Processor:** system CPU activity (user and system), a process table, and an inspector that shows a process's details and CPU history and can quit or force-quit it. You can only quit or force-quit your own processes.
- **Settings:** launch at login, menu bar contents, chart style, data retention, and more.

All data stays on your Mac. Nothing is sent over the network.

## Requirements

- macOS 14.0 or later
- Xcode 26 or later to build from source

## Install

Download the latest `Taskmanager-<version>.dmg` from [`releases/`](releases/), open it, and drag **Taskmanager** to **Applications**.

The current builds are ad-hoc signed and not notarized. The first time you open the app, macOS blocks it. To allow it, go to **System Settings → Privacy & Security** and click **Open Anyway**.

## Build from source

Open `TaskManager.xcodeproj` in Xcode and run the **TaskManager** scheme.

To build the installer DMG:

```sh
scripts/installer/make-installer.sh                       # ad-hoc signed, written to releases/
scripts/installer/make-installer.sh --sign "Developer ID Application: …" --notary-profile PROFILE
```

## Notes

- The app is not sandboxed. The App Sandbox blocks the `libproc` calls that per-process CPU monitoring needs, so the app is distributed as a DMG rather than through the Mac App Store. Hardened Runtime is enabled.
- macOS doesn't let the app read details (CPU, memory, path) of other users' processes. Those cells show "—".

See [`CLAUDE.md`](CLAUDE.md) for architecture and contributor conventions.
