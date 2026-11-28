# Grain Desktop

Grain for Windows and Linux, written in Flutter. The goal is the same app as Grain for Mac: the same screens, design and behavior.

> **Status: early skeleton.** The catalog, title pages and search work. The built-in engine, sources, player, profiles and sync come next.

## Run

You need Flutter 3.50+ and a TMDB read token (v4). Locally the token is taken from `App/Config/Secrets.xcconfig`, or from the `TMDB_TOKEN` environment variable.

```bash
tool/run.sh            # macOS window, for development
tool/run.sh web        # http://localhost:5190, add ?lang=ru for Russian
tool/run.sh build linux
```

On Linux install the build dependencies first: `clang cmake ninja-build pkg-config libgtk-3-dev`.

Builds for Windows and Linux are made by the **Desktop** workflow on every change in this folder and attached to the run as artifacts.

## Layout

| Path | What is inside |
| --- | --- |
| `lib/core` | Build settings, interface language, keyboard layout fix for search |
| `lib/data` | TMDB client with the same fallback routes as the Apple apps, models |
| `lib/ui` | Design tokens (colors, spacing, type) and shared widgets |
| `lib/screens` | Window shell with the dock, Home, Title, Search, Profile |

## Roadmap

1. Skeleton: window, catalog, title page, search — **done**
2. Sources (Jackett, Prowlarr, Stremio, JacRed) and the built-in TorrServer engine
3. Player on mpv (media_kit): MKV, HDR, audio tracks, subtitles
4. Profiles, history, watchlist and end-to-end encrypted sync with iPhone and Mac
5. Downloads, settings, installers for Windows and Linux
