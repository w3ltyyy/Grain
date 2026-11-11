#!/bin/bash
# Собирает неподписанную IPA для установки через SideStore, AltStore
# или Sideloadly — они переподпишут её своим Apple ID.
#
#   scripts/build-ipa.sh          -> build/Grain.ipa
#
# Сборка релизная, только arm64. Отладочный прокси для симулятора в неё
# не попадает. Внутри — ключ TMDB из App/Config/Secrets.xcconfig, поэтому
# выкладывать такую IPA публично не стоит.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DERIVED="${TMPDIR:-/tmp}/grain-ipa-build"
OUT="${ROOT}/build"

cd "${ROOT}"
GrainKit/Frameworks/fetch.sh
xcodegen generate --quiet

echo "Собираю…"
xcodebuild -project Grain.xcodeproj -scheme Grain -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "${DERIVED}" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  ${MARKETING_VERSION:+MARKETING_VERSION=$MARKETING_VERSION} \
  ${CURRENT_PROJECT_VERSION:+CURRENT_PROJECT_VERSION=$CURRENT_PROJECT_VERSION} \
  build -quiet

APP="${DERIVED}/Build/Products/Release-iphoneos/Grain.app"
STAGE="${OUT}/ipa"
rm -rf "${STAGE}" "${OUT}/Grain.ipa"
mkdir -p "${STAGE}/Payload"
cp -R "${APP}" "${STAGE}/Payload/"

# 32-битные слайсы VLC iOS 18 не запустит — только лишний вес.
VLC="${STAGE}/Payload/Grain.app/Frameworks/MobileVLCKit.framework/MobileVLCKit"
if lipo -info "${VLC}" | grep -q armv7; then
  lipo "${VLC}" -thin arm64 -output "${VLC}.arm64"
  mv "${VLC}.arm64" "${VLC}"
fi

# Подпись без сертификата — только чтобы вшить права на группу
# приложений: без неё у виджета нет общей с приложением папки. SideStore
# и AltStore читают права из подписи и переносят в свою.
# codesign при подписи без сертификата права выбрасывает, ldid — нет.
BUNDLE="${STAGE}/Payload/Grain.app"
ldid -S"${ROOT}/Widget/GrainWidget.entitlements" "${BUNDLE}/PlugIns/GrainWidget.appex/GrainWidget"
ldid -S"${ROOT}/App/Grain.entitlements" "${BUNDLE}/Grain"

(cd "${STAGE}" && zip -qry ../Grain.ipa Payload)
rm -rf "${STAGE}" "${DERIVED}"

VERSION=$(plutil -extract CFBundleShortVersionString raw "${APP}/Info.plist" 2>/dev/null || echo "?")
echo "Готово: ${OUT}/Grain.ipa ($(du -h "${OUT}/Grain.ipa" | cut -f1))"
