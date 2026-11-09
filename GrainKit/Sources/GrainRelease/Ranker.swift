import Foundation
import GrainCore

/// Составляет оценку раздачи.
///
/// Оценка композитная, а не сортировка по одному полю: сортировка по сидам
/// поднимает экранки, сортировка по разрешению — сорокагигабайтные ремуксы,
/// которые на телефоне не проигрываются. Каждая составляющая нормирована
/// в 0...1 и умножается на свой вес, поэтому веса сравнимы между собой
/// и их можно настраивать, не переписывая логику.
public struct Ranker: Sendable {

    public struct Weights: Sendable, Hashable {
        public var voice = 3.0
        public var resolution = 2.5
        public var source = 2.0
        /// Живость раздачи. Вес поднят после прогона на живых данных:
        /// при 1.5 автовыбор предпочёл раздачу на 18 ГБ с 19 сидами
        /// заметно более живым вариантам. Нескачанный фильм в лучшем
        /// качестве хуже скачанного в чуть худшем.
        public var health = 2.6
        public var sizeFit = 1.2
        public var studio = 1.0
        public var freshness = 0.5
        public var trackerTrust = 0.3

        /// Штрафы. Экранка обычно отфильтрована раньше, но если
        /// пользователь включил их показ, она всё равно должна быть внизу.
        public var screenerPenalty = 5.0
        public var languagePenalty = 1.0
        public var collectionPenalty = 0.5
        /// Выход за бюджет размера — не «чуть хуже», а другое качество
        /// задачи: раздача, которая не поместится или не успеет
        /// прокачаться, бесполезна независимо от разрешения. Поэтому
        /// отдельный штраф, а не малый вес у `sizeFit`.
        public var oversizePenalty = 4.0
        /// Отдельный штраф за раздачу на грани жизни. Логарифмическая
        /// шкала `health` сама по себе слишком мягко отличает 15 сидов
        /// от 150, а для больших файлов это разница между «посмотрю
        /// сегодня» и «не дождусь».
        public var scarcePeersPenalty = 1.5
        /// Картинка, которую плеер покажет неправильно. Dolby Vision без
        /// HDR-основы VLC красит в зелёный и фиолетовый на любом
        /// устройстве; обычный HDR на телефоне выходит тусклым.
        public var dynamicRangePenalty = 3.0

        public init() {}
    }

    /// Разобранная оценка: итог и вклад каждой составляющей.
    /// Хранится целиком, потому что «почему эта раздача первая» —
    /// вопрос, который возникает и при отладке, и у пользователя.
    public struct Score: Sendable, Hashable, Comparable {
        public var total: Double
        public var parts: [Part]

        public struct Part: Sendable, Hashable {
            public let name: String
            /// Нормированное значение, 0...1 (у штрафов — отрицательное).
            public let raw: Double
            public let weighted: Double
        }

        public static func < (a: Score, b: Score) -> Bool { a.total < b.total }
    }

    public var weights: Weights

    public init(weights: Weights = Weights()) {
        self.weights = weights
    }

    // MARK: - Публичный интерфейс

    public func rank(
        _ candidates: [TorrentCandidate],
        preferences: RankingPreferences = .default
    ) -> [TorrentCandidate] {
        candidates
            .filter { preferences.allowScreeners || !$0.parsed.isScreener }
            .map { ($0, score($0, preferences: preferences)) }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
    }

