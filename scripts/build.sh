#!/bin/bash
# Сборка для себя: Mac и iPhone, ничего не публикует.
#
#   scripts/build.sh            Mac и IPA
#   scripts/build.sh --mac      только Mac
#   scripts/build.sh --ipa      только IPA
#   scripts/build.sh --open     собрать и показать в Finder
#
# Результат — в build/: Grain.app, Grain-mac.zip, Grain.ipa. Ни релиза на
# GitHub, ни файлов на сервере, ни объявления в канале. Версия — как в
# проекте. Выпуск для всех — только scripts/release.sh.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT}"

MAC=1
IPA=1
OPEN=0
for arg in "$@"; do
  case "$arg" in
    --mac) IPA=0 ;;
    --ipa) MAC=0 ;;
    --open) OPEN=1 ;;
    -h|--help) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "✗ Не знаю «$arg». Справка: scripts/build.sh --help" >&2; exit 1 ;;
  esac
done

# Номер сборки — по числу коммитов, как у выпуска.
COMMITS="$(git rev-list --count HEAD)"
export CURRENT_PROJECT_VERSION="${COMMITS}"
unset MARKETING_VERSION

START=$(date +%s)
echo "▸ Сборка для себя (коммит $(git rev-parse --short HEAD)$(git diff --quiet || echo ", есть незакоммиченное"))"

[[ $MAC -eq 1 ]] && scripts/build-mac.sh
[[ $IPA -eq 1 ]] && scripts/build-ipa.sh

echo
echo "✓ Готово за $(( $(date +%s) - START )) с. Ничего не опубликовано."
[[ $MAC -eq 1 ]] && echo "  Mac:    build/Grain.app · build/Grain-mac.zip"
[[ $IPA -eq 1 ]] && echo "  iPhone: build/Grain.ipa — поставить через Sideloadly, AltStore или SideStore"
[[ $OPEN -eq 1 ]] && open -R "build/$([[ $MAC -eq 1 ]] && echo Grain.app || echo Grain.ipa)"
exit 0
