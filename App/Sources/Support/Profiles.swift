import Foundation

/// Зритель: у каждого своя история, «Буду смотреть», выбранные озвучки
/// и недавние запросы. Настройки приложения — общие.
struct ViewerProfile: Codable, Identifiable, Hashable {
    let id: String
    var name: String
    /// Номер цвета из прежних версий, где внешности ещё не было.
    var tint: Int
    /// Когда имя или внешность меняли — по этому времени другие устройства
    /// решают, чьё новее. У старых записей нет.
    var renamedAt: Date?
    /// Заданная внешность; у старых записей нет — выводится из номера.
    var customLook: ProfileLook?
    /// Детский: до какого возраста можно. `nil` — взрослый.
    var ageLimit: Int? = nil

    var isChild: Bool { ageLimit != nil }

    var look: ProfileLook { customLook ?? ProfileLook.generated(from: id) }

    /// Имя ещё не задано. Хранится по-русски с первых версий.
    var hasDefaultName: Bool { name.isEmpty || name == Self.defaultName }

    var displayName: String { hasDefaultName ? String(localized: "Зритель") : name }

    static let defaultName = "Зритель"
    static let main = "main"
}

/// Где лежит библиотека профиля. У основного — прежние ключи и файлы:
/// всё, что было до профилей, без переноса становится его библиотекой.
enum ProfileStorage {
    static func key(_ base: String, for profile: String) -> String {
        profile == ViewerProfile.main ? base : "\(base).\(profile)"
    }

    static func historyURL(for profile: String) -> URL {
        AppFolder.root.appendingPathComponent(profile == ViewerProfile.main ? "History.json" : "History-\(profile).json")
    }

    static func load<T: Decodable>(_ type: T.Type, key base: String, for profile: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key(base, for: profile)) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func store<T: Encodable>(_ value: T, key base: String, for profile: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        UserDefaults.standard.set(data, forKey: key(base, for: profile))
    }

    /// Профиль удалили — его библиотека уходит вместе с ним.
    static func erase(_ profile: String) {
        guard profile != ViewerProfile.main else { return }
        for base in ["watchlist", "choiceMemory", "syncRemovals", "recentSearches"] {
            UserDefaults.standard.removeObject(forKey: key(base, for: profile))
        }
        try? FileManager.default.removeItem(at: historyURL(for: profile))
    }

    // MARK: - Список

    private static let listKey = "profiles"
    private static let activeKey = "activeProfile"

    static func loadList() -> [ViewerProfile] {
        if let data = UserDefaults.standard.data(forKey: listKey),
           let list = try? JSONDecoder().decode([ViewerProfile].self, from: data), !list.isEmpty {
            return list
        }
        let name = UserDefaults.standard.string(forKey: "profileName") ?? ViewerProfile.defaultName
        return [ViewerProfile(id: ViewerProfile.main, name: name, tint: 0)]
    }

    static func saveList(_ list: [ViewerProfile]) {
        if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: listKey) }
    }

    /// Удалённые зрители с датой — чтобы удаление дошло до других
    /// устройств, а не вернулось оттуда.
    static var deleted: [String: Date] {
        get {
            UserDefaults.standard.data(forKey: "deletedProfiles")
                .flatMap { try? JSONDecoder().decode([String: Date].self, from: $0) } ?? [:]
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "deletedProfiles") }
    }

    /// Зрители, которых на этом устройстве не показывают. Их библиотека
    /// остаётся и продолжает синхронизироваться.
    static var hidden: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "hiddenProfiles") ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: "hiddenProfiles") }
    }

    static var active: String {
        get { UserDefaults.standard.string(forKey: activeKey) ?? ViewerProfile.main }
        set { UserDefaults.standard.set(newValue, forKey: activeKey) }
    }
}
