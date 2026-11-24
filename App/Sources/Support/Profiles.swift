import Foundation
import SwiftUI

/// Зритель: у каждого своя история, «Буду смотреть», выбранные озвучки
/// и недавние запросы. Настройки приложения — общие.
struct ViewerProfile: Codable, Identifiable, Hashable {
    let id: String
    var name: String
    /// Цвет кружка — из небольшой палитры, чтобы профили различались с
    /// первого взгляда.
    var tint: Int
    /// Когда имя или цвет меняли — по этому времени другие устройства
    /// решают, чьё имя новее. У старых записей нет.
    var renamedAt: Date?

    static let main = "main"

    static let palette: [Color] = [
        Color(red: 0.36, green: 0.52, blue: 0.98),
        Color(red: 0.95, green: 0.45, blue: 0.35),
        Color(red: 0.38, green: 0.78, blue: 0.55),
        Color(red: 0.86, green: 0.62, blue: 0.25),
        Color(red: 0.72, green: 0.48, blue: 0.92),
        Color(red: 0.32, green: 0.76, blue: 0.84),
    ]

    var color: Color { Self.palette[tint % Self.palette.count] }
    var initial: String { String(name.prefix(1)).uppercased() }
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
        let name = UserDefaults.standard.string(forKey: "profileName") ?? "Зритель"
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

    static var active: String {
        get { UserDefaults.standard.string(forKey: activeKey) ?? ViewerProfile.main }
        set { UserDefaults.standard.set(newValue, forKey: activeKey) }
    }
}
