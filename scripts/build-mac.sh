#!/bin/bash
# Собирает Grain для Mac.
#
#   scripts/build-mac.sh          -> build/Grain.app и build/Grain-mac.zip
#
# Сборка релизная, для Apple Silicon: движок TorrServer под Mac выходит
# готовой программой только под arm64. Подпись — без сертификата: на
# своём Mac приложение открывается сразу, а скачанное с чужого компьютера
# macOS попросит разрешить в «Конфиденциальность и безопасность». Внутри —
# ключ TMDB из App/Config/Secrets.xcconfig, поэтому выкладывать сборку
# публично не стоит.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DERIVED="${TMPDIR:-/tmp}/grain-mac-build"
OUT="${ROOT}/build"

cd "${ROOT}"
GrainKit/Frameworks/fetch.sh
xcodegen generate --quiet

echo "Собираю…"
xcodebuild -project Grain.xcodeproj -scheme GrainMac -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath "${DERIVED}" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
  ${MARKETING_VERSION:+MARKETING_VERSION=$MARKETING_VERSION} \
  ${CURRENT_PROJECT_VERSION:+CURRENT_PROJECT_VERSION=$CURRENT_PROJECT_VERSION} \
  build -quiet

APP="${DERIVED}/Build/Products/Release/Grain.app"
rm -rf "${OUT}/Grain.app" "${OUT}/Grain-mac.zip"
mkdir -p "${OUT}"
cp -R "${APP}" "${OUT}/Grain.app"

# Отладочные символы плеера в приложении не нужны — сотни мегабайт.
find "${OUT}/Grain.app" -name "*.dSYM" -prune -exec rm -rf {} +

# Подпись целиком, вместе с VLC и движком: macOS проверяет каждую часть.
codesign --force --deep --sign - "${OUT}/Grain.app"
# У виджета — своя песочница и права: общая подпись их стирает, поэтому он
# подписывается отдельно, а приложение — ещё раз поверх.
codesign --force --sign - --entitlements Widget/GrainWidgetMac.entitlements \
  "${OUT}/Grain.app/Contents/PlugIns/GrainWidget.appex"
codesign --force --sign - "${OUT}/Grain.app"
codesign --verify --deep --strict "${OUT}/Grain.app"

(cd "${OUT}" && ditto -c -k --keepParent Grain.app Grain-mac.zip)
echo "Готово: ${OUT}/Grain.app, ${OUT}/Grain-mac.zip ($(du -h "${OUT}/Grain-mac.zip" | cut -f1))"