    public func score(
        _ candidate: TorrentCandidate,
        preferences: RankingPreferences = .default
    ) -> Score {
        let r = candidate.parsed
        var parts: [Score.Part] = []

        func add(_ name: String, _ raw: Double, _ weight: Double) {
            parts.append(.init(name: name, raw: raw, weighted: raw * weight))
        }

        add("озвучка", voiceScore(r, preferences), weights.voice)
        add("разрешение", resolutionScore(r, preferences), weights.resolution)
        add("источник", Double(r.source?.tier ?? 50) / 100, weights.source)
        add("сиды", healthScore(candidate), weights.health)
        add("размер", sizeScore(candidate, preferences), weights.sizeFit)
        if let overshoot = oversize(candidate, preferences) {
            add("превышен бюджет", -overshoot, weights.oversizePenalty)
        }
        add("студия", studioScore(r, preferences), weights.studio)
        add("свежесть", freshnessScore(candidate), weights.freshness)
        add("трекер", candidate.tracker.trust, weights.trackerTrust)

        if let scarcity = scarcity(candidate) {
            add("мало сидов", -scarcity, weights.scarcePeersPenalty)
        }
        // Без данных о сидах раздача не должна обходить ту, где сиды
        // точно есть, пусть и немного: живая с шестью сидами лучше
        // «неизвестной», которая чаще всего мертва.
        if candidate.health == .unknown {
            add("нет данных о сидах", -0.3, weights.scarcePeersPenalty)
        }
        if let risk = displayRisk(r, preferences) {
            add("картинка", -risk, weights.dynamicRangePenalty)
        }
        if r.isScreener { add("экранка", -1, weights.screenerPenalty) }
        if r.language != preferences.language && r.language != .ru {
            add("язык", -1, weights.languagePenalty)
        }
        if r.flags.contains(.collection) {
            add("сборник", -1, weights.collectionPenalty)
        }

        return Score(total: parts.reduce(0) { $0 + $1.weighted }, parts: parts)
    }

    // MARK: - Составляющие

    /// Чем выше в списке предпочтений нашлась озвучка, тем лучше.
    /// Учитывается только лучшая из найденных: раздача с дубляжом и
    /// оригиналом не должна проигрывать раздаче с одним дубляжом.
    private func voiceScore(_ r: ParsedRelease, _ p: RankingPreferences) -> Double {
        let keys = r.voiceKeys
        guard !p.voiceOrder.isEmpty else { return 0.3 }
        // Неизвестная озвучка — не «плохая», а неизвестная: раздача
        // остаётся доступной, но уступает тем, про которые понятно.
        if keys.contains(where: { $0.group == .unknown }) { return 0.25 }

        // Дорожка на нужном языке всегда лучше той же группы на чужом.
        for (index, group) in p.voiceOrder.enumerated() {
            if keys.contains(where: { $0.matches(group: group, language: p.language) }) {
                return 1 - Double(index) / Double(max(1, p.voiceOrder.count))
            }
        }
        for (index, group) in p.voiceOrder.enumerated() {
            if keys.contains(where: { $0.group == group }) {
                return (1 - Double(index) / Double(max(1, p.voiceOrder.count))) * 0.5
            }
        }
        return 0
    }

    /// Насколько плеер исказит картинку, 0...1.
    private func displayRisk(_ r: ParsedRelease, _ p: RankingPreferences) -> Double? {
        switch r.dynamicRange {
        case .dolbyVision: 1
        case .hdr10, .hdr10plus, .hlg: p.avoidsHDR ? 0.35 : nil
        default: nil
        }
    }

    /// Выведенное разрешение подтягивается к середине: у него заведомо
    /// выше разброс, и доверять ему как явному нельзя.
    private func resolutionScore(_ r: ParsedRelease, _ p: RankingPreferences) -> Double {
        guard let resolution = r.resolution else { return 0.4 }
        let steps = Resolution.allCases
        var value: Double

        // На телефоне «лучшее» — Full HD: 4K там неотличим, а весит втрое.
        if let wanted = p.preferredResolution ?? (p.compactScreen ? .fhd1080 : nil) {
            guard let a = steps.firstIndex(of: resolution),
                  let b = steps.firstIndex(of: wanted) else { return 0.4 }
            // Выше нужного — не польза, а лишние гигабайты, но и не провал.
            value = a >= b ? 1 - Double(a - b) * 0.15 : 1 - Double(b - a) * 0.35
        } else {
            value = switch resolution {
            case .uhd2160: 1.0
            case .fhd1080: 0.85
            case .hd720: 0.5
            case .sd480: 0.15
            }
        }
        value = max(0, min(1, value))
        return r.resolutionConfidence == .inferred ? 0.5 + (value - 0.5) * 0.6 : value
    }

