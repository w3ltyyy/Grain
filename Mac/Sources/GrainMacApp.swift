import SwiftUI
import AppKit
import UserNotifications
import GrainCore

/// Grain для Mac.
///
/// Каталог, выбор раздачи, подготовка и вся логика — те же, что на iPhone:
/// экраны общие. Своё здесь — окно с плавающей панелью разделов вместо вкладок,
/// меню и плеер под мышь и клавиатуру.
@main
struct GrainMacApp: App {
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var delegate
    @State private var model: AppModel
    private let notificationRouter = NotificationRouter()
    @AppStorage("appearance") private var appearance = Appearance.dark
    @State private var showsSplash = true
    /// Заставка расходится — окно выходит из глубины вперёд.
    @State private var revealed = false

    init() {
        // До окна и движка: перезапуск пройдёт незаметно.
        if AppLanguage.keepRussianForExistingUsers() { MacUpdater.relaunchNow() }
        let model = AppModel()
        _model = State(initialValue: model)
        notificationRouter.model = model
        UNUserNotificationCenter.current().delegate = notificationRouter
    }

    var body: some Scene {
        Window("Grain", id: "main") {
            ZStack {
                MacRootView()
                    .scaleEffect(revealed ? 1 : 0.94)
                    .brightness(revealed ? 0 : -0.25)
                if showsSplash {
                    // Та же заставка, что на iPhone: проявка названия и разрез кадра.
                    SplashView(onOpen: {
                        withAnimation(.timingCurve(0.72, 0, 0.18, 1, duration: 0.8)) { revealed = true }
                    }) { showsSplash = false }
                        .zIndex(10)
                }
            }
                .environment(model)
                .tint(Palette.accent)
                .preferredColorScheme(appearance.colorScheme)
                .frame(minWidth: 980, minHeight: 640)
                .onAppear {
                    delegate.model = model
                    model.warmUpEngine()
                    #if DEBUG
                    MacDebug.install(model: model)
                    #endif
                }
                .onOpenURL { model.open(external: $0) }
                .opensSpotlightResults(model: model)
                .modifier(PairingLinkPrompt(model: model))
                .modifier(SourceLinkPrompt(model: model))
                .modifier(TorrentDrop(model: model))
                .modifier(ProfileSwitchPrompt(model: model))
                .modifier(CrashPrompt(model: model))
                .modifier(WhatsNewPrompt(model: model))
        }
        .defaultSize(width: 1320, height: 840)
        .windowToolbarStyle(.unifiedCompact)
        .commands { MacCommands(model: model) }

        Settings {
            NavigationStack {
                SettingsScreen()
            }
            .environment(model)
            .tint(Palette.accent)
            .preferredColorScheme(appearance.colorScheme)
            .frame(width: 920, height: 660)
        }
    }
}

/// Движок — отдельная программа: при выходе её нужно погасить, иначе она
/// осталась бы работать и держать порт и сеть.
final class MacAppDelegate: NSObject, NSApplicationDelegate {
    @MainActor weak var model: AppModel?

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { model?.shutdownEngineForExit() }
    }

    func applicationWillResignActive(_ notification: Notification) {
        MainActor.assumeIsolated { model?.sync.appWillResignActive() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationDidBecomeActive(_ notification: Notification) {
        MainActor.assumeIsolated {
            guard let model else { return }
            model.downloads.wake()
            model.sync.appBecameActive()
            Task {
                await EpisodeAlerts.checkIfDue(model: model)
                await QualityAlerts.checkIfDue(model: model)
            }
        }
    }
}

/// Меню приложения: разделы и управление воспроизведением.
struct MacCommands: Commands {
    let model: AppModel

    private func openTorrent() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.torrent]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.open(external: url)
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Открыть торрент…") { openTorrent() }
                .keyboardShortcut("o", modifiers: .command)
        }
        CommandMenu("Перейти") {
            Button("Главная") { model.selectedTab = "home" }
                .keyboardShortcut("1", modifiers: .command)
            Button("Поиск") { model.selectedTab = "search" }
                .keyboardShortcut("f", modifiers: .command)
            Button("Профиль") { model.selectedTab = "profile" }
                .keyboardShortcut("2", modifiers: .command)
            Button("Загрузки") { model.selectedTab = "downloads" }
                .keyboardShortcut("3", modifiers: .command)
                .disabled(!model.showsDownloadsTab)
        }
        CommandMenu("Воспроизведение") {
            let center = model.player
            Button(center.video.status == .playing ? "Пауза" : "Играть") { center.video.togglePlay() }
                .keyboardShortcut("p", modifiers: .command)
                .disabled(!center.isActive)
            Button("Вперёд на 10 секунд") { center.video.skip(by: 10) }
                .keyboardShortcut(.rightArrow, modifiers: .command)
                .disabled(!center.isActive)
            Button("Назад на 10 секунд") { center.video.skip(by: -10) }
                .keyboardShortcut(.leftArrow, modifiers: .command)
                .disabled(!center.isActive)
            Divider()
            Button("Следующая серия") { Task { await center.advance() } }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .shift])
                .disabled(center.request?.next == nil)
            Divider()
            Button(center.mode == .full ? "Свернуть плеер" : "Развернуть плеер") {
                center.mode == .full ? center.minimize() : center.expand()
            }
            .keyboardShortcut("m", modifiers: [.command, .shift])
            .disabled(!center.isActive)
            Button("Закрыть плеер") { center.close() }
                .keyboardShortcut("w", modifiers: [.command, .shift])
                .disabled(!center.isActive)
        }
    }
}
