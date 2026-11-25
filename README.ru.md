# Grain

Кинотеатр для iPhone, iPad и Mac: каталог, собственные источники, встроенный торрент-движок и плеер в одном приложении.

[English version](README.md)

Grain не хранит, не индексирует и не распространяет материалы и не содержит адресов источников. Источники добавляет пользователь; он же отвечает за наличие прав на просмотр.

## Возможности

- Каталог TMDB: поиск, фильтры, рекомендации и «Где посмотреть» с легальными сервисами
- Источники: JacRed, Torznab (Jackett, Prowlarr), дополнения Stremio
- Автоматический выбор раздачи по переводу, качеству, размеру и скорости; запасные раздачи
- Плеер на VLC: HDR, внешние дорожки, субтитры, пропуск заставки, картинка в картинке, AirPlay, Chromecast
- Загрузки для просмотра без интернета: фильмы, серии и сезоны
- Профили с аватарами и зашифрованная синхронизация между устройствами
- Виджеты на iPhone и Mac
- Русский и английский язык

## Установка

Последняя сборка — в разделе [Releases](../../releases).

**iPhone и iPad** (iOS 18 и новее). Установите `Grain.ipa` через AltStore, SideStore или Sideloadly.

**Mac** (macOS 15 и новее, Apple silicon). Распакуйте `Grain-mac.zip`, переместите Grain в «Программы» и откройте. Сборка не заверена Apple: при первом запуске разрешите её в «Системные настройки → Конфиденциальность и безопасность».

## Первые шаги

1. Откройте **Настройки → Источники**.
2. Вставьте адрес источника и, если требуется, ключ. Тип определится сам.
3. Откройте фильм или сериал и нажмите **Смотреть**.

Подробнее: [docs/sources.ru.md](docs/sources.ru.md).

## Сборка

Нужны Xcode 26 или новее и [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
GrainKit/Frameworks/fetch.sh
cp App/Config/Secrets.example.xcconfig App/Config/Secrets.xcconfig
xcodegen generate
open Grain.xcodeproj
```

В `App/Config/Secrets.xcconfig` впишите токен чтения TMDB (v4). Он бесплатный: themoviedb.org → Настройки → API.

Готовые сборки:

```bash
scripts/build-ipa.sh
scripts/build-mac.sh
```

Для `build-ipa.sh` нужен `ldid` (`brew install ldid`).

Тесты запускаются без симулятора:

```bash
cd GrainKit && swift test
```

## Серверы

Grain работает без сервера. При желании можно развернуть два сервиса: синхронизацию устройств и прокси TMDB для стран, где каталог недоступен. Адреса задаются при сборке. См. [docs/self-hosting.ru.md](docs/self-hosting.ru.md).

## Структура

| Путь | Содержимое |
| --- | --- |
| `App` | Экраны и логика, общие для iPhone и Mac |
| `Mac` | Окно, меню, плеер и обновления для Mac |
| `Widget`, `Shared` | Виджеты и общий с ними код |
| `GrainKit` | Пакет: разбор раздач, источники, клиент движка, каталог, плеер, дизайн-система |
| `server/sync` | Сервер синхронизации на Go |

## Благодарности

- Сведения о фильмах: [TMDB](https://www.themoviedb.org). Продукт использует TMDB API, но не одобрен и не сертифицирован TMDB.
- Данные о легальных сервисах: [JustWatch](https://www.justwatch.com).
- [TorrServer](https://github.com/YouROK/TorrServer) (GPL-3.0), [VLCKit](https://code.videolan.org/videolan/VLCKit) (LGPL-2.1).
