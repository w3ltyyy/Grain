import SwiftUI
import Network
import GrainCore
import GrainIndexers
import GrainTorrent
import GrainMetadata
import GrainLibrary
import GrainPlayer

/// Общее состояние приложения: индексатор, движок, предпочтения.
@MainActor
@Observable
final class AppModel {

    /// Экран во всё окно (подготовка) просит убрать нижнюю панель Mac.
    var hidesDock = false
    /// Сколько панелей, вырастающих из кнопок, открыто: под ними нижняя
    /// панель Mac тоже уходит — иначе ложится поверх.
    var openPanels = 0
    var dockHidden: Bool { hidesDock || openPanels > 0 }

    static let defaultIndexerAddress = "https://tracker.example"
    /// Публичные серверы JacRed — запасные к адресу из настроек.
    static let publicIndexers = ["https://tracker.example", "https://tracker.example"]
    /// Какой сервер JacRed ответил последним.
    private let indexerRoute = IndexerRoute()

    /// Адрес индексатора держится в настройках, а не в коде: такие
    /// сервисы переезжают, и смена домена не должна требовать сборки.
    var indexerAddress: String {
        didSet { UserDefaults.standard.set(indexerAddress, forKey: Keys.indexerAddress) }
    }

    var indexerKey: String {
        didSet { Keychain.set(indexerKey, for: Keys.indexerKey) }
    }

    var preferences: RankingPreferences {
        didSet { save(preferences) }
    }

    /// Каталог. Токен приходит из `App/Config/Secrets.xcconfig` через
    /// Info.plist и в исходниках не лежит.
    let catalog: TMDBClient
    /// Картинки — по тому же пути, что каталог: напрямую, через свой
    /// прокси или зеркало. Путь сменился — лента перерисуется с новыми адресами.
    private(set) var images: TMDBImages
    /// Загрузки для просмотра без интернета.
    let downloads = DownloadManager()
    /// «Для вас» — лента рекомендаций по вкусу зрителя.
    let recommendations = RecommendationsStore()
    /// Вкладка «Загрузки» появляется с первой загрузкой: пустая вкладка
    /// в панели — лишний шум.
    var showsDownloadsTab = false
    /// Иконка загрузки, летящая с кнопки в панель вкладок.
    private(set) var flight: DownloadFlight?
    /// Сколько раз иконка долетела — повод для отклика и волны в панели.
    private(set) var landings = 0

    // MARK: - Профили

    /// Все зрители и тот, кто смотрит сейчас.
    private(set) var profiles: [ViewerProfile] = ProfileStorage.loadList()
    private(set) var activeProfile: String = ProfileStorage.active

    var currentProfile: ViewerProfile {
        profiles.first { $0.id == activeProfile } ?? profiles[0]
    }

    /// Переключиться на другого зрителя: его история, список и озвучки.
    func switchProfile(to id: String) {
        guard id != activeProfile, profiles.contains(where: { $0.id == id }) else { return }
        // Фильм прежнего зрителя закрывается: иначе его позиция записалась
        // бы в историю нового.
        if player.isActive { player.close() }
        sync.schedule(after: .seconds(1))
        activeProfile = id
        ProfileStorage.active = id
        loadLibrary()
        profilePath = []
        WidgetPublisher.publish(model: self)
    }

    @discardableResult
    func addProfile(named name: String) -> ViewerProfile {
        let used = Set(profiles.map(\.tint))
        let tint = (0..<ViewerProfile.palette.count).first { !used.contains($0) } ?? profiles.count
        let profile = ViewerProfile(id: UUID().uuidString.prefix(8).lowercased(), name: name, tint: tint)
        profiles.append(profile)
        ProfileStorage.saveList(profiles)
        sync.schedule()
        return profile
    }

    func renameProfile(_ id: String, to name: String) {
        guard let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        profiles[index].name = name.trimmingCharacters(in: .whitespaces).isEmpty ? "Зритель" : name
        profiles[index].renamedAt = Date()
        ProfileStorage.saveList(profiles)
        sync.schedule()
    }

    func recolorProfile(_ id: String, to tint: Int) {
        guard let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        profiles[index].tint = tint
        profiles[index].renamedAt = Date()
        ProfileStorage.saveList(profiles)
        sync.schedule()
    }

