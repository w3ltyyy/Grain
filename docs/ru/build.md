# Сборка

[← README](../../README.ru.md)

## Что нужно

- macOS с Xcode 26 или новее
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`
- `ldid` для сборки IPA: `brew install ldid`
- Бесплатный токен чтения TMDB (v4): themoviedb.org → Настройки → API

## Шаги

```bash
git clone https://github.com/w3ltyyy/grain-app.git
cd grain-app
GrainKit/Frameworks/fetch.sh
cp App/Config/Secrets.example.xcconfig App/Config/Secrets.xcconfig
```

Впишите токен в `App/Config/Secrets.xcconfig`, затем:

```bash
xcodegen generate
open Grain.xcodeproj
```

Схемы: **Grain** — iPhone и iPad, **GrainMac** — Mac. Отладочная сборка для Mac хранит данные отдельно и не затрагивает установленное приложение.

## Готовые сборки

```bash
scripts/build-ipa.sh
scripts/build-mac.sh
```

Результат — в `build/`. Внутри находится ваш токен TMDB.

## Тесты

```bash
cd GrainKit && swift test
cd server/sync && go test ./...
```

## Релизы

Отправьте тег `vX.Y`: GitHub Actions прогонит тесты, соберёт оба приложения и опубликует релиз. Репозиторию нужен секрет `TMDB_TOKEN`:

```bash
gh secret set TMDB_TOKEN
```

## Структура

| Путь | Содержимое |
| --- | --- |
| `App` | Экраны и логика, общие для iPhone и Mac |
| `Mac` | Окно, меню, плеер и обновления для Mac |
| `Widget`, `Shared` | Виджеты, общий с ними код и переводы |
| `GrainKit` | Пакет: разбор раздач, источники, клиент движка, каталог, плеер, дизайн-система |
| `server/sync` | Сервер синхронизации на Go |
| `docs` | Документация |

## Переводы

Строки — в `Shared/Localizable.xcstrings`. Ключи на русском; добавьте язык в Xcode и переведите.
