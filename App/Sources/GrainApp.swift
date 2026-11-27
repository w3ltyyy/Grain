import SwiftUI
import GrainCore
import UserNotifications

@main
struct GrainApp: App {
    @State private var model: AppModel
    private let notificationRouter = NotificationRouter()

    init() {
        _ = AppLanguage.keepRussianForExistingUsers()
        let model = AppModel()
        _model = State(initialValue: model)
        // Фоновая проверка новых серий регистрируется до конца запуска —
        // позже iOS её не примет.
        EpisodeAlerts.register(model: model)
        QualityAlerts.register(model: model)
        notificationRouter.model = model
        UNUserNotificationCenter.current().delegate = notificationRouter
    }
    @AppStorage("appearance") private var appearance = Appearance.dark
    @Environment(\.scenePhase) private var scenePhase
    @State private var showsSplash = true
    /// Заставка расходится — приложение выходит из глубины вперёд.
    @State private var revealed = false

    /// Вкладка на экране: выбрана и не закрыта плеером. Под плеером
    /// витрина главной не листается, не вибрирует и не тратит батарею.
    private func onScreen(_ tab: String) -> Bool {
        model.selectedTab == tab && !(model.player.isActive && model.player.mode == .full)
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                // Привязки — путями к свойствам, а не замыканиями: SwiftUI в
                // iOS 27 вычисляет их и вне главного потока, и замыкание,
                // привязанное к главному актору, роняло приложение.
                TabView(selection: $model.selectedTab) {
                    Tab("Главная", systemImage: "play.rectangle.on.rectangle", value: "home") {
                        HomeScreen()
                            .environment(\.tabIsActive, onScreen("home"))
                    }
                    if model.showsDownloadsTab {
                        Tab("Загрузки", systemImage: "arrow.down.circle", value: "downloads") {
                            DownloadsScreen()
                            .environment(\.tabIsActive, onScreen("downloads"))
                        }
                        .badge(model.downloads.activeCount)
                    }
                    Tab("Поиск", systemImage: "magnifyingglass", value: "search", role: .search) {
                        SearchScreen()
                            .environment(\.tabIsActive, onScreen("search"))
                    }
                    Tab("Профиль", systemImage: "person.crop.circle", value: "profile") {
                        ProfileScreen()
                            .environment(\.tabIsActive, onScreen("profile"))
                    }
                }
                // Новый акцентный цвет — интерфейс пересобирается целиком.
                // Выбранная вкладка и открытые экраны профиля живут в модели
                // и переживают это.
                .id(model.themeRevision)
                .modifier(PlayerHost())
                .scaleEffect(revealed ? 1 : 0.92)
                .brightness(revealed ? 0 : -0.25)
                .environment(model)
                .tint(Palette.accent)
                .preferredColorScheme(appearance.colorScheme)
                // Магнит из браузера или мессенджера открывается поверх любой
                // вкладки: обработчик на одном экране терял бы ссылки, пока
                // активна другая вкладка.
                // Движок мог остановиться, пока приложение было свёрнуто.
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        model.downloads.wake()
                        model.sync.appBecameActive()
                        Task {
                            await EpisodeAlerts.checkIfDue(model: model)
                            await QualityAlerts.checkIfDue(model: model)
                        }
                    }
                    if phase == .background {
                        EpisodeAlerts.schedule()
                        QualityAlerts.schedule()
                        model.sync.appWillResignActive()
                    }
                }
                .onOpenURL { model.open(external: $0) }
                .opensSpotlightResults(model: model)
                .modifier(PairingLinkPrompt(model: model))
                .modifier(SourceLinkPrompt(model: model))
                .modifier(TorrentDrop(model: model))
                .modifier(ProfileSwitchPrompt(model: model))
                .modifier(CrashPrompt(model: model))
                .modifier(WhatsNewPrompt(model: model))
                // Движок стартует сразу: пока зритель листает главную, Go-рантайм
                // и DHT уже прогреваются, и фильм запускается быстрее.
                .task {
                    model.warmUpEngine()
                    #if DEBUG
                    // Проверка в симуляторе без касаний: ссылка при запуске.
                    if let link = ProcessInfo.processInfo.environment["GRAIN_OPEN_URL"],
                       let url = URL(string: link) {
                        try? await Task.sleep(for: .seconds(2))
                        _ = model.handle(url)
                    }
                    #endif
                }
                // Новый зритель — знакомство: жанры и перевод.
                .tasteOnboarding(model: model)
                // Только что связали устройство, а зрителей несколько.
                .sheet(isPresented: Binding(get: { model.sync.asksWhoIsWatching }, set: { model.sync.asksWhoIsWatching = $0 })) {
                    ProfilePicker(firstTime: true)
                        .environment(model)
                }
                .sheet(item: $model.openedMagnet) { candidate in
                    NavigationStack {
                        PreparationScreen(session: WatchSession(candidate: candidate))
                            .environment(\.isInSheet, true)
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button("Закрыть") { model.openedMagnet = nil }
                                }
                            }
                    }
                    .environment(model)
                    .tint(Palette.accent)
                }
                if showsSplash {
                    SplashView(onOpen: {
                        withAnimation(.timingCurve(0.72, 0, 0.18, 1, duration: 0.8)) { revealed = true }
                    }) { showsSplash = false }
                        .zIndex(10)
                }
            }
        }
    }
}