    /// Удаляется только не основной и не тот, кто смотрит сейчас.
    func deleteProfile(_ id: String) {
        guard id != ViewerProfile.main, id != activeProfile else { return }
        profiles.removeAll { $0.id == id }
        ProfileStorage.saveList(profiles)
        ProfileStorage.erase(id)
        ProfileStorage.deleted[id] = Date()
        sync.schedule()
    }

    /// Зрителей удалили на другом устройстве — удаляем и здесь. Смотрит
    /// сейчас удалённый — возвращаемся к основному.
    func absorbDeletedProfiles(_ deleted: [String: Date]) {
        var known = ProfileStorage.deleted
        known.merge(deleted) { max($0, $1) }
        ProfileStorage.deleted = known
        for id in known.keys where id != ViewerProfile.main && profiles.contains(where: { $0.id == id }) {
            if id == activeProfile { switchProfile(to: ViewerProfile.main) }
            profiles.removeAll { $0.id == id }
            ProfileStorage.erase(id)
        }
        ProfileStorage.saveList(profiles)
    }

    // MARK: - Знакомство

    /// Жанры, которые зритель выбрал при знакомстве.
    var startingGenres: [Int] {
        get { ProfileStorage.load([Int].self, key: "startingGenres", for: activeProfile) ?? [] }
        set { ProfileStorage.store(newValue, key: "startingGenres", for: activeProfile) }
    }

    /// Показать знакомство: зритель новый — ни истории, ни списка, и
    /// знакомства ещё не было.
    var needsOnboarding: Bool {
        guard !UserDefaults.standard.bool(forKey: ProfileStorage.key("onboarded", for: activeProfile)) else { return false }
        return history.entries.isEmpty && watchlist.entries.isEmpty
    }

    /// Знакомство пройдено (или пропущено): жанры — во вкус рекомендаций,
    /// озвучка — во вкус автовыбора.
    func finishOnboarding(genres: [Int], voiceKey: String?) {
        UserDefaults.standard.set(true, forKey: ProfileStorage.key("onboarded", for: activeProfile))
        startingGenres = genres
        if let voiceKey { memory.prefer(voiceKey) }
        onboardingRevision += 1
    }

    /// Меняется, когда знакомство закрыто, — чтобы экран его убрал.
    private(set) var onboardingRevision = 0

    /// Загружает библиотеку активного зрителя — при запуске и при смене.
    private func loadLibrary() {
        let id = activeProfile
        history = Self.loadHistory(for: id)
        watchlist = ProfileStorage.load(Watchlist.self, key: "watchlist", for: id) ?? Watchlist()
        suppressMemorySync = true
        memory = ChoiceMemory.load(for: id)
        suppressMemorySync = false
        removed = ProfileStorage.load(Removals.self, key: "syncRemovals", for: id) ?? Removals()
    }

    var memory = ChoiceMemory.load(for: ProfileStorage.active) {
        didSet {
            memory.save(for: activeProfile)
            if !suppressMemorySync { sync.schedule() }
        }
    }

    /// Синхронизация с другими устройствами через папку в iCloud Drive.
    let sync = LibrarySync()

    /// Что и когда удаляли — чтобы удаление дошло до других устройств, а
    /// не вернулось оттуда обратно.
    private var removed = ProfileStorage.load(Removals.self, key: "syncRemovals", for: ProfileStorage.active) ?? Removals() {
        didSet { ProfileStorage.store(removed, key: "syncRemovals", for: activeProfile) }
    }

    struct Removals: Codable {
        var history: [String: Date] = [:]
        var watchlist: [String: Date] = [:]

        /// Старше трёх месяцев — уже разошлось по всем устройствам.
        mutating func prune(now: Date = Date()) {
            let horizon = now.addingTimeInterval(-90 * 86_400)
            history = history.filter { $0.value > horizon }
            watchlist = watchlist.filter { $0.value > horizon }
        }
    }

    /// История просмотра — основа «Продолжить». Лежит файлом в
    /// Application Support, а не в UserDefaults: записей сотни, и каждая
    /// несёт раздачу целиком.
    private(set) var history: WatchHistory = AppModel.loadHistory(for: ProfileStorage.active)

    func record(_ progress: WatchProgress) {
        history.record(progress)
        saveHistory()
        WidgetPublisher.publish(model: self)
        // Начатое — уже не «буду смотреть», а «смотрю».
        if watchlist.items.contains(where: { "\($0.kind.rawValue):\($0.id)" == progress.titleKey }) {
            watchlist.removeStarted(titleKey: progress.titleKey)
            removed.watchlist[progress.titleKey] = Date()
            saveWatchlist()
        }
        sync.schedule(after: .seconds(20))
    }

