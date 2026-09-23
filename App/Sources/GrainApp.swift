import SwiftUI
import GrainCore

@main
struct GrainApp: App {
    @State private var model = AppModel()
    @AppStorage("appearance") private var appearance = Appearance.dark
    @State private var openedMagnet: TorrentCandidate?
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            TabView {
                Tab("Главная", systemImage: "play.rectangle.on.rectangle") {
                    HomeScreen()
                }
                if model.showsDownloadsTab {
                    Tab("Загрузки", systemImage: "arrow.down.circle") {
                        DownloadsScreen()
                    }
                    .badge(model.downloads.activeCount)
                }
                Tab("Поиск", systemImage: "magnifyingglass", role: .search) {
                    SearchScreen()
                }
                Tab("Настройки", systemImage: "gearshape") {
                    SettingsScreen()
                }
            }
            .overlay { FlightLayer() }
            .environment(model)
            .tint(Palette.accent)
            .preferredColorScheme(appearance.colorScheme)
            // Магнит из браузера или мессенджера открывается поверх любой
            // вкладки: обработчик на одном экране терял бы ссылки, пока
            // активна другая вкладка.
            // Движок мог остановиться, пока приложение было свёрнуто.
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { model.downloads.wake() }
            }
            .onOpenURL { url in
                openedMagnet = TorrentCandidate.fromMagnet(url)
            }
            .sheet(item: $openedMagnet) { candidate in
                NavigationStack {
                    PreparationScreen(session: WatchSession(candidate: candidate))
                        .environment(\.isInSheet, true)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Закрыть") { openedMagnet = nil }
                            }
                        }
                }
                .environment(model)
                .tint(Palette.accent)
            }
        }
    }
}

/// Оформление. Тёмное по умолчанию: в тёмном зале кино смотрят именно
/// так, но светлая тема равноправна и включается в настройках.
enum Appearance: String {
    case system, dark, light

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .dark: .dark
        case .light: .light
        }
    }
}
