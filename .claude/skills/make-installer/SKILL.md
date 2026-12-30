---
name: make-installer
description: Build a distributable installer (drag-to-Applications DMG) for Taskmanager (TaskManager), optionally signed with Developer ID and notarized. Use when the user asks for an installer, DMG, release build to share, or to update the installer's look or the app icon.
---

# Make the Taskmanager installer

Everything is scripted in `scripts/installer/`. Run the script; don't rebuild the steps by hand.
The Xcode target/product is `TaskManager.app`; inside the DMG it is renamed to the user-facing `Taskmanager.app` (volume name `Taskmanager`).

| File | Purpose |
| --- | --- |
| `make-installer.sh` | Release build → re-sign → stage → DMG with layout → compress → (notarize) → verify |
| `background.swift` | Draws the 600×400 @2x installer window background (title, hint text, arrow, version) |
| `icon.swift` | Source artwork for the app icon (1024 px) |
| `make-app-icon.sh` | Regenerates every size in `Sources/Assets.xcassets/AppIcon.appiconset` from `icon.swift` |

## Steps

1. **Check signing options.** Run `security find-identity -v -p codesigning`.
   - If a `Developer ID Application: …` identity exists, ask whether to use it. If the user has a notarytool keychain profile, ask for its name.
   - Otherwise build ad-hoc, which is the default, and tell the user that other Macs will show a Gatekeeper warning.
2. **Build.** Run from the repo root with a timeout of at least 10 minutes:
   ```sh
   scripts/installer/make-installer.sh                       # ad-hoc, output to releases/
   scripts/installer/make-installer.sh --sign "Developer ID Application: …" --notary-profile PROFILE
   ```
   Other options: `--output DIR`, and `--skip-layout` when Finder can't be scripted. The DMG is written to `releases/` at the repo root (tracked by git, so it can be committed and pushed), named `Taskmanager-<MARKETING_VERSION>.dmg`, and replaces any file with the same name.
3. **Verify.** Mount the result read-only (`hdiutil attach <dmg> -nobrowse -noverify`) and check:
   - `.DS_Store`, `.background/` and `.VolumeIcon.icns` exist;
   - `Taskmanager.app/Contents/Resources/AppIcon.icns` exists;
   - `codesign --verify --strict` passes on the app.

   Then detach. You can't see the Finder window yourself; Xcode is usually in front. Ask the user to open the DMG to check how it looks.
4. **Report.** Give the path and size, the signing and notarization status, and any warnings the script printed. Offer to commit and push the new DMG in `releases/` (on `main`, per the git workflow); don't commit it unasked.

## Changing the look

- **Installer background or arrow:** edit `background.swift`. Preview it with `swift scripts/installer/background.swift /tmp/bg.png "Taskmanager" 1.0`, then Read the PNG to look at it. Icon slots sit at (150, 190) and (450, 190) in Finder coordinates, measured from the top-left. If you move them, update the `set position` lines in `make-installer.sh` to match. Keep strokes opaque, because translucent strokes darken where they overlap.
- **App icon** (also used in the Dock while the main window is open, and as the DMG volume icon): edit `icon.swift`. Its palette matches the `DownloadSeries` / `UploadSeries` colors. Preview it with `swift scripts/installer/icon.swift /tmp/icon.png`, then run `scripts/installer/make-app-icon.sh`. Don't use SF Symbols or third-party artwork in the icon, because Apple's license forbids SF Symbols in app icons.
- **Version:** change `MARKETING_VERSION` in `TaskManager.xcodeproj/project.xcproj`. The DMG name and background text update automatically.

## Gotchas

- Finder layout uses AppleScript. The first run may trigger a macOS Automation permission prompt. If it fails, the DMG still works but looks plain; tell the user.
- The script stops if `/Volumes/Taskmanager` is already mounted. Ask the user to eject it; don't force-detach it yourself.
- The app is deliberately **not** sandboxed (the sandbox blocks libproc, which per-process CPU monitoring needs). Don't add a sandbox entitlement while re-signing. The script keeps the built entitlements, removes only `get-task-allow`, and re-signs with Hardened Runtime.
- This produces a DMG for direct distribution, which is the only channel: the Mac App Store requires the App Sandbox, which this app can't use.