    // MARK: - Синхронизация

    /// Библиотеки всех зрителей — для файла синхронизации. Активный — из
    /// памяти, остальные — с диска.
    var syncProfiles: [String: LibrarySync.Profile] {
        var result: [String: LibrarySync.Profile] = [:]
        for profile in profiles {
            if profile.id == activeProfile {
                result[profile.id] = LibrarySync.Profile(
                    name: profile.name, tint: profile.tint, renamedAt: profile.renamedAt,
                    history: history, watchlist: watchlist, memory: memory,
                    removedHistory: removed.history, removedWatchlist: removed.watchlist
                )
            } else {
                let stored = ProfileStorage.load(Removals.self, key: "syncRemovals", for: profile.id) ?? Removals()
                result[profile.id] = LibrarySync.Profile(
                    name: profile.name, tint: profile.tint, renamedAt: profile.renamedAt,
                    history: Self.loadHistory(for: profile.id),
                    watchlist: ProfileStorage.load(Watchlist.self, key: "watchlist", for: profile.id) ?? Watchlist(),
                    memory: ChoiceMemory.load(for: profile.id),
                    removedHistory: stored.history, removedWatchlist: stored.watchlist
                )
            }
        }
        return result
    }

    /// Библиотеки с другого устройства вливаются в свои. Зритель, которого
    /// здесь ещё нет, появляется.
    func absorb(_ others: [String: LibrarySync.Profile]) {
        let deleted = ProfileStorage.deleted
        for (id, other) in others where deleted[id] == nil {
            if let index = profiles.firstIndex(where: { $0.id == id }) {
                // Имя и цвет — того, кто менял их позже: переименование на
                // одном устройстве доходит до остальных.
                // Имя по умолчанию («Зритель» на только что поставленном
                // устройстве) уступает настоящему всегда, даже без даты.
                let local = profiles[index]
                let localIsDefault = local.renamedAt == nil && (local.name == "Зритель" || local.name.isEmpty)
                let remoteIsReal = other.name.map { $0 != "Зритель" && !$0.isEmpty } ?? false
                if let renamed = other.renamedAt, renamed > (local.renamedAt ?? .distantPast) {
                    if let name = other.name { profiles[index].name = name }
                    if let tint = other.tint { profiles[index].tint = tint }
                    profiles[index].renamedAt = renamed
                    ProfileStorage.saveList(profiles)
                } else if localIsDefault, remoteIsReal, let name = other.name {
                    profiles[index].name = name
                    if let tint = other.tint { profiles[index].tint = tint }
                    profiles[index].renamedAt = other.renamedAt
                    ProfileStorage.saveList(profiles)
                }
            } else {
                profiles.append(ViewerProfile(id: id, name: other.name ?? "Зритель", tint: other.tint ?? profiles.count,
                                              renamedAt: other.renamedAt))
                ProfileStorage.saveList(profiles)
            }
            if id == activeProfile {
                absorbActive(other)
            } else {
                absorbStored(other, into: id)
            }
        }
        WidgetPublisher.publish(model: self)
    }

    private func absorbActive(_ other: LibrarySync.Profile) {
        var merged = removed
        merged.history.merge(other.removedHistory) { max($0, $1) }
        merged.watchlist.merge(other.removedWatchlist) { max($0, $1) }
        merged.prune()
        removed = merged

        var history = self.history
        history.merge(other.history, removed: merged.history)
        self.history = history
        saveHistory()

        var watchlist = self.watchlist
        watchlist.merge(other.watchlist, removed: merged.watchlist)
        if watchlist != self.watchlist {
            self.watchlist = watchlist
            saveWatchlist()
        }

        var memory = self.memory
        memory.merge(other.memory)
        // Мимо синхронизации: иначе слияние само запускало бы новую.
        if memory != self.memory { memoryWithoutSync = memory }
    }

