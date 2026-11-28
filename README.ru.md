<div align="center">

<img src="docs/images/icon.png" width="112" alt="Grain">

# Grain

**Кинотеатр для iPhone, iPad и Mac.**<br>
Каталог, собственные источники, встроенный торрент-движок и плеер в одном приложении.

[![Скачать](https://img.shields.io/badge/%D0%A1%D0%BA%D0%B0%D1%87%D0%B0%D1%82%D1%8C-1f1f22?style=flat-square&logo=github)](../../releases/latest)
[![Website](https://img.shields.io/badge/grained.space-1f1f22?style=flat-square&logo=safari)](https://grained.space)
![iOS 18+](https://img.shields.io/badge/iOS-18%2B-1f1f22?style=flat-square&logo=apple)
![macOS 15+](https://img.shields.io/badge/macOS-15%2B-1f1f22?style=flat-square&logo=apple)
![Swift 6](https://img.shields.io/badge/Swift-6-1f1f22?style=flat-square&logo=swift)
[![GPL-3.0](https://img.shields.io/badge/license-GPL--3.0-1f1f22?style=flat-square)](LICENSE)
[![Telegram](https://img.shields.io/badge/Telegram-1f1f22?style=flat-square&logo=telegram)](https://t.me/GrainAppHub)

[English](README.md) · **Русский**

[Сайт](https://grained.space) · [Скачать](https://grained.space/#download) · [Установка](docs/ru/install.md) · [Добавить источник](docs/ru/sources.md) · [Вопросы](docs/ru/faq.md) · [Telegram](https://t.me/GrainAppHub)

<img src="docs/images/cover-ru.webp" width="900" alt="Grain на Mac и iPhone">

</div>

> [!IMPORTANT]
> Grain не хранит, не индексирует и не распространяет материалы и не содержит адресов источников. Источники выбирает пользователь; он же отвечает за наличие прав на просмотр. На снимках — открытые фильмы Blender Foundation.

## Почему Grain

| Возможность | Описание |
| --- | --- |
| **Нажали «Смотреть» — идёт** | Grain сравнивает раздачи по переводу, качеству, размеру и сидам, запускает лучшую и переходит на запасную, если она остановилась. |
| **Ваши источники** | Jackett, Prowlarr, дополнения Stremio и JacRed. Вставьте адрес — тип определится сам. |
| **Играет всё** | Плеер на VLC: MKV, HDR, внешние дорожки, субтитры, пропуск заставки, картинка в картинке, AirPlay, Chromecast. |
| **Без интернета** | Загружайте фильм, несколько серий или целые сезоны. Очередь продолжается сама. |
| **У каждого зрителя своё** | История, списки, переводы и аватар, который создаётся автоматически. |
| **Детский профиль** | Только фильмы и сериалы по возрасту, выход из профиля — по PIN. |
| **Одна библиотека на всех устройствах** | Сквозное шифрование, привязка по QR-коду, без регистрации. |
| **Легальные сервисы** | «Где посмотреть» показывает сервисы в вашей стране. |
| **Без рекламы и слежки** | Ни аналитики, ни регистрации. |

## Снимки

<div align="center">
<img src="docs/images/title-ru.webp" width="200" alt="Фильм">
<img src="docs/images/sources-ru.webp" width="200" alt="Источники">
<img src="docs/images/downloads-ru.webp" width="200" alt="Загрузки">
<img src="docs/images/viewers-ru.webp" width="200" alt="Зрители">
</div>

## Быстрый старт

**1. Установите**

| Устройство | Файл | Как |
| --- | --- | --- |
| iPhone, iPad | [`Grain.ipa`](../../releases/latest) | AltStore, SideStore или Sideloadly. [Инструкция](docs/ru/install.md#iphone-и-ipad) |
| Mac | [`Grain-mac.zip`](../../releases/latest) | Распакуйте и переместите в «Программы». [Инструкция](docs/ru/install.md#mac) |

**2. Добавьте источник**

Откройте **Настройки → Источники**, вставьте адрес и нажмите **Добавить**.

| Источник | Адрес | Ключ |
| --- | --- | --- |
| [Jackett](docs/ru/sources.md#jackett) | `http://192.168.1.10:9117` | API Key |
| [Prowlarr](docs/ru/sources.md#prowlarr) | `http://192.168.1.10:9696/1/api` | API Key |
| [Дополнение Stremio](docs/ru/sources.md#дополнения-stremio) | ссылка на `manifest.json` | — |
| [JacRed](docs/ru/sources.md#jacred) | адрес сервера | если закрыт |

Делаете это впервые? [Пошаговая инструкция](docs/ru/sources.md) займёт около пяти минут.

**3. Смотрите**

Откройте фильм или сериал и нажмите **Смотреть**. Перевод и качество можно задать самостоятельно: **Выбрать перевод и качество**.

## Документация

| Раздел | Содержание |
| --- | --- |
| [Установка](docs/ru/install.md) | iPhone, iPad, Mac, обновления, удаление |
| [Источники](docs/ru/sources.md) | Jackett, Prowlarr, Stremio, JacRed по шагам |
| [Настройки](docs/ru/settings.md) | Описание всех настроек, клавиши, ссылки |
| [Вопросы](docs/ru/faq.md) | Ничего не найдено, долгий запуск, VPN, синхронизация |
| [Сборка](docs/ru/build.md) | Сборка из исходников, релизы, структура |
| [Свои серверы](docs/ru/self-hosting.md) | Синхронизация и прокси TMDB |

## Конфиденциальность

- Нет учётных записей, аналитики и рекламы.
- Отчёт об ошибке уходит разработчику, только когда вы нажимаете «Отправить в Telegram». В нём нет ключей и паролей.
- История и списки хранятся на ваших устройствах. Синхронизация необязательна и шифруется ключом, который есть только у них.
- Ключи источников хранятся в связке ключей на iOS и в закрытом файле на Mac.
- Grain обращается к TMDB за каталогом, к добавленным источникам и к участникам раздач. Ваш IP-адрес виден участникам, как в любом торрент-клиенте.

## Участие

Новости, инструкции и помощь — в [Telegram](https://t.me/GrainAppHub). Сообщения об ошибках и запросы на слияние приветствуются. См. [CONTRIBUTING.md](CONTRIBUTING.md).

## Благодарности

- Сведения о фильмах: [TMDB](https://www.themoviedb.org). Продукт использует TMDB API, но не одобрен и не сертифицирован TMDB.
- Данные о легальных сервисах: [JustWatch](https://www.justwatch.com).
- [TorrServer](https://github.com/YouROK/TorrServer) (GPL-3.0) и [VLCKit](https://code.videolan.org/videolan/VLCKit) (LGPL-2.1).
- Снимки: [Sintel](https://durian.blender.org) и [Big Buck Bunny](https://peach.blender.org), © Blender Foundation, CC BY 3.0.

## Лицензия

[GPL-3.0](LICENSE)
