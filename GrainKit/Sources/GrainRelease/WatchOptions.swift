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

    /// Подпись на языке интерфейса. Сама `label` — всегда русская: она
    /// хранится в истории и по ней подбирается дорожка.
    public var displayLabel: String { Self.display(label) }

    public static func display(_ label: String) -> String {
        for suffix in [" (укр.)"] where label.hasSuffix(suffix) {
            return display(String(label.dropLast(suffix.count)))
                + Bundle.main.localizedString(forKey: suffix, value: suffix, table: nil)
        }
        return Bundle.main.localizedString(forKey: label, value: label, table: nil)
    }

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

    /// Русский тайтл без пометки о переводе: переводить нечего, это
    /// родная дорожка. Раньше такие раздачи уходили в «Озвучка не
    /// указана» в конец листа, и у русского сериала первой оказывалась
    /// случайная авторская дорожка в SD.
    public static let russianOriginal = VoiceIdentity(
        key: "type:native:ru", label: "Русский оригинал", group: .original, language: .ru
    )

    /// Подпись перевода по сохранённому ключу — для строки «Официальный
    /// дубляж · Full HD» в карточке, когда самих раздач под рукой нет.
    public static func label(forKey key: String) -> String? {
        let parts = key.split(separator: ":").map(String.init)
        guard parts.count >= 2 else { return nil }
        let suffix = parts.last == "uk" ? " (укр.)" : ""
        if parts[0] == "studio" {
            let known = ["lostfilm": "LostFilm", "hdrezka": "HDrezka", "newstudio": "NewStudio", "coldfilm": "ColdFilm",
                         "jaskier": "Jaskier", "amedia": "Amedia", "kerob": "Kerob", "foxcrime": "FOX Crime"]
            let raw = parts[1]
            return (known[raw] ?? raw.prefix(1).uppercased() + raw.dropFirst()) + suffix
        }
        let name: String? = switch parts[1] {
        case "dubbing": "Официальный дубляж"
        case "multi": "Закадровый многоголосый"
        case "two": "Закадровый двухголосый"
        case "single": "Закадровый одноголосый"
        case "author": "Авторский перевод"
        case "amateur": "Любительский перевод"
        case "original": "Оригинал"
        case "subtitles": "Субтитры"
        case "native": "Русский оригинал"
        default: nil
        }
        return name.map { $0 + suffix }
    }

    /// Похоже ли оригинальное название на русское: больше половины букв —
    /// кириллица. У TMDB язык оригинала в списках не приходит, а название
    /// приходит всегда.
    public static func isRussianTitle(_ title: String) -> Bool {
        let letters = title.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard !letters.isEmpty else { return false }
        let cyrillic = letters.filter { (0x0400...0x04FF).contains($0.value) }
        return Double(cyrillic.count) / Double(letters.count) > 0.5
    }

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
        case .unknown: String(localized: "Не указано")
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
        /// Лучшей стала раздача, закреплённая за сериалом: та же, что у
        /// прошлых серий.
        public var isPinned: Bool = false
        public var id: QualityTier { tier }

        public init(tier: QualityTier, best: TorrentCandidate, alternatives: [TorrentCandidate], isPinned: Bool = false) {
            self.tier = tier
            self.best = best
            self.alternatives = alternatives
            self.isPinned = isPinned
        }

        /// Все раздачи ступени, начиная с той, что запустится.
        public var all: [TorrentCandidate] { [best] + alternatives }

        /// Самая живая раздача ступени по индексатору. Запускается не
        /// обязательно она, но гонка на подготовке её тоже откроет.
        public var peakSeeders: Int { all.map(\.seeders).max() ?? 0 }

        /// Живость ступени — по самой живой раздаче: гонка откроет её
        /// вместе с выбранной.
        public var health: TorrentCandidate.Health {
            let order: [TorrentCandidate.Health] = [.strong, .ok, .weak, .unknown]
            return order.first { level in all.contains { $0.health == level } } ?? .unknown
        }

        /// Та же ступень, но запускается выбранная зрителем раздача.
        public func starting(with candidate: TorrentCandidate) -> Tier {
            Tier(
                tier: tier, best: candidate,
                alternatives: all.filter { $0.infoHash != candidate.infoHash },
                isPinned: isPinned && candidate.infoHash == best.infoHash
            )
        }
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

        /// Ступень, где раздачи заметно живее выбранной: туда стоит
        /// предложить переключиться, если в выбранной сидов почти нет.
        public func livelierTier(than tier: Tier) -> Tier? {
            guard tier.health == .weak || tier.health == .unknown else { return nil }
            return tiers
                .filter { $0.tier != tier.tier && ($0.health == .ok || $0.health == .strong) }
                .max { $0.peakSeeders < $1.peakSeeders }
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
    ///   - episode: нужная серия. Сезонный пак «серии 1–8 из 13» для десятой
    ///     не годится, даже если сезон тот.
    ///   - preferring: раздача, закреплённая за сериалом. Если она подходит,
    ///     она и запускается: тот же перевод и та же сборка, что у прошлых
    ///     серий, а движку не нужно заново искать пиров.
    public func build(
        from candidates: [TorrentCandidate],
        preferences: RankingPreferences = .default,
        remembered: String? = nil,
        learned: [String: Int] = [:],
        season: Int? = nil,
        episode: Int? = nil,
        preferring pinned: TorrentCandidate? = nil,
        nativeRussian: Bool = false
    ) -> WatchOptions {
        var pool = filter(candidates, preferences: preferences, season: season)
        if let season, let episode {
            pool = pool.filter { Self.covers($0, season: season, episode: episode) }
        }
        // Закреплённой раздачи может не быть в свежей выдаче индексатора —
        // трекер её обновил или выдача обрезана. Если она покрывает серию,
        // возвращаем её в пул сами.
        if let pinned, !pool.contains(where: { $0.infoHash == pinned.infoHash }),
           season.map({ pinned.parsed.seasons.contains($0) }) ?? true,
           season.map({ s in episode.map { Self.covers(pinned, season: s, episode: $0) } ?? true }) ?? true {
            pool.append(pinned)
        }

        var byVoice: [VoiceIdentity: [TorrentCandidate]] = [:]
        for candidate in pool {
            for identity in identities(of: candidate, nativeRussian: nativeRussian) {
                byVoice[identity, default: []].append(candidate)
            }
        }

        let built = byVoice.map { identity, items in
            makeVoice(identity, items, preferences, pinned: pinned?.infoHash)
        }
        let taste = learned.filter { Self.isTaste($0.key) }
        let context = OrderContext(
            remembered: remembered, learned: taste, preferences: preferences, nativeRussian: nativeRussian,
            anyHealthy: built.contains { Self.isProfessional($0.identity, language: preferences.language) && Self.isAlive($0) }
        )
        let voices = built.sorted {
            let a = order($0, context), b = order($1, context)
            return a != b ? a.lexicographicallyPrecedes(b) : $0.identity.label < $1.identity.label
        }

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
    private func identities(of candidate: TorrentCandidate, nativeRussian: Bool) -> Set<VoiceIdentity> {
        let audible = candidate.parsed.voices.filter { $0.kind != .subtitles }
        guard !audible.isEmpty else {
            let onlySubtitles = !candidate.parsed.voices.isEmpty
            if onlySubtitles { return [VoiceIdentity(track: VoiceTrack(kind: .original, language: .en))] }
            if nativeRussian { return [.russianOriginal] }
            // Заграничный релиз («Title.2024.1080p.WEB-DL») перевод не
            // подписывает, потому что его там нет.
            return Self.isInternational(candidate) ? [VoiceIdentity(track: VoiceTrack(kind: .original, language: .en))] : [.unknown]
        }
        return Set(audible.map(VoiceIdentity.init(track:)))
    }

    /// Ни одной русской буквы в названии, и трекер не из русских.
    static func isInternational(_ candidate: TorrentCandidate) -> Bool {
        guard candidate.tracker.dialect == .latinCodes, candidate.tracker.trust <= 0.6 else { return false }
        return !candidate.title.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
    }

    private func makeVoice(
        _ identity: VoiceIdentity,
        _ items: [TorrentCandidate],
        _ preferences: RankingPreferences,
        pinned: InfoHash?
    ) -> WatchOptions.Voice {
        let ranked = ranker.rank(items, preferences: preferences)
        var byTier: [QualityTier: [TorrentCandidate]] = [:]
        for candidate in ranked {
            byTier[QualityTier(candidate.parsed.resolution), default: []].append(candidate)
        }
        let tiers = byTier
            .map { tier, list -> WatchOptions.Tier in
                // Закреплённая раздача — первой в своей ступени.
                if let pinned, let index = list.firstIndex(where: { $0.infoHash == pinned }) {
                    var rest = list
                    let chosen = rest.remove(at: index)
                    return WatchOptions.Tier(tier: tier, best: chosen, alternatives: rest, isPinned: true)
                }
                return WatchOptions.Tier(tier: tier, best: list[0], alternatives: Array(list.dropFirst()))
            }
            .sorted { $0.tier > $1.tier }

        // Рекомендуемая ступень — там, где закреплённая раздача, если она есть.
        let recommended = tiers.first(where: \.isPinned)?.tier
            ?? ranked.first.map { QualityTier($0.parsed.resolution) } ?? .unknown
        return WatchOptions.Voice(
            identity: identity,
            tiers: tiers,
            recommendedTier: recommended,
            releaseCount: items.count
        )
    }

    /// Покрывает ли раздача серию. Диапазон серий проверяется только у
    /// пака одного сезона: у сборки «1–5 сезоны, серии 1–62» нумерация
    /// сквозная, и с номером серии в сезоне её не сравнить.
    public static func covers(_ candidate: TorrentCandidate, season: Int, episode: Int) -> Bool {
        guard candidate.parsed.seasons == [season], let range = candidate.parsed.episodes else { return true }
        return range.contains(episode)
    }

    // MARK: - Порядок

    private struct OrderContext {
        let remembered: String?
        let learned: [String: Int]
        let preferences: RankingPreferences
        let nativeRussian: Bool
        /// Есть ли хоть один профессиональный перевод с живой раздачей.
        let anyHealthy: Bool
    }

    /// Что из выбора зрителя считается вкусом. «Озвучка не указана» и
    /// родная дорожка — не предпочтение, а отсутствие сведений: раньше
    /// три принятых по умолчанию «неуказанных» поднимали их над дубляжом
    /// у всех новых фильмов. Оригинал — вкус: кто смотрит без перевода,
    /// тому он и нужен первым.
    public static func isTaste(_ key: String) -> Bool {
        !["type:unknown", "type:native:"].contains { key.hasPrefix($0) }
    }

    /// Профессиональный перевод — тот, что можно предложить первым.
    static func isProfessional(_ identity: VoiceIdentity, language: Language = .ru) -> Bool {
        if language == .en { return identity.group == .original }
        return switch identity.group {
        case .unknown, .original, .subtitles: false
        default: !identity.key.hasPrefix("type:amateur")
        }
    }

    /// Есть ли у перевода раздача, которая реально пойдёт.
    static func isAlive(_ voice: WatchOptions.Voice) -> Bool {
        voice.tiers.contains { $0.health == .ok || $0.health == .strong }
    }

    /// Меньше — выше в списке.
    ///
    /// По очереди: выбор для этого тайтла; живость (перевод, который не
    /// прокачается, уступает живым); группа — профессиональные переводы на
    /// своём языке, потом любительские, потом чужой язык и оригинал, в
    /// конце неизвестные; внутри группы — вкус зрителя (перевод, который он
    /// сам выбирал хотя бы для двух тайтлов, встаёт в первую группу и
    /// наверх), распространённость (у сериала это LostFilm, а не
    /// безымянный дубляж одной раздачи), класс перевода и сиды.
    private func order(_ voice: WatchOptions.Voice, _ c: OrderContext) -> [Int] {
        let identity = voice.identity
        let isRemembered = identity.key == c.remembered && identity != .unknown ? 0 : 1
        let raw = c.learned[identity.key] ?? 0
        let taste = raw >= 2 ? raw : 0

        let band: Int
        if c.nativeRussian, identity == .russianOriginal {
            band = -1
        } else if identity.group == .unknown {
            band = 3
        } else if taste > 0 {
            band = 0
        } else if c.preferences.language == .en {
            // Англоязычному зрителю первым нужен оригинал.
            band = identity.group == .original ? 0 : 2
        } else if identity.group == .original || identity.group == .subtitles || identity.language != c.preferences.language {
            band = 2
        } else if identity.key.hasPrefix("type:amateur") {
            band = 1
        } else {
            band = 0
        }
        let classRank = c.preferences.voiceOrder.firstIndex(of: identity.group) ?? c.preferences.voiceOrder.count
        let dead = c.anyHealthy && !Self.isAlive(voice) ? 1 : 0
        let peak = voice.tiers.map(\.peakSeeders).max() ?? 0
        return [isRemembered, dead, band, -taste, -voice.releaseCount, classRank, -peak]
    }
}
