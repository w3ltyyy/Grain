import SwiftUI

@main
struct GrainApp: App {
    @State private var model = AppModel()
    @AppStorage("appearance") private var appearance = Appearance.dark

    var body: some Scene {
        WindowGroup {
            TabView {
                Tab("Главная", systemImage: "play.rectangle.on.rectangle") {
                    HomeScreen()
                }
                Tab("Поиск", systemImage: "magnifyingglass", role: .search) {
                    SearchScreen()
                }
                Tab("Настройки", systemImage: "gearshape") {
                    SettingsScreen()
                }
            }
            .environment(model)
            .tint(Palette.lamp)
            .preferredColorScheme(appearance.colorScheme)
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
