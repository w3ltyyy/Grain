# Grain

Кинотеатр для iPhone, iPad и Mac: каталог, поиск раздач, встроенный
торрент-движок и плеер в одном приложении.

## Сборка

```bash
GrainKit/Frameworks/fetch.sh   # движок TorrServer, 200 МБ, в репозиторий не входит
xcodegen generate              # Grain.xcodeproj из project.yml
open Grain.xcodeproj
```

Логика живёт в пакете `GrainKit` и тестируется без симулятора:

```bash
cd GrainKit && swift test
```
