# Install

[← README](../../README.md)

## iPhone and iPad

Requires iOS or iPadOS 18 and newer.

1. Download `Grain.ipa` from [Releases](../../../../releases/latest).
2. Install it with one of the tools:

   | Tool | Notes |
   | --- | --- |
   | [AltStore](https://altstore.io) | Needs a computer for the first setup |
   | [SideStore](https://sidestore.io) | Refreshes apps without a computer |
   | [Sideloadly](https://sideloadly.io) | Installs from Windows or macOS over a cable |

3. Open **Settings → General → VPN & Device Management** and trust the developer profile.

To let Grain update itself, add the source `https://grsync.heartqwwa.lol/apps.json` to AltStore or SideStore, or tap “Add to AltStore” in the [bot](https://t.me/GrainAppBot?start=install).
4. If asked, enable **Settings → Privacy & Security → Developer Mode** and restart.

With a free Apple ID the app must be refreshed every seven days. Library and settings are kept.

## Mac

Requires macOS 15 and newer on Apple silicon.

1. Download `Grain-mac.zip` from [Releases](../../../../releases/latest) and unzip it.
2. Move **Grain** to **Applications**.
3. Open it. The build is not notarized by Apple, so on first launch go to **System Settings → Privacy & Security** and press **Open Anyway**.

Alternatively, in Terminal:

```bash
xattr -dr com.apple.quarantine /Applications/Grain.app
```

## Updates

- **Mac:** Grain offers new versions itself. Manual check: **Settings → Updates**.
- **iPhone, iPad:** install the new `Grain.ipa` over the current one.

## Widgets

Long-press the Home Screen on iPhone or right-click the desktop on Mac, choose **Add Widget** or **Edit Widgets**, and find Grain. Open Grain at least once first.

## Removal

Delete the app. On Mac the data is in `~/Library/Application Support/Grain`.
