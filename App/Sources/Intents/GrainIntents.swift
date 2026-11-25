import AppIntents
import GrainMetadata

/// «Продолжи „Острые козырьки“»: открывает Grain и запускает с места, где
/// остановились. Без названия — последнее, что смотрели.
struct ContinueWatchingIntent: AppIntent {
    static let title: LocalizedStringResource = "Продолжить просмотр"
    static let description = IntentDescription("Запускает фильм или сериал с того места, где вы остановились.")
    static let openAppWhenRun = true

    @Parameter(title: "Фильм или сериал")
    var target: TitleEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Продолжить \(\.$target)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let model = AppModel.current else { return .result() }
        if let target {
            // Ещё не начато — открывается карточка.
            if !model.resume(titleKey: target.id), let item = await model.summary(forKey: target.id) {
                model.open(.title(item))
            }
        } else if !model.resume() {
            model.selectedTab = "home"
        }
        return .result()
    }
}

struct OpenTitleIntent: OpenIntent {
    static let title: LocalizedStringResource = "Открыть фильм или сериал"
    static let description = IntentDescription("Открывает карточку в Grain.")
    static let openAppWhenRun = true

    @Parameter(title: "Фильм или сериал")
    var target: TitleEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Открыть \(\.$target)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let model = AppModel.current, let item = await model.summary(forKey: target.id) {
            model.open(.title(item))
        }
        return .result()
    }
}

/// Откладывает, не открывая приложение.
struct AddToWatchlistIntent: AppIntent {
    static let title: LocalizedStringResource = "Добавить в «Буду смотреть»"
    static let description = IntentDescription("Откладывает фильм или сериал.")

    @Parameter(title: "Фильм или сериал")
    var target: TitleEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Добавить \(\.$target) в «Буду смотреть»")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let model = AppModel.current, let item = await model.summary(forKey: target.id) else {
            return .result(dialog: "Не удалось найти «\(target.title)».")
        }
        if model.isInWatchlist(item) { return .result(dialog: "«\(item.title)» уже в списке.") }
        model.toggleWatchlist(item)
        return .result(dialog: "«\(item.title)» — в списке «Буду смотреть».")
    }
}

struct SearchGrainIntent: AppIntent {
    static let title: LocalizedStringResource = "Найти в Grain"
    static let description = IntentDescription("Открывает поиск по каталогу.")
    static let openAppWhenRun = true

    @Parameter(title: "Запрос", requestValueDialog: "Что найти?")
    var text: String

    static var parameterSummary: some ParameterSummary {
        Summary("Найти \(\.$text)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.current?.search(for: text)
        return .result()
    }
}

/// Фразы Siri и готовые команды.
struct GrainShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ContinueWatchingIntent(),
            phrases: [
                "Продолжи просмотр в \(.applicationName)",
                "Продолжи \(\.$target) в \(.applicationName)",
                "Включи \(\.$target) в \(.applicationName)",
            ],
            shortTitle: "Продолжить просмотр",
            systemImageName: "play.fill"
        )
        AppShortcut(
            intent: SearchGrainIntent(),
            phrases: ["Найди в \(.applicationName)", "Поиск в \(.applicationName)"],
            shortTitle: "Поиск",
            systemImageName: "magnifyingglass"
        )
        AppShortcut(
            intent: AddToWatchlistIntent(),
            phrases: ["Добавь в список \(.applicationName)", "Отложи фильм в \(.applicationName)"],
            shortTitle: "Буду смотреть",
            systemImageName: "plus"
        )
        AppShortcut(
            intent: OpenTitleIntent(),
            phrases: ["Открой \(\.$target) в \(.applicationName)"],
            shortTitle: "Открыть",
            systemImageName: "film"
        )
    }
}
