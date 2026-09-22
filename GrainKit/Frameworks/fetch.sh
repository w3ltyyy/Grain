#!/bin/bash
# Скачивает TorrServerKit.xcframework из релизов TorrServer.
#
# В репозитории его нет: 200 МБ распакованного бинарника, из которых
# 138 МБ — симуляторный слайс. Версия зафиксирована, чтобы сборка была
# воспроизводимой.
set -euo pipefail

VERSION="${1:-MatriX.145}"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
URL="https://github.com/YouROK/TorrServer/releases/download/${VERSION}/TorrServer-ios-TorrServerKit.xcframework.zip"

if [[ -d "${DIR}/TorrServerKit.xcframework" ]]; then
  echo "Уже на месте: ${DIR}/TorrServerKit.xcframework"
  exit 0
fi

echo "Качаю ${VERSION}…"
curl -fSL --progress-bar -o "${DIR}/ts.zip" "${URL}"
unzip -q -o "${DIR}/ts.zip" -d "${DIR}"
rm -f "${DIR}/ts.zip"
echo "Готово: ${DIR}/TorrServerKit.xcframework"
