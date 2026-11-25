import Foundation

/// Что показывают виджеты.
///
/// Приложение кладёт снимок в папку, которую виджет может прочитать: на
/// iPhone — общая папка группы приложений, на Mac — папка данных Grain.
/// Виджет сам в сеть не ходит и движок не трогает — только читает снимок.
struct WidgetSnapshot: Codable, Equatable {

    /// Недосмотренное.
    struct Entry: Codable, Equatable, Identifiable {
        /// Ключ тайтла — по нему приложение продолжит просмотр.
        let key: String
        let title: String
        /// «Сезон 1 · Серия 3» или «Осталось 40 мин».
        let subtitle: String
        let fraction: Double
        /// Имя файла кадра рядом со снимком.
        let imageFile: String?

        var id: String { key }
        var url: URL { URL(string: "\(WidgetSnapshot.scheme)://continue?key=\(key)")! }
    }

    /// Постер: рекомендация или «Буду смотреть».
    struct Poster: Codable, Equatable, Identifiable {
        let kind: String
        let tmdb: Int
        let title: String
        let imageFile: String?

        var id: String { "\(kind):\(tmdb)" }
        var url: URL { URL(string: "\(WidgetSnapshot.scheme)://title?kind=\(kind)&id=\(tmdb)")! }
    }

    struct Viewer: Codable, Equatable, Identifiable {
        let id: String
        let name: String
        let look: ProfileLook

        var url: URL { URL(string: "\(WidgetSnapshot.scheme)://profile?id=\(id)")! }
    }

    var entries: [Entry] = []
    var recommended: [Poster]? = nil
    var watchlist: [Poster]? = nil
    var viewers: [Viewer]? = nil
    var activeViewer: String? = nil

    /// Картинки, на которые снимок ссылается.
    var imageFiles: Set<String> {
        Set((entries.map(\.imageFile) + (recommended ?? []).map(\.imageFile) + (watchlist ?? []).map(\.imageFile)).compactMap { $0 })
    }

    enum Kind {
        static let resume = "ContinueWatching"
        static let recommended = "Recommended"
        static let watchlist = "Watchlist"
        static let viewers = "Viewers"
    }

    #if os(macOS) && DEBUG
    static let scheme = "grain-debug"
    #else
    static let scheme = "grain"
    #endif

    // MARK: - Папка

    static let folder: URL? = {
        #if os(macOS)
        // Виджет живёт в песочнице: домашняя папка у него своя, а настоящую
        // приходится спрашивать у системы.
        guard let entry = getpwuid(getuid()), let home = entry.pointee.pw_dir else { return nil }
        #if DEBUG
        let name = "Grain Debug"
        #else
        let name = "Grain"
        #endif
        return URL(fileURLWithPath: String(cString: home))
            .appendingPathComponent("Library/Application Support/\(name)/Widget", isDirectory: true)
        #else
        for group in groups {
            if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) {
                return url.appendingPathComponent("Widget", isDirectory: true)
            }
        }
        return nil
        #endif
    }()

    #if os(iOS)
    /// Группа приложений. AltStore и SideStore при установке меняют её имя и
    /// пишут настоящее в Info.plist.
    private static var groups: [String] {
        let replaced = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []
        return replaced + ["group.app.grain.shared"]
    }
    #endif

    static func load() -> WidgetSnapshot {
        guard let url = folder?.appendingPathComponent("snapshot.json"),
              let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
        else { return WidgetSnapshot() }
        return snapshot
    }

    func save() {
        guard let folder = Self.folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: folder.appendingPathComponent("snapshot.json"), options: .atomic)
    }
}
