# Свои серверы

[← README](../../README.ru.md)

Оба сервиса необязательны. Адреса задаются в `App/Config/Secrets.xcconfig`; пустое значение выключает сервис.

```
GRAIN_SYNC_URL = https:/$()/sync.example.com/sync/v1/
GRAIN_CATALOG_PROXY = https:/$()/tmdb.example.com
GRAIN_UPDATE_REPOSITORY = your-name/your-repo
```

В файлах xcconfig `//` начинает комментарий, поэтому пишется `https:/$()/`.

## Сервер синхронизации

Небольшой сервис на Go с SQLite. Хранит только зашифрованные снимки: ключи не покидают устройства.

```bash
GRAIN_SERVER=root@example.com server/sync/deploy.sh
```

Скрипт собирает программу под Linux, загружает её и запускает сервис systemd `grain-sync` на `127.0.0.1:8095`. Наружу его публикует HTTPS-прокси, например Caddy:

```
sync.example.com {
    reverse_proxy 127.0.0.1:8095
}
```

## Прокси TMDB

Пересылает запросы в TMDB без изменений. Используется, только когда TMDB недоступен напрямую.

```
tmdb.example.com {
    handle /3/* {
        reverse_proxy https://api.themoviedb.org {
            header_up Host api.themoviedb.org
        }
    }
    handle /t/p/* {
        reverse_proxy https://image.tmdb.org {
            header_up Host image.tmdb.org
        }
    }
}
```

## Обновления на Mac

Grain для Mac проверяет последний релиз `GRAIN_UPDATE_REPOSITORY` и файл `Grain-mac.zip` в нём. Тег версии (`vX.Y`) запускает сборку в GitHub Actions; для неё нужен секрет репозитория `TMDB_TOKEN`.
