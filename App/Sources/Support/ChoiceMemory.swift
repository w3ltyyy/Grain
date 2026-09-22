import Foundation
import GrainRelease

/// Память о выборе перевода — вместо настройки порядка озвучек.
///
/// Два уровня. Для конкретного тайтла запоминается перевод и качество:
/// при следующем «Смотреть» они запускаются сразу, без листа, а для
/// сериала это ещё и гарантия, что следующая серия не заговорит другим
/// голосом. Поверх — общий вкус: сколько раз какой перевод выбирали,
/// чтобы у новых тайтлов он поднимался наверх.
struct ChoiceMemory: Codable {
    struct Choice: Codable, Equatable {
        var voiceKey: String
        var tier: QualityTier
    }

    private(set) var perTitle: [String: Choice] = [:]
    private(set) var learned: [String: Int] = [:]

    func choice(for title: String) -> Choice? { perTitle[title] }

    mutating func record(_ choice: Choice, for title: String) {
        // Общий вкус растёт только когда выбор новый для тайтла:
        // двадцать серий подряд с LostFilm — это один выбор, а не двадцать.
        if perTitle[title]?.voiceKey != choice.voiceKey {
            learned[choice.voiceKey, default: 0] += 1
        }
        perTitle[title] = choice
    }

    mutating func forget(_ title: String) {
        perTitle[title] = nil
    }

    // MARK: - Хранение

    private static let key = "choiceMemory"

    static func load() -> ChoiceMemory {
        guard let data = UserDefaults.standard.data(forKey: key),
              let memory = try? JSONDecoder().decode(ChoiceMemory.self, from: data)
        else { return ChoiceMemory() }
        return memory
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: Self.key)
    }
}
