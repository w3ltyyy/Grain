# Build

[← README](../../README.md)

## Requirements

- macOS with Xcode 26 or newer
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`
- `ldid` for IPA builds: `brew install ldid`
- A free TMDB read token (v4): themoviedb.org → Settings → API

## Steps

```bash
git clone https://github.com/w3ltyyy/grain-app.git
cd grain-app
GrainKit/Frameworks/fetch.sh
cp App/Config/Secrets.example.xcconfig App/Config/Secrets.xcconfig
```

Put the token into `App/Config/Secrets.xcconfig`, then:

```bash
xcodegen generate
open Grain.xcodeproj
```

Schemes: **Grain** for iPhone and iPad, **GrainMac** for Mac. The debug Mac build uses its own data folder and does not touch the installed app.

## Ready-made builds

```bash
scripts/build-ipa.sh
scripts/build-mac.sh
```

Results are in `build/`. They contain your TMDB token.

## Tests

```bash
cd GrainKit && swift test
cd server/sync && go test ./...
```

## Releases

Push a tag `vX.Y`: GitHub Actions runs the tests, builds both apps, and publishes a release. The repository needs a `TMDB_TOKEN` secret:

```bash
gh secret set TMDB_TOKEN
```

## Project layout

| Path | Contents |
| --- | --- |
| `App` | Screens and logic shared by iPhone and Mac |
| `Mac` | Mac window, menus, player, updater |
| `Widget`, `Shared` | Widgets, code and translations shared with them |
| `GrainKit` | Package: release parser, sources, engine client, catalog, player, UI kit |
| `server/sync` | Sync server in Go |
| `docs` | Documentation |

## Translations

Strings are in `Shared/Localizable.xcstrings`. Keys are in Russian; add a language in Xcode and translate.
