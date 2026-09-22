import Foundation
import GrainCore

/// Перевод так, как его называет зритель: студия, автор или, если ни того
/// ни другого в раздаче нет, человеческое название вместо технического.
///
/// Студия известна примерно у половины раздач, и сильно неравномерно:
/// у сериалов это норма (LostFilm, Кубик в Кубе), а у фильмов дубляж
/// почти никогда не подписан — он один, кинотеатральный. Поэтому одних
/// студий мало, и безымянный перевод получает понятное название.
public struct VoiceIdentity: Sendable, Hashable, Codable, Identifiable {
    /// Стабильный ключ для запоминания выбора: `studio:lostfilm`,
    /// `type:multi:ru`.
    public let key: String
    public let label: String
    public let group: VoiceGroup
    public let language: Language

    public var id: String { key }

    /// Назван ли перевод по студии или автору, а не по типу.
    public var isNamed: Bool { key.hasPrefix("studio:") }

    public init(track: VoiceTrack) {
        let language = track.kind == .original ? .en : track.language
        self.group = track.kind.group
        self.language = language

        let suffix = language == .uk ? " (укр.)" : ""
        if let name = Self.displayName(studio: track.studio, author: track.author) {
            key = "studio:\(name.lowercased())\(language == .uk ? ":uk" : "")"
            label = name + suffix
        } else {
            key = "type:\(Self.genericKind(track.kind)):\(language.rawValue)"
            label = Self.genericLabel(track.kind) + suffix
        }
    }

    // Равенство только по ключу: подпись производна от него, а два
    // пункта с одним ключом и разными подписями сломали бы запоминание.
    public static func == (a: VoiceIdentity, b: VoiceIdentity) -> Bool { a.key == b.key }
    public func hash(into hasher: inout Hasher) { hasher.combine(key) }

    /// Категория безымянного перевода. Совпадает с тем, как он подписан:
    /// все любительские переводы — один пункт, а не три.
    private static func genericKind(_ kind: VoiceKind) -> String {
        switch kind {
        case .dubbing: "dubbing"
        case .multiVoice: "multi"
        case .twoVoice: "two"
        case .singleVoice: "single"
        case .author: "author"
        case .amateurMulti, .amateurTwo, .amateurSingle: "amateur"
        case .original: "original"
        case .subtitles: "subtitles"
        }
    }

    public static let unknown = VoiceIdentity(
        key: "type:unknown", label: "Озвучка не указана", group: .unknown, language: .ru
    )

    private init(key: String, label: String, group: VoiceGroup, language: Language) {
        self.key = key
        self.label = label
        self.group = group
        self.language = language
    }

    /// Имена так, как их знают зрители.
    private static func displayName(studio: String?, author: String?) -> String? {
        guard let raw = studio ?? author else { return nil }
        switch raw.lowercased() {
        case "пучков", "дмитрий пучков", "гоблин": return "Гоблин"
        case "hdrezka", "hdrezka studio", "резка": return "HDrezka"
        case "foxcrime": return "FOX Crime"
        default: return raw
        }
    }

    private static func genericLabel(_ kind: VoiceKind) -> String {
        switch kind {
        case .dubbing: "Официальный дубляж"
        case .multiVoice: "Закадровый многоголосый"
        case .twoVoice: "Закадровый двухголосый"
        case .singleVoice: "Закадровый одноголосый"
        case .author: "Авторский перевод"
        case .amateurMulti, .amateurTwo, .amateurSingle: "Любительский перевод"
        case .original: "Оригинал"
        case .subtitles: "Субтитры"
        }
    }
}

/// Ступень качества. Зрителю нужна она, а не выбор из двадцати раздач
/// одного разрешения: какую из них взять, решает ранжирование.
public enum QualityTier: Int, Sendable, Codable, CaseIterable, Comparable {
    case unknown, sd, hd, fullHD, uhd

    public init(_ resolution: Resolution?) {
        switch resolution {
        case .uhd2160: self = .uhd
        case .fhd1080: self = .fullHD
        case .hd720: self = .hd
        case .sd480: self = .sd
        case nil: self = .unknown
        }
    }

    public var label: String {
        switch self {
        case .uhd: "4K"
        case .fullHD: "Full HD"
        case .hd: "HD"
        case .sd: "SD"
        case .unknown: "Не указано"
        }
    }

    public static func < (a: QualityTier, b: QualityTier) -> Bool { a.rawValue < b.rawValue }
}

/// Всё, что нужно листу «Как смотреть».
public struct WatchOptions: Sendable {

    public struct Tier: Sendable, Identifiable, Hashable {
        public let tier: QualityTier
        /// Раздача, которая запустится при выборе ступени.
        public let best: TorrentCandidate
        /// Остальные раздачи ступени — для «Подробнее».
        public let alternatives: [TorrentCandidate]
        public var id: QualityTier { tier }
    }

    public struct Voice: Sendable, Identifiable, Hashable {
        public let identity: VoiceIdentity
        /// Ступени от лучшей к худшей.
        public let tiers: [Tier]
        /// Ступень, которую предложить по умолчанию: та, где лежит лучшая
        /// раздача с учётом бюджета размера и живости.
        public let recommendedTier: QualityTier
        public let releaseCount: Int

