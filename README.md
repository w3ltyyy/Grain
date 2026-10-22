# Grain

Кинотеатр для iPhone, iPad и Mac: каталог, поиск раздач, встроенный
торрент-движок и плеер в одном приложении.

## Сборка

```bash
GrainKit/Frameworks/fetch.sh   # движок TorrServer и VLC для iPhone и Mac — в репозиторий не входят
xcodegen generate              # Grain.xcodeproj из project.yml
open Grain.xcodeproj
```

Готовые сборки:

```bash
scripts/build-ipa.sh           # build/Grain.ipa — iPhone и iPad
scripts/build-mac.sh           # build/Grain.app и build/Grain-mac.zip — Mac на Apple Silicon
```

### Grain для Mac

Отдельная цель `GrainMac`. Экраны и логика — те же, что на iPhone
(`App/Sources`, платформенные различия собраны в `Support/Platform.swift`),
своя только оболочка в `Mac/Sources`: окно с боковой панелью, меню,
плеер под мышь и клавиатуру, мини-плеер в углу окна.

- Движок на Mac — программа TorrServer внутри пакета приложения
  (`Contents/MacOS/torrserver`), а не библиотека: он запускается вместе с
  Grain, слушает только `127.0.0.1` и закрывается при выходе.
- Плеер — тот же VLC (`VLCKit-macOS.xcframework`), с тем же выбором
  озвучки, главами и пропуском заставки.
- Данные лежат в `~/Library/Application Support/Grain`.

Клавиши в плеере: пробел — пауза, ← → — 10 секунд (с Shift — минута),
↑ ↓ — громкость, F — на весь экран, M — звук, S — пропустить заставку,
N — следующая серия, Esc — выйти из полного экрана или свернуть.

Логика живёт в пакете `GrainKit` и тестируется без симулятора:

```bash
cd GrainKit && swift test
```