    private func absorbStored(_ other: LibrarySync.Profile, into id: String) {
        var removed = ProfileStorage.load(Removals.self, key: "syncRemovals", for: id) ?? Removals()
        removed.history.merge(other.removedHistory) { max($0, $1) }
        removed.watchlist.merge(other.removedWatchlist) { max($0, $1) }
        removed.prune()
        ProfileStorage.store(removed, key: "syncRemovals", for: id)

        var history = Self.loadHistory(for: id)
        history.merge(other.history, removed: removed.history)
        Self.saveHistory(history, for: id)

        var watchlist = ProfileStorage.load(Watchlist.self, key: "watchlist", for: id) ?? Watchlist()
        watchlist.merge(other.watchlist, removed: removed.watchlist)
        ProfileStorage.store(watchlist, key: "watchlist", for: id)

        var memory = ChoiceMemory.load(for: id)
        memory.merge(other.memory)
        memory.save(for: id)
    }

    private var memoryWithoutSync: ChoiceMemory {
        get { memory }
        set {
            suppressMemorySync = true
            memory = newValue
            suppressMemorySync = false
        }
    }
    @ObservationIgnored private var suppressMemorySync = false

    // MARK: - Плеер

    /// Плеер один на всё приложение — сворачивается и живёт над экранами.
    let player = PlayerCenter()
    /// Магнит, открытый из браузера или мессенджера.
    var openedMagnet: TorrentCandidate?
    /// Выбранная вкладка — чтобы уведомление или виджет могли открыть главную.
    var selectedTab = "home"
    /// Куда перейти на главной: карточка из уведомления или «Продолжить» из виджета.
    var pendingRoute: Route?
    /// Почему не удалось приготовить следующую серию — для плеера.
    var nextFailure: String?
    /// Экраны, открытые в профиле, — переживают перекраску интерфейса.
    var profilePath: [Route] = []
    /// Меняется при смене акцентного цвета — интерфейс пересобирается.
    private(set) var themeRevision = 0

    func selectTheme(_ theme: AccentTheme) {
        guard theme != AccentTheme.current else { return }
        AccentTheme.select(theme)
        themeRevision += 1
        WidgetPublisher.publish(model: self)
    }

    func open(_ route: Route) {
        player.minimize()
        selectedTab = "home"
        pendingRoute = route
    }

    /// Приглашение связать устройства из ссылки — ждёт подтверждения.
    var pendingPairing: PendingPairing?

