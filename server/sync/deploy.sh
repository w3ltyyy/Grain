#!/bin/bash
# Собирает сервер синхронизации под Linux и выкладывает на сервер по SSH.
#
#   GRAIN_SERVER=root@example.com server/sync/deploy.sh
#
# Сервис: /opt/grain-sync/grain-sync, база: /var/lib/grain-sync/sync.db,
# наружу — через обратный прокси с HTTPS (см. docs/ru/self-hosting.md).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
HOST="${GRAIN_SERVER:?Укажите сервер: GRAIN_SERVER=root@example.com}"

go vet ./...
go test -count=1 ./...
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags="-s -w" -o build/grain-sync .

ssh "$HOST" 'mkdir -p /opt/grain-sync'
scp -q build/grain-sync "$HOST:/opt/grain-sync/grain-sync.new"
scp -q deploy/grain-sync.service "$HOST:/etc/systemd/system/grain-sync.service"
ssh "$HOST" 'set -e
  chmod 755 /opt/grain-sync/grain-sync.new
  mv /opt/grain-sync/grain-sync.new /opt/grain-sync/grain-sync
  systemctl daemon-reload
  systemctl enable --quiet grain-sync
  systemctl restart grain-sync
  sleep 1
  systemctl is-active grain-sync
  curl -fsS http://127.0.0.1:8095/sync/v1/health'
echo
echo "✓ Сервер синхронизации обновлён"
