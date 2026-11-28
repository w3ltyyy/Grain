# Grain Desktop

Grain for Windows and Linux, written in Flutter. The goal is the same app as Grain for Mac: the same screens, design and behavior.

> **Status: early.** Catalog, title pages, search, sources (Jackett, Prowlarr, Stremio, JacRed), the built-in engine, the player, the voice and quality sheet, viewers, history, Watch later and end-to-end encrypted sync with Grain for iPhone and Mac work.

## Run

You need Flutter 3.50+ and a TMDB read token (v4). Locally the token is taken from `App/Config/Secrets.xcconfig`, or from the `TMDB_TOKEN` environment variable.

```bash
tool/run.sh            # macOS window, for development
tool/run.sh web        # http://localhost:5190, add ?lang=ru for Russian
tool/run.sh build linux
```

On Linux install the build dependencies first: `clang cmake ninja-build pkg-config libgtk-3-dev libmpv-dev`. To run a Linux build, the system needs `libmpv` (package `libmpv2` on Debian and Ubuntu). On Windows the player libraries ship with the app.

The engine binary is looked up next to the executable (`torrserver.exe` on Windows, `lib/torrserver` on Linux), in `GRAIN_TORRSERVER`, or — on a Mac — in `GrainKit/Frameworks/TorrServer-macOS` of this repository. `GRAIN_OPEN=movie:10378` opens a title on start, `GRAIN_PLAY=<url>` (or `?play=` on the web) opens the player, `GRAIN_PLAY_AT=<seconds>` starts it from a position.

### Parity with the Apple apps

Release parsing and grouping are a line-by-line port of GrainKit, and the library uses the same JSON as the Apple apps. Two tests keep them in step:

- `test/release_golden_test.dart` parses GrainKit's corpus of 2 679 real release names and compares every field, score and grouping with `test/fixtures/release_golden.json`;
- `test/sync_compat_test.dart` opens a snapshot sealed by the Swift side and checks Desktop writes viewers byte for byte the same.

The fixtures come from the Swift tool in `tool/parity`, built on GrainKit itself:

```bash
swift run --package-path tool/parity parity golden test/fixtures/release_golden.json
swift run --package-path tool/parity parity write test/fixtures/sync
```

After `flutter test`, `parity check <temp dir>` decodes Desktop's sealed snapshot with the strict Swift types. `parity iphone <sync url> <code>` plays an iPhone: it redeems a code shown by Desktop, joins the space and reads Desktop's snapshot. With `server/sync` running locally, `GRAIN_SYNC_URL=http://127.0.0.1:8095/sync/v1/ tool/run.sh` points Desktop at it.

### Texts

Interface texts come from the Apple apps' catalog `Shared/Localizable.xcstrings`, so every platform says the same in Russian and English. After the catalog changes, regenerate `lib/core/apple_strings.g.dart`:

```bash
python3 tool/strings.py
```

Strings only Desktop has live in `lib/core/l10n.dart`.

Live checks against a real source (not run on CI): `flutter test test/live_sources_test.dart --dart-define=LIVE_SOURCE=<address>`.

Builds for Windows and Linux are made by the **Desktop** workflow on every change in this folder and attached to the run as artifacts.

## Layout

| Path | What is inside |
| --- | --- |
| `lib/core` | Build settings, interface language, keyboard layout fix for search |
| `lib/data` | TMDB client with the same fallback routes as the Apple apps, models |
| `lib/ui` | Design tokens (colors, spacing, type) and shared widgets |
| `lib/sources` | User sources: address detection, JacRed, Torznab, Stremio |
| `lib/release` | A port of GrainRelease: release parsing, ranking, voice and quality grouping, episode files |
| `lib/library` | Viewers, history, Watch later and the memory of chosen voices, in the Apple apps' JSON |
| `lib/sync` | Sync with iPhone and Mac: space, AES-GCM snapshots, pairing by QR or code |
| `lib/engine` | Built-in TorrServer: process, settings, stream URLs |
| `lib/screens` | Window shell with the dock, Home, Title, Search, Settings, preparation screen, player |

## Roadmap

1. Skeleton: window, catalog, title page, search — **done**
2. Sources (Jackett, Prowlarr, Stremio, JacRed) and the built-in TorrServer engine — **done**
3. Player on mpv (media_kit): MKV, HDR, audio tracks, subtitles — **done**
4. Viewers, history, Watch later and end-to-end encrypted sync with iPhone and Mac — **done**
5. Downloads, settings, installers for Windows and Linux