        public var id: String { identity.key }
        public var bestTier: QualityTier? { tiers.first?.tier }

        public func tier(_ tier: QualityTier) -> Tier? {
            tiers.first { $0.tier == tier }
        }
    }

    public let voices: [Voice]

    /// Что запустить без вопросов.
    public var recommended: (voice: Voice, tier: Tier)? {
        guard let voice = voices.first,
              let tier = voice.tier(voice.recommendedTier) ?? voice.tiers.first else { return nil }
        return (voice, tier)
    }

    public func voice(_ key: String) -> Voice? {
        voices.first { $0.identity.key == key }
    }

    public var isEmpty: Bool { voices.isEmpty }
}

/// Собирает `WatchOptions` из выдачи индексатора.
public struct WatchOptionsBuilder: Sendable {
    private let ranker: Ranker

    public init(ranker: Ranker = Ranker()) {
        self.ranker = ranker
    }

    /// - Parameters:
    ///   - remembered: перевод, выбранный для этого тайтла раньше. Для
    ///     сериала это главное: серия, внезапно заговорившая другим
    ///     голосом, — худший из возможных багов.
    ///   - learned: сколько раз зритель выбирал каждый перевод вообще.
    ///     Вместо настройки порядка озвучек приложение учится на выборе.
    ///   - season: для сериала — нужный сезон. Раздача LostFilm может
    ///     содержать только первые два сезона, и для третьего она не годится.
    public func build(
        from candidates: [TorrentCandidate],
        preferences: RankingPreferences = .default,
        remembered: String? = nil,
        learned: [String: Int] = [:],
        season: Int? = nil
    ) -> WatchOptions {
        let pool = filter(candidates, preferences: preferences, season: season)

        var byVoice: [VoiceIdentity: [TorrentCandidate]] = [:]
        for candidate in pool {
            for identity in identities(of: candidate) {
                byVoice[identity, default: []].append(candidate)
            }
        }

        let voices = byVoice.map { identity, items in
            makeVoice(identity, items, preferences)
        }
        .sorted { order($0, remembered, learned, preferences) < order($1, remembered, learned, preferences) }

        return WatchOptions(voices: voices)
    }

    // MARK: - Отбор

    private func filter(
        _ candidates: [TorrentCandidate],
        preferences: RankingPreferences,
        season: Int?
    ) -> [TorrentCandidate] {
        let visible = candidates.filter { preferences.allowScreeners || !$0.parsed.isScreener }
        guard let season else { return visible }
        let withSeason = visible.filter { $0.parsed.seasons.contains(season) }
        // Если ни одна раздача не подписала сезоны, лучше показать
        // неподписанные, чем пустой лист.
        return withSeason.isEmpty ? visible.filter { $0.parsed.seasons.isEmpty } : withSeason
    }

    /// Переводы раздачи. Субтитры переводом не считаются: раздача с
    /// оригиналом и субтитрами попадает в «Оригинал».
    private func identities(of candidate: TorrentCandidate) -> Set<VoiceIdentity> {
        let audible = candidate.parsed.voices.filter { $0.kind != .subtitles }
        guard !audible.isEmpty else {
            let onlySubtitles = !candidate.parsed.voices.isEmpty
            return [onlySubtitles
                ? VoiceIdentity(track: VoiceTrack(kind: .original, language: .en))
                : .unknown]
        }
        return Set(audible.map(VoiceIdentity.init(track:)))
    }

    private func makeVoice(
        _ identity: VoiceIdentity,
        _ items: [TorrentCandidate],
        _ preferences: RankingPreferences
    ) -> WatchOptions.Voice {
        let ranked = ranker.rank(items, preferences: preferences)
        var byTier: [QualityTier: [TorrentCandidate]] = [:]
        for candidate in ranked {
            byTier[QualityTier(candidate.parsed.resolution), default: []].append(candidate)
        }
        let tiers = byTier
            .map { tier, list in WatchOptions.Tier(tier: tier, best: list[0], alternatives: Array(list.dropFirst())) }
            .sorted { $0.tier > $1.tier }

        return WatchOptions.Voice(
            identity: identity,
            tiers: tiers,
            recommendedTier: ranked.first.map { QualityTier($0.parsed.resolution) } ?? .unknown,
            releaseCount: items.count
        )
    }

    // MARK: - Порядок

    /// Меньше — выше в списке.
    private func order(
        _ voice: WatchOptions.Voice,
        _ remembered: String?,
        _ learned: [String: Int],
        _ preferences: RankingPreferences
    ) -> (Int, Int, Int, Int, String) {
        let identity = voice.identity
        let isRemembered = identity.key == remembered ? 0 : 1
        // Чем чаще выбирали, тем выше; знак минус — чтобы больше шло раньше.
        let learnedCount = -(learned[identity.key] ?? 0)
        // Родной язык выше, оригинал и неизвестное — в конец.
        let tail: Int = switch identity.group {
        case .unknown: 3
        case .original, .subtitles: 2
        default: identity.language == preferences.language ? 0 : 1
        }
        // Распространённость — лучший доступный признак популярности:
        // чем больше раздач с переводом, тем охотнее его смотрят.
        let popularity = -voice.releaseCount
        return (isRemembered, learnedCount, tail, popularity, identity.label)
    }
}
