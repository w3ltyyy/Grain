#!/bin/bash
# Скачивает бинарные фреймворки, которые не хранятся в репозитории.
#
#   TorrServerKit — встроенный торрент-движок (релизы TorrServer, ~200 МБ)
#   MobileVLCKit  — плеер, читающий MKV (VideoLAN, ~220 МБ без dSYM)
#   VLCKit-macOS  — тот же плеер для Mac (VideoLAN)
#   TorrServer-macOS — движок для Mac: на Mac он программа, а не библиотека
#                      (релизы TorrServer, ~60 МБ, Apple Silicon)
#
# Версии зафиксированы, чтобы сборка была воспроизводимой.
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TORRSERVER="${TORRSERVER_VERSION:-MatriX.145}"
VLC_FILE="MobileVLCKit-3.7.3-319ed2c0-79128878.tar.xz"
VLC_MAC_FILE="VLCKit-3.7.3-319ed2c0-79128878.tar.xz"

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

if [[ ! -d "${DIR}/VLCKit-macOS.xcframework" ]]; then
  echo "Качаю VLCKit для Mac…"
  curl -fSL --progress-bar -o "${DIR}/vlc-mac.tar.xz" \
    "https://download.videolan.org/pub/cocoapods/prod/${VLC_MAC_FILE}"
  mkdir -p "${DIR}/vlc-mac"
  tar -xJf "${DIR}/vlc-mac.tar.xz" -C "${DIR}/vlc-mac"
  mv "$(find "${DIR}/vlc-mac" -maxdepth 3 -name 'VLCKit.xcframework' -type d | head -1)" "${DIR}/VLCKit-macOS.xcframework"
  rm -rf "${DIR}/vlc-mac" "${DIR}/vlc-mac.tar.xz"
  find "${DIR}/VLCKit-macOS.xcframework" -name dSYMs -type d -prune -exec rm -rf {} +
  plist="${DIR}/VLCKit-macOS.xcframework/Info.plist"
  count=$(plutil -extract AvailableLibraries raw "${plist}")
  for ((i = 0; i < count; i++)); do
    /usr/libexec/PlistBuddy -c "Delete :AvailableLibraries:${i}:DebugSymbolsPath" "${plist}" 2>/dev/null || true
  done
fi

if [[ ! -x "${DIR}/TorrServer-macOS/torrserver" ]]; then
  echo "Качаю TorrServer для Mac ${TORRSERVER}…"
  mkdir -p "${DIR}/TorrServer-macOS"
  curl -fSL --progress-bar -o "${DIR}/TorrServer-macOS/torrserver" \
    "https://github.com/YouROK/TorrServer/releases/download/${TORRSERVER}/TorrServer-darwin-arm64"
  chmod +x "${DIR}/TorrServer-macOS/torrserver"
  xattr -d com.apple.quarantine "${DIR}/TorrServer-macOS/torrserver" 2>/dev/null || true
fi

echo "Готово."