    /// Ссылка `grain://continue?key=tv:123` из виджета «Продолжить просмотр».
    func handle(_ url: URL) -> Bool {
        guard url.scheme == "grain" else { return false }
        if url.host == "pair" {
            if let (space, name) = SyncSpace.fromPairingLink(url), space != sync.space {
                pendingPairing = PendingPairing(space: space, deviceName: name)
            }
            return true
        }
        if url.host == "title" || url.host == "watch" {
            openCatalogLink(url)
            return true
        }
        let key = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "key" }?.value
        guard let key, let progress = history.latest(titleKey: key) else {
            selectedTab = "home"
            return true
        }
        if progress.resumePosition != nil {
            open(.preparation(WatchSession(
                item: progress.item, candidate: progress.candidate,
                target: progress.season.flatMap { s in progress.episode.map { EpisodeTarget(season: s, episode: $0) } },
                voice: progress.voice
            )))
        } else if let item = progress.item {
            open(.title(item))
        }
        return true
    }

    /// Ссылка на фильм или серию: `grain://title?kind=movie&id=27205` —
    /// карточка, `grain://watch?kind=tv&id=1396&s=3&e=7` — сразу к просмотру.
    /// Ими удобно делиться, и по ним же приложение проверяется без касаний.
    private func openCatalogLink(_ url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in items.first { $0.name == name }?.value }
        guard let kind = value("kind").flatMap(MediaKind.init(rawValue:)),
              let id = value("id").flatMap(Int.init) else { return }
        // Сразу к просмотру — только в отладке: в релизе любая страница
        // могла бы ссылкой начать скачивание раздачи без вопроса.
        #if DEBUG
        let watch = url.host == "watch"
        #else
        let watch = false
        #endif
        let target = value("s").flatMap(Int.init).flatMap { s in
            value("e").flatMap(Int.init).map { EpisodeTarget(season: s, episode: $0) }
        }
        Task {
            let summary: MediaSummary? = switch kind {
            case .movie: try? await catalog.movie(id: id).summary
            case .tv: try? await catalog.show(id: id).summary
            }
            guard let summary else { return }
            // У фильма серии нет, но запуск всё равно нужно попросить.
            let autoplay = watch ? (kind == .movie ? EpisodeTarget(season: 0, episode: 0) : target) : nil
            open(.title(summary, autoplay: autoplay))
        }
    }

    var subtitleStyle: SubtitleStyle = AppModel.load(SubtitleStyle.self, key: "subtitleStyle") ?? SubtitleStyle() {
        didSet { Self.store(subtitleStyle, key: "subtitleStyle") }
    }

    /// Выученные заставки и титры сериалов.
    private var showTimings: [String: ShowTimings] = AppModel.load([String: ShowTimings].self, key: "showTimings") ?? [:]

    func timings(for titleKey: String) -> ShowTimings {
        showTimings[titleKey] ?? ShowTimings()
    }

    func storeTimings(_ timings: ShowTimings, for titleKey: String) {
        showTimings[titleKey] = timings
        Self.store(showTimings, key: "showTimings")
    }

    /// Раздача больше не нужна: плеер закрыт и её не качают.
    func releaseTorrent(hash: String) {
        guard !downloads.isBusy(hash: hash), !player.isPlaying(hash: hash), let client else { return }
        Task { try? await client.drop(hash: hash) }
    }

    // MARK: - Буду смотреть

    private(set) var watchlist: Watchlist = ProfileStorage.load(Watchlist.self, key: "watchlist", for: ProfileStorage.active) ?? Watchlist()

    func isInWatchlist(_ item: MediaSummary) -> Bool { watchlist.contains(item) }

    @discardableResult
    func toggleWatchlist(_ item: MediaSummary) -> Bool {
        let added = watchlist.toggle(item)
        if !added { removed.watchlist["\(item.kind.rawValue):\(item.id)"] = Date() }
        saveWatchlist()
        sync.schedule()
        return added
    }

    private func saveWatchlist() { ProfileStorage.store(watchlist, key: "watchlist", for: activeProfile) }

    private static func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func store<T: Encodable>(_ value: T, key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    func forget(titleKey: String) {
        history.remove(titleKey: titleKey)
        removed.history[titleKey] = Date()
        saveHistory()
        sync.schedule()
        WidgetPublisher.publish(model: self)
    }

    private static func loadHistory(for profile: String) -> WatchHistory {
        guard let data = try? Data(contentsOf: ProfileStorage.historyURL(for: profile)),
              let history = try? JSONDecoder().decode(WatchHistory.self, from: data)
        else { return WatchHistory() }
        return history
    }

    private func saveHistory() { Self.saveHistory(history, for: activeProfile) }

    private static func saveHistory(_ history: WatchHistory, for profile: String) {
        guard let data = try? JSONEncoder().encode(history) else { return }
        let url = ProfileStorage.historyURL(for: profile)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    /// Поиск раздач: сервер из настроек и публичные зеркала JacRed — с
    /// того, что ответил в прошлый раз, — а если не ответил никто, база
    /// Rutor во встроенном движке.
    var searchIndexer: any Indexer {
        let configured = indexerAddress.trimmingCharacters(in: .whitespaces)
        var addresses = [configured]
        addresses += Self.publicIndexers.filter { Self.sameServer($0, configured) == false }
        let mirrors: [any Indexer] = addresses.compactMap { address in
            guard let url = URL(string: address), url.host != nil else { return nil }
            return JacRedIndexer(
                baseURL: url,
                apiKey: address == configured && !indexerKey.isEmpty ? indexerKey : nil,
                session: AppNetwork.session,
                timeout: 15, attempts: 2
            )
        }
        var chain: [any Indexer] = [MirroredIndexer(mirrors, route: indexerRoute)]
        if let client { chain.append(RutorEngineIndexer(engineURL: client.baseURL)) }
        return FallbackIndexer(chain)
    }

    private static func sameServer(_ a: String, _ b: String) -> Bool {
        URL(string: a)?.host?.lowercased() == URL(string: b)?.host?.lowercased()
    }

    var indexer: JacRedIndexer {
        let url = URL(string: indexerAddress.trimmingCharacters(in: .whitespaces))
            ?? URL(string: Self.defaultIndexerAddress)!
        return JacRedIndexer(
            baseURL: url,
            apiKey: indexerKey.isEmpty ? nil : indexerKey,
            session: AppNetwork.session
        )
    }

    private let engine: TorrentEngine
    let cacheDirectory: URL
    private var client: TorrServerClient?
    private var starting: Task<TorrServerClient, Error>?
    /// Сотовая сеть или Wi‑Fi: от этого зависят отдача и потолок скорости.
    private var onCellular = false
    /// Сейчас сотовая сеть — для решений вне модели (автозагрузка серий).
    var isOnCellular: Bool { onCellular }

    /// Скачивать следующую серию заранее, пока смотрите текущую, — только
    /// по Wi‑Fi. Включается в настройках.
    var autoDownloadsNext: Bool { UserDefaults.standard.bool(forKey: "autoDownloadNext") }
    private let pathMonitor = NWPathMonitor()
    /// Сеть сменилась, а применить настройки нельзя: движок при этом
    /// выгружает все раздачи, и фильм оборвался бы. Применим, когда
    /// в движке станет пусто.
    private var settingsStale = false

    private enum Keys {
        static let indexerAddress = "indexerURL"
        static let indexerKey = "indexerKey"
        static let preferences = "rankingPreferences"
    }

    init() {
        // Картинки GrainUI ходят через сессию приложения: с кэшем и прокси.
        RemoteImage.session = AppNetwork.session
        let support = AppFolder.root
        // Не `Caches`: система вправе очистить его прямо во время просмотра.
        let engineDirectory = support.appendingPathComponent("Engine", isDirectory: true)
        cacheDirectory = engineDirectory.appendingPathComponent("Cache", isDirectory: true)
        engine = TorrentEngine(dataDirectory: engineDirectory)

        let token = Bundle.main.object(forInfoDictionaryKey: "TMDBReadToken") as? String ?? ""
        let route = CatalogRoute()
        catalog = TMDBClient(token: token, route: route, session: AppNetwork.session)
        images = TMDBImages(base: route.current.images)

        let defaults = UserDefaults.standard
        indexerAddress = defaults.string(forKey: Keys.indexerAddress) ?? Self.defaultIndexerAddress
        indexerKey = Keychain.string(for: Keys.indexerKey) ?? ""

        if let data = defaults.data(forKey: Keys.preferences),
           var stored = try? JSONDecoder().decode(RankingPreferences.self, from: data) {
            // Прежнее умолчание Mac — 80 ГБ — ставило первыми ремуксы,
            // которые на лету не прокачать. Свой выбор зрителя не трогаем:
            // меняем только то, что стояло по умолчанию, и один раз.
            if !defaults.bool(forKey: "sizeBudget40"), stored.maxSizeBytes == 80_000_000_000 {
                stored.maxSizeBytes = 40_000_000_000
                defaults.set(true, forKey: "sizeBudget40")
                if let data = try? JSONEncoder().encode(stored) { defaults.set(data, forKey: Keys.preferences) }
            }
            preferences = stored
        } else {
            var initial = RankingPreferences.default
            initial.maxSizeBytes = RankingPreferences.sizeBudget(
                compactDevice: Self.isPhone,
                cellular: false
            )
            preferences = initial
        }
        // На телефоне 4K не видно, а HDR VLC показывает тусклым: по
        // умолчанию — Full HD без HDR. Явный выбор в настройках важнее.
        preferences.compactScreen = Self.isPhone
        preferences.avoidsHDR = Self.isPhone
        showsDownloadsTab = !downloads.records.isEmpty
        player.model = self
        sync.model = self
        ExternalRatings.shared = ExternalRatings(session: AppNetwork.session)
        CrashCollector.shared.start()
        GrainLog.app.info("Запуск: зрителей \(self.profiles.count), записей в истории \(self.history.entries.count)")
        watchNetwork()
        downloads.clientProvider = { [weak self] in
            guard let self else { throw CancellationError() }
            return try await self.engineClient()
        }
        catalog.route.onChange { [weak self] mirror in
            Task { @MainActor in
                GrainLog.app.info("Каталог: путь \(mirror.id, privacy: .public)")
                self?.images = TMDBImages(base: mirror.images)
            }
        }
    }

    // MARK: - Перелёт в загрузки

    /// Запускает иконку с кнопки загрузки в панель вкладок.
    func launchFlight(from frame: CGRect) {
        flight = DownloadFlight(from: frame)
    }

    /// Иконка на полпути: панель расширяется заранее, чтобы к приземлению
    /// место под вкладку уже было, — иначе иконка падает в пустоту, а
    /// вкладка выскакивает следом.
    func openDownloadsSlot() {
        guard !showsDownloadsTab else { return }
        withAnimation(.smooth(duration: 0.45)) {
            showsDownloadsTab = true
        }
    }

    /// Иконка долетела: волна и отклик.
    func landFlight() {
        flight = nil
        landings += 1
        openDownloadsSlot()
    }

    // MARK: - Движок

    /// Клиент движка. Движок запускается при первом обращении, а не на
    /// старте приложения: холодный запуск не должен ждать Go-рантайм и DHT.
    func engineClient() async throws -> TorrServerClient {
        if let client {
            if settingsStale { await applySettingsIfIdle(client) }
            return client
        }
        // Два одновременных вызова — прогрев из карточки и «Смотреть» —
        // ждут один запуск: второй `start` поднял бы движок на другом порту.
        if let starting { return try await starting.value }
        let task = Task { try await self.startEngine() }
        starting = task
        do {
            return try await task.value
        } catch {
            starting = nil
            throw error
        }
    }

    /// Запускает движок заранее, пока зритель читает карточку: к нажатию
    /// «Смотреть» Go-рантайм и DHT уже прогреты.
    func warmUpEngine() {
        guard client == nil, starting == nil else { return }
        Task { _ = try? await engineClient() }
    }

    #if os(macOS)
    /// Гасит движок при выходе. На Mac он отдельная программа и сам с
    /// приложением не закроется. Синхронно: выход не ждёт очередей.
    func shutdownEngineForExit() {
        // Движок — первым: плеер не ждёт данных из закрывающегося потока.
        engine.terminateImmediately()
        player.close()
        client = nil
    }
    #endif

    private func startEngine() async throws -> TorrServerClient {
        let port = try await engine.start()
        let client = TorrServerClient(port: port)
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)

        try? await client.applySettings(engineSettings)
        self.client = client
        return client
    }

    /// Телефон — бюджет размера раздач скромнее: экран маленький.
    private static var isPhone: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }

    private var engineSettings: EngineSettings {
        let device: EngineSettings.DeviceClass
        #if os(iOS)
        device = UIDevice.current.userInterfaceIdiom == .pad ? .tablet : .phone
        #else
        // Mac: диск и сеть свободнее — кэш крупнее, соединений больше.
        device = .desktop
        #endif
        return .mobileDefaults(
            for: device, cachePath: cacheDirectory.path, cellular: onCellular,
            shareOnWiFi: UserDefaults.standard.object(forKey: "shareOnWiFi") as? Bool ?? true
        )
    }

    /// Настройка отдачи поменялась — применяется, когда движок свободен:
    /// смена настроек выгружает раздачи и оборвала бы фильм.
    func engineSettingsChanged() {
        settingsStale = true
        guard let client else { return }
        Task { await applySettingsIfIdle(client) }
    }

    /// Ушли с Wi‑Fi на сотовую или вернулись — движок перенастраивается:
    /// на сотовой не отдаёт и не разгоняется без нужды.
    private func watchNetwork() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let cellular = path.usesInterfaceType(.cellular) && !path.usesInterfaceType(.wifi)
            Task { @MainActor in
                guard let self, self.onCellular != cellular else { return }
                self.onCellular = cellular
                self.settingsStale = true
                if let client = self.client { await self.applySettingsIfIdle(client) }
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "app.grain.network"))
    }

    private func applySettingsIfIdle(_ client: TorrServerClient) async {
        guard settingsStale, !player.isActive,
              let open = try? await client.list(), open.isEmpty else { return }
        settingsStale = false
        try? await client.applySettings(engineSettings)
    }

    // MARK: - Хранилище

    /// Сколько места занимает кэш движка на диске.
    func cacheSize() async -> Int64 {
        let directory = cacheDirectory
        return await Task.detached(priority: .utility) {
            Self.directorySize(directory)
        }.value
    }

    /// Выгружает все раздачи и стирает кэш кусков.
    func clearCache() async {
        if let client, let torrents = try? await client.list() {
            for torrent in torrents {
                try? await client.drop(hash: torrent.hash)
                try? await client.remove(hash: torrent.hash)
            }
        }
        let directory = cacheDirectory
        await Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: directory)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }.value
    }

    nonisolated private static func directorySize(_ url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]
        ) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            let size = (try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?
                .totalFileAllocatedSize ?? 0
            total += Int64(size)
        }
        return total
    }

    private func save(_ preferences: RankingPreferences) {
        guard let data = try? JSONEncoder().encode(preferences) else { return }
        UserDefaults.standard.set(data, forKey: Keys.preferences)
    }
}
