import Foundation

/// Что показывает виджет «Продолжить просмотр».
///
/// Приложение кладёт снимок в общую с виджетом папку группы приложений:
/// до трёх недосмотренных тайтлов с кадрами. Виджет сам в сеть не ходит
/// и движок не трогает — только читает снимок.
struct WidgetSnapshot: Codable, Equatable {

    struct Entry: Codable, Equatable, Identifiable {
        /// Ключ тайтла — по нему приложение продолжит просмотр.
        let key: String
        let title: String
        /// «Сезон 1 · Серия 3» или «Осталось 40 мин».
        let subtitle: String
        let fraction: Double
        /// Имя файла кадра в общей папке.
        let imageFile: String?

        var id: String { key }
        var url: URL { URL(string: "grain://continue?key=\(key)")! }
    }

    var entries: [Entry]
    /// Акцентный цвет приложения — виджет красится так же.
    var accent: UInt32? = nil

    static let groupID = "group.app.grain.shared"
    static let kind = "ContinueWatching"

    static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)?
            .appendingPathComponent("Widget", isDirectory: true)
    }

    static func load() -> WidgetSnapshot {
        guard let url = folder?.appendingPathComponent("snapshot.json"),
              let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
        else { return WidgetSnapshot(entries: []) }
        return snapshot
    }

    func save() {
        guard let folder = Self.folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: folder.appendingPathComponent("snapshot.json"), options: .atomic)
    }
}
