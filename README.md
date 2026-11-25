# Grain

A cinema app for iPhone, iPad, and Mac: catalog, your own sources, built-in torrent engine, and player in one place.

[Русская версия](README.ru.md)

Grain does not host, index, or distribute any content and ships with no source addresses. You add the sources you want to use and are responsible for having the rights to what you watch.

## Features

- TMDB catalog with search, filters, recommendations, and “Where to watch” for legal services
- Sources: JacRed, Torznab (Jackett, Prowlarr), Stremio add-ons
- Automatic choice of release by audio, quality, size, and health; backup releases if one stalls
- VLC-based player: HDR, external audio, subtitles, skip intro, Picture in Picture, AirPlay, Chromecast
- Offline downloads: single episodes, seasons, or movies
- Profiles with avatars, end-to-end encrypted sync between devices
- Home screen and desktop widgets
- English and Russian

## Install

Download the latest build from [Releases](../../releases).

**iPhone and iPad** (iOS 18+). Install `Grain.ipa` with AltStore, SideStore, or Sideloadly.

**Mac** (macOS 15+, Apple silicon). Unzip `Grain-mac.zip`, move Grain to Applications, and open it. The build is not notarized: on first launch allow it in System Settings → Privacy & Security.

## First steps

1. Open **Settings → Sources**.
2. Paste the address of a source and, if required, its key. The type is detected automatically.
3. Open any title and press **Watch**.

Details: [docs/sources.md](docs/sources.md).

## Build

Requires Xcode 26 or newer and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
GrainKit/Frameworks/fetch.sh
cp App/Config/Secrets.example.xcconfig App/Config/Secrets.xcconfig
xcodegen generate
open Grain.xcodeproj
```

Put your TMDB read token (v4) into `App/Config/Secrets.xcconfig`. It is free: themoviedb.org → Settings → API.

Ready-made builds:

```bash
scripts/build-ipa.sh
scripts/build-mac.sh
```

`build-ipa.sh` also needs `ldid` (`brew install ldid`).

Tests run without a simulator:

```bash
cd GrainKit && swift test
```

## Servers

Grain works without a server. Two optional services can be self-hosted: device sync and a TMDB proxy for regions where TMDB is unavailable. Addresses are set at build time. See [docs/self-hosting.md](docs/self-hosting.md).

## Project layout

| Path | Contents |
| --- | --- |
| `App` | Screens and logic shared by iPhone and Mac |
| `Mac` | Mac window, menus, player, updater |
| `Widget`, `Shared` | Widgets and code shared with them |
| `GrainKit` | Package: release parser, sources, engine client, catalog, player, UI kit |
| `server/sync` | Sync server in Go |

## Credits

- Movie data by [TMDB](https://www.themoviedb.org). This product uses the TMDB API but is not endorsed or certified by TMDB.
- Streaming availability by [JustWatch](https://www.justwatch.com).
- [TorrServer](https://github.com/YouROK/TorrServer) (GPL-3.0), [VLCKit](https://code.videolan.org/videolan/VLCKit) (LGPL-2.1).
