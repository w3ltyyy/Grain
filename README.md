<div align="center">

<img src="docs/images/icon.png" width="112" alt="Grain">

# Grain

**A cinema for iPhone, iPad, and Mac.**<br>
Catalog, your own sources, a built-in torrent engine, and a player in one app.

[![Download](https://img.shields.io/badge/Download-1f1f22?style=flat-square&logo=github)](../../releases/latest)
[![Website](https://img.shields.io/badge/grained.space-1f1f22?style=flat-square&logo=safari)](https://grained.space)
![iOS 18+](https://img.shields.io/badge/iOS-18%2B-1f1f22?style=flat-square&logo=apple)
![macOS 15+](https://img.shields.io/badge/macOS-15%2B-1f1f22?style=flat-square&logo=apple)
![Swift 6](https://img.shields.io/badge/Swift-6-1f1f22?style=flat-square&logo=swift)
[![GPL-3.0](https://img.shields.io/badge/license-GPL--3.0-1f1f22?style=flat-square)](LICENSE)
[![Telegram](https://img.shields.io/badge/Telegram-1f1f22?style=flat-square&logo=telegram)](https://t.me/GrainAppHub)

**English** · [Русский](README.ru.md)

[Website](https://grained.space) · [Download](https://grained.space/#download) · [Install](docs/en/install.md) · [Add a source](docs/en/sources.md) · [FAQ](docs/en/faq.md) · [Telegram](https://t.me/GrainAppHub)

<img src="docs/images/cover-en.webp" width="900" alt="Grain on Mac and iPhone">

</div>

> [!IMPORTANT]
> Grain does not host, index, or distribute any content and ships with no source addresses. You choose the sources and are responsible for having the rights to what you watch. The screenshots show open movies by the Blender Foundation.

## Why Grain

| Feature | Details |
| --- | --- |
| **Press Watch and it plays** | Grain compares releases by audio, quality, size, and seeds, starts the best one, and switches to a backup if it stalls. |
| **Your sources** | Jackett, Prowlarr, Stremio add-ons, and JacRed. Paste an address: the type is detected automatically. |
| **Plays everything** | VLC-based player: MKV, HDR, external audio, subtitles, skip intro, Picture in Picture, AirPlay, Chromecast. |
| **Offline** | Download a movie, a few episodes, or whole seasons. The queue resumes on its own. |
| **Every profile is separate** | Own history, watchlist, audio choices, and a generated avatar. |
| **Child profile** | Only age-appropriate movies and shows, with a PIN to leave the profile. |
| **One library on all devices** | End-to-end encrypted sync by QR code. No account. |
| **Legal services too** | “Where to watch” shows streaming services in your country. |
| **No ads, no tracking** | No analytics and no sign-up. |

## Screenshots

<div align="center">
<img src="docs/images/title-en.webp" width="200" alt="Movie">
<img src="docs/images/sources-en.webp" width="200" alt="Sources">
<img src="docs/images/downloads-en.webp" width="200" alt="Downloads">
<img src="docs/images/viewers-en.webp" width="200" alt="Profiles">
</div>

## Quick start

**1. Install**

| Device | File | How |
| --- | --- | --- |
| iPhone, iPad | [`Grain.ipa`](../../releases/latest) | AltStore, SideStore, or Sideloadly. [Guide](docs/en/install.md#iphone-and-ipad) |
| Mac | [`Grain-mac.zip`](../../releases/latest) | Unzip and move to Applications. [Guide](docs/en/install.md#mac) |

**2. Add a source**

Open **Settings → Sources**, paste an address, press **Add**.

| Source | Address | Key |
| --- | --- | --- |
| [Jackett](docs/en/sources.md#jackett) | `http://192.168.1.10:9117` | API Key |
| [Prowlarr](docs/en/sources.md#prowlarr) | `http://192.168.1.10:9696/1/api` | API Key |
| [Stremio add-on](docs/en/sources.md#stremio-add-ons) | link ending with `manifest.json` | — |
| [JacRed](docs/en/sources.md#jacred) | server address | if private |

Never set one up? The [step-by-step guide](docs/en/sources.md) takes about five minutes.

**3. Watch**

Open any title and press **Watch**. To pick the audio and quality yourself, use **Choose audio and quality**.

## Documentation

| Guide | What is inside |
| --- | --- |
| [Install](docs/en/install.md) | iPhone, iPad, Mac, updates, removal |
| [Sources](docs/en/sources.md) | Jackett, Prowlarr, Stremio, JacRed step by step |
| [Settings](docs/en/settings.md) | Every setting explained, shortcuts, links |
| [FAQ](docs/en/faq.md) | Nothing found, slow start, VPN, sync |
| [Build](docs/en/build.md) | Build from source, releases, project layout |
| [Self-hosting](docs/en/self-hosting.md) | Sync server and TMDB proxy |

## Privacy

- No accounts, analytics, or ads.
- A bug report is sent to the developer only when you press **Send to Telegram**. It contains no keys or passwords.
- History and lists stay on your devices. Sync is optional and encrypted with a key that only your devices have.
- Source keys are stored in the Keychain on iOS and in a private file on Mac.
- Grain connects to TMDB for the catalog, to the sources you add, and to torrent peers. Your IP address is visible to peers, as in any torrent client.

## Contributing

News, guides and help are in [Telegram](https://t.me/GrainAppHub). Bug reports and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md).

## Credits

- Movie data by [TMDB](https://www.themoviedb.org). This product uses the TMDB API but is not endorsed or certified by TMDB.
- Streaming availability by [JustWatch](https://www.justwatch.com).
- [TorrServer](https://github.com/YouROK/TorrServer) (GPL-3.0) and [VLCKit](https://code.videolan.org/videolan/VLCKit) (LGPL-2.1).
- Screenshots: [Sintel](https://durian.blender.org) and [Big Buck Bunny](https://peach.blender.org), © Blender Foundation, CC BY 3.0.

## License

[GPL-3.0](LICENSE)