    /// Живость с потолком: важно не «сколько сидов», а «хватит ли их на
    /// одну серию такого размера».
    ///
    /// Раньше шкала была чистым логарифмом без потолка, и 42 сида всегда
    /// выигрывали у восьми — даже когда восьми сидов с одиннадцатью
    /// качающими хватало на Full HD с запасом. Из-за этого лист предлагал
    /// HD там, где Full HD шёл без единой паузы. Теперь до «достаточно»
    /// шкала растёт круто, а дальше — едва заметно, и выигрывает качество.
    private func healthScore(_ c: TorrentCandidate) -> Double {
        switch c.health {
        // «Нет данных» чаще значит мёртвую раздачу, чем живую: на живых
        // данных у таких раздач пиров почти не находилось. Примерно как
        // шесть сидов — не наказание, но и не фора.
        case .unknown: return 0.3
        default:
            let peers = c.effectivePeers
            let enough = Self.enoughPeers(c)
            let toEnough = min(1, log(1 + peers) / log(1 + enough))
            // Сверх «достаточно» — небольшая прибавка: запас не вредит,
            // но качество кадра важнее лишней сотни сидов.
            let surplus = max(0, min(1, log10(1 + peers) / log10(500)))
            return toEnough * 0.85 + surplus * 0.15
        }
    }

    /// Сколько пиров достаточно, чтобы серия или фильм шли без пауз:
    /// по три на гигабайт того, что реально качается, но не меньше шести
    /// и не больше сорока.
    static func enoughPeers(_ c: TorrentCandidate) -> Double {
        let gigabytes = Double(watchedBytes(c)) / 1_000_000_000
        return max(6, min(40, gigabytes * 3))
    }

    /// Насколько раздача рискует не прокачаться, 0...1.
    ///
    /// Учитывает и размер: тридцать сидов на файл в два гигабайта —
    /// нормально, на восемнадцать — уже повод искать другое.
    private func scarcity(_ c: TorrentCandidate) -> Double? {
        guard c.health != .unknown, c.seeders < 60 else { return nil }
        let gigabytes = max(1, Double(Self.watchedBytes(c)) / 1_000_000_000)
        let seedersPerGigabyte = c.effectivePeers / gigabytes
        guard seedersPerGigabyte < 4 else { return nil }
        return min(1, 1 - seedersPerGigabyte / 4)
    }

    /// Сколько придётся качать, чтобы посмотреть одну серию или фильм.
    ///
    /// Из сезонного пака качается только нужная серия, поэтому его размер
    /// делится на число серий. Раньше пак третьего сезона на 24 ГБ
    /// (по 1,8 ГБ на серию) получал штраф «не помещается», и наверх
    /// выходили мёртвые раздачи худшего качества.
    static func watchedBytes(_ c: TorrentCandidate) -> Int64 {
        let r = c.parsed
        guard r.isSeries else { return c.sizeBytes }
        let episodes: Int
        if let range = r.episodes, range.count > 1 {
            episodes = range.count
        } else if r.episodes == nil {
            // Серии не подписаны — считаем по сезонам, в среднем по десять.
            episodes = max(1, r.seasons.count) * 10
        } else {
            episodes = 1
        }
        return c.sizeBytes / Int64(episodes)
    }

    /// В рамках бюджета размер не важен.
    private func sizeScore(_ c: TorrentCandidate, _ p: RankingPreferences) -> Double {
        guard let budget = p.maxSizeBytes, budget > 0 else { return 0.7 }
        let ratio = Double(Self.watchedBytes(c)) / Double(budget)
        return ratio <= 1 ? 1 : max(0, 1 - (ratio - 1) * 1.5)
    }

    /// Насколько раздача вылезла за бюджет, 0...1. Двукратное превышение
    /// уже считается полным.
    private func oversize(_ c: TorrentCandidate, _ p: RankingPreferences) -> Double? {
        guard let budget = p.maxSizeBytes, budget > 0 else { return nil }
        let ratio = Double(Self.watchedBytes(c)) / Double(budget)
        guard ratio > 1 else { return nil }
        return min(1, ratio - 1)
    }

    private func studioScore(_ r: ParsedRelease, _ p: RankingPreferences) -> Double {
        guard !p.favoriteStudios.isEmpty else { return 0 }
        let studios = Set(r.voices.compactMap(\.studio))
        return studios.isDisjoint(with: p.favoriteStudios) ? 0 : 1
    }

    /// Свежие раздачи чаще живые и лучше оформлены. Через три года
    /// разница перестаёт что-либо значить.
    private func freshnessScore(_ c: TorrentCandidate) -> Double {
        guard let published = c.publishedAt else { return 0.5 }
        let years = -published.timeIntervalSinceNow / (365 * 24 * 3600)
        return max(0, min(1, 1 - years / 3))
    }
}
