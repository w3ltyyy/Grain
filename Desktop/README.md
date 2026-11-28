# Grain Desktop

Grain for Windows and Linux, written in Flutter. The goal is the same app as Grain for Mac: the same screens, design and behavior.

> **Status: early.** Catalog, title pages, search, sources (Jackett, Prowlarr, Stremio, JacRed), the built-in engine, the player, watch history with resume, Watch later and the profile work. Sync with iPhone and Mac comes next.

## Run

You need Flutter 3.50+ and a TMDB read token (v4). Locally the token is taken from `App/Config/Secrets.xcconfig`, or from the `TMDB_TOKEN` environment variable.

```bash
tool/run.sh            # macOS window, for development
tool/run.sh web        # http://localhost:5190, add ?lang=ru for Russian
tool/run.sh build linux
```

On Linux install the build dependencies first: `clang cmake ninja-build pkg-config libgtk-3-dev libmpv-dev`. To run a Linux build, the system needs `libmpv` (package `libmpv2` on Debian and Ubuntu). On Windows the player libraries ship with the app.

The engine binary is looked up next to the executable (`torrserver.exe` on Windows, `lib/torrserver` on Linux), in `GRAIN_TORRSERVER`, or — on a Mac — in `GrainKit/Frameworks/TorrServer-macOS` of this repository. `GRAIN_OPEN=movie:10378` opens a title on start, `GRAIN_PLAY=<url>` (or `?play=` on the web) opens the player, `GRAIN_PLAY_AT=<seconds>` starts it from a position.

Live checks against a real source (not run on CI): `flutter test test/live_sources_test.dart --dart-define=LIVE_SOURCE=<address>`.

Builds for Windows and Linux are made by the **Desktop** workflow on every change in this folder and attached to the run as artifacts.

## Layout

| Path | What is inside |
| --- | --- |
| `lib/core` | Build settings, interface language, keyboard layout fix for search |
| `lib/data` | TMDB client with the same fallback routes as the Apple apps, models |
| `lib/ui` | Design tokens (colors, spacing, type) and shared widgets |
| `lib/sources` | User sources: address detection, JacRed, Torznab, Stremio |
| `lib/release` | Release name parsing and ranking (voice, resolution, source, health, size) |
| `lib/library` | Watch history, Continue watching, Watch later, profile (same rules as GrainLibrary) |
| `lib/engine` | Built-in TorrServer: process, settings, stream URLs |
| `lib/screens` | Window shell with the dock, Home, Title, Search, Settings, preparation screen, player |

## Roadmap

1. Skeleton: window, catalog, title page, search — **done**
2. Sources (Jackett, Prowlarr, Stremio, JacRed) and the built-in TorrServer engine — **done**
3. Player on mpv (media_kit): MKV, HDR, audio tracks, subtitles — **done**
4. History, Watch later and profile — **done**; end-to-end encrypted sync with iPhone and Mac — next
5. Downloads, settings, installers for Windows and Linux
