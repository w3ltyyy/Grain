#!/bin/bash
# Скачивает бинарные фреймворки, которые не хранятся в репозитории.
#
#   TorrServerKit — встроенный торрент-движок (релизы TorrServer, ~200 МБ)
#   MobileVLCKit  — плеер, читающий MKV (VideoLAN, ~220 МБ без dSYM)
#
# Версии зафиксированы, чтобы сборка была воспроизводимой.
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TORRSERVER="${TORRSERVER_VERSION:-MatriX.145}"
VLC_FILE="MobileVLCKit-3.7.3-319ed2c0-79128878.tar.xz"

if [[ ! -d "${DIR}/TorrServerKit.xcframework" ]]; then
  echo "Качаю TorrServerKit ${TORRSERVER}…"
  curl -fSL --progress-bar -o "${DIR}/ts.zip" \
    "https://github.com/YouROK/TorrServer/releases/download/${TORRSERVER}/TorrServer-ios-TorrServerKit.xcframework.zip"
  unzip -q -o "${DIR}/ts.zip" -d "${DIR}"
  rm -f "${DIR}/ts.zip"
fi

if [[ ! -d "${DIR}/MobileVLCKit.xcframework" ]]; then
  echo "Качаю MobileVLCKit…"
  curl -fSL --progress-bar -o "${DIR}/vlc.tar.xz" \
    "https://download.videolan.org/pub/cocoapods/prod/${VLC_FILE}"
  tar -xJf "${DIR}/vlc.tar.xz" -C "${DIR}" --strip-components=1 "MobileVLCKit-binary/MobileVLCKit.xcframework"
  rm -f "${DIR}/vlc.tar.xz"
  # Отладочные символы занимают сотни мегабайт и для сборки не нужны.
  # Вместе с ними убираются и ссылки на них, иначе Xcode откажется собирать.
  find "${DIR}/MobileVLCKit.xcframework" -name dSYMs -type d -prune -exec rm -rf {} +
  plist="${DIR}/MobileVLCKit.xcframework/Info.plist"
  count=$(plutil -extract AvailableLibraries raw "${plist}")
  for ((i = 0; i < count; i++)); do
    /usr/libexec/PlistBuddy -c "Delete :AvailableLibraries:${i}:DebugSymbolsPath" "${plist}" 2>/dev/null || true
  done
fi

echo "Готово."
