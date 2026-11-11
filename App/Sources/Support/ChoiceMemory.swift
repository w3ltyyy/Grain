import Foundation
import GrainRelease
import GrainCore

/// Память о выборе перевода — вместо настройки порядка озвучек.
///
/// Два уровня. Для конкретного тайтла запоминается перевод и качество:
/// при следующем «Смотреть» они запускаются сразу, без листа, а для
/// сериала это ещё и гарантия, что следующая серия не заговорит другим
/// голосом. Поверх — общий вкус: сколько раз какой перевод выбирали,
/// чтобы у новых тайтлов он поднимался наверх.
struct ChoiceMemory: Codable, Equatable {
    struct Choice: Codable, Equatable {
        var voiceKey: String
        var tier: QualityTier
        /// Когда выбрали — чтобы при синхронизации победил более поздний
        /// выбор. В старых сохранениях даты нет.
        var at: Date? = nil
    }

    private(set) var perTitle: [String: Choice] = [:]
    private(set) var learned: [String: Int] = [:]
    /// Раздача, закреплённая за сериалом: с неё начали смотреть, и пока
    /// она покрывает нужные сезоны, серии берутся из неё — тот же перевод,
    /// та же сборка. Необязательное — в старых сохранениях его нет.
    private var pinned: [String: TorrentCandidate]?

    func choice(for title: String) -> Choice? { perTitle[title] }

    func pinnedSource(for title: String) -> TorrentCandidate? { pinned?[title] }

    mutating func pin(_ candidate: TorrentCandidate, for title: String) {
        pinned = (pinned ?? [:]).merging([title: candidate]) { $1 }
    }

    /// - Parameter deliberate: зритель сам выбрал перевод, а не принял
    ///   предложенный. Только такой выбор говорит о вкусе: иначе первый
    ///   же случайно предложенный перевод закреплял бы сам себя.
    mutating func record(_ choice: Choice, for title: String, deliberate: Bool) {
        // Общий вкус растёт только когда выбор новый для тайтла:
        // двадцать серий подряд с LostFilm — это один выбор, а не двадцать.
        if perTitle[title]?.voiceKey != choice.voiceKey {
            if deliberate, WatchOptionsBuilder.isTaste(choice.voiceKey) {
                learned[choice.voiceKey, default: 0] += 1
            }
            // Сменили перевод — прежняя раздача уже не та.
            pinned?[title] = nil
        }
        var dated = choice
        dated.at = Date()
        perTitle[title] = dated
    }

    /// Сливает выбор с другого устройства: по каждому тайтлу — более
    /// поздний, вкус — наибольший счёт каждого перевода.
    mutating func merge(_ other: ChoiceMemory) {
        for (title, theirs) in other.perTitle {
            let mine = perTitle[title]
            guard mine == nil || (theirs.at ?? .distantPast) > (mine?.at ?? .distantPast) else { continue }
            perTitle[title] = theirs
            if let source = other.pinned?[title] { pinned = (pinned ?? [:]).merging([title: source]) { $1 } }
        }
        learned.merge(other.learned.filter { WatchOptionsBuilder.isTaste($0.key) }) { max($0, $1) }
    }

    /// Предпочтение, выбранное при знакомстве: сразу как будто перевод
    /// выбирали сами дважды — этого хватает, чтобы он вставал первым.
    mutating func prefer(_ voiceKey: String) {
        learned[voiceKey] = max(learned[voiceKey] ?? 0, 2)
    }

    mutating func forget(_ title: String) {
        perTitle[title] = nil
        pinned?[title] = nil
    }

    // MARK: - Хранение

    private static let key = "choiceMemory"

    static func load(for profile: String = ViewerProfile.main) -> ChoiceMemory {
        guard let data = UserDefaults.standard.data(forKey: ProfileStorage.key(key, for: profile)),
              var memory = try? JSONDecoder().decode(ChoiceMemory.self, from: data)
        else { return ChoiceMemory() }
        // Старые версии копили и «Озвучка не указана» — это не вкус.
        memory.learned = memory.learned.filter { WatchOptionsBuilder.isTaste($0.key) }
        return memory
    }

    func save(for profile: String = ViewerProfile.main) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: ProfileStorage.key(Self.key, for: profile))
    }
}
