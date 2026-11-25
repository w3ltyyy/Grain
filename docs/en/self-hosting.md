# Self-hosting

[← README](../../README.md)

Both services are optional. Addresses are set in `App/Config/Secrets.xcconfig`; an empty value turns the service off.

```
GRAIN_SYNC_URL = https:/$()/sync.example.com/sync/v1/
GRAIN_CATALOG_PROXY = https:/$()/tmdb.example.com
GRAIN_UPDATE_REPOSITORY = your-name/your-repo
```

In xcconfig files `//` starts a comment, so write `https:/$()/`.

## Sync server

A small Go service with SQLite. It stores encrypted snapshots only: keys never leave the devices.

```bash
GRAIN_SERVER=root@example.com server/sync/deploy.sh
```

The script builds a Linux binary, uploads it, and starts the `grain-sync` systemd service on `127.0.0.1:8095`. Publish it over HTTPS, for example with Caddy:

```
sync.example.com {
    reverse_proxy 127.0.0.1:8095
}
```

## TMDB proxy

Forwards requests to TMDB unchanged. Used only when TMDB is unreachable directly.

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

## Updates on Mac

Grain for Mac checks the latest release of `GRAIN_UPDATE_REPOSITORY` for a `Grain-mac.zip` asset. Tag a version (`vX.Y`) to build it with GitHub Actions; the workflow needs a `TMDB_TOKEN` repository secret.
