# IconChanger-TS

A TrollStore iOS app that themes application icons directly inside iOS's `com.apple.IconsCache` (`store.index` + `.isdata`) without WebClips and without modifying app bundles or code signatures.

## Features
- **Full App Support:** Themes both System and App Store apps across Home Screen, Settings, Spotlight, and App Library — keeping native notification badges and launch animations.
- **Smart Exclusions:** Automatically excludes **Clock** (`com.apple.mobiletimer`) and **Calendar** (`com.apple.mobilecal`), which are dynamically rendered by SpringBoard.
- **SnowBoard Theme Importer:** Import themes directly from:
  - `.theme` folders (via Files)
  - `.deb` packages (built-in `ar` + `tar` extractor supporting `.gz`, `.xz`, `.lzma`, `.bz2`, **`.zst` (Zstandard)**, and uncompressed `.tar`, both rootful `/Library/Themes` and rootless `/var/jb/Library/Themes`)
  - `.zip` archives containing `.theme` folders
- **Per-App Customization:** Tap any app to pick a custom icon from Photos or Files, or restore that single app to its original icon.
- **Automatic Immutable Backup & Restore:** Automatically backs up original `.isdata` files before the first modification (never overwritten) and supports one-tap **Restore All Original Icons** and **Re-apply Current Theme**.
- **Fast Batch Root Helper:** Uses TrollStore's `persona-mgmt` entitlement to atomically write hundreds of `.isdata` files in a single `uid=0` pass, preserving Apple's exact squircle mask for masked variants.

## Installation
1. Download `IconChanger-TS.tipa` (or `.ipa`) from the **Actions** tab or **Releases**.
2. Install via **TrollStore**.
3. Open **IconChanger-TS**, import a SnowBoard theme (`.deb`, `.zip`, or `.theme` folder) or pick individual icons, tap **Apply**, then **Respring**.
