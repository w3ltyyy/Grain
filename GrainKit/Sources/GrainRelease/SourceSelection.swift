import Foundation
import GrainCore

/// Состояние экрана выбора источника: озвучка сверху, качество снизу.
///
/// Двухуровневая структура нужна из-за того, что раздача неделима —
/// качество, размер и набор дорожек приходят одним пакетом. Плоский список
/// заставляет удерживать обе оси в голове, а сортировка «по лучшему» молча
/// меняет перевод при смене качества.
///
/// Ключевое свойство: группа озвучки — это **фильтр, а не разбиение**.
/// В одной раздаче часто несколько дорожек сразу, поэтому она попадает
/// в несколько групп, и перебор качества внутри выбранной группы не может
/// потерять выбранный перевод.
public struct SourceSelection: Sendable {

    /// Строка верхнего уровня.
    public struct VoiceOption: Sendable, Hashable, Identifiable {
        public let key: VoiceKey
        /// Сколько раздач содержит дорожку этой группы и языка.
        public let count: Int
        /// Лучшее разрешение, доступное в этой озвучке.
        public let bestResolution: Resolution?
        /// Студии, встречающиеся в этой группе, — для подписи в строке.
        public let studios: [String]

        public var id: VoiceKey { key }
        public var group: VoiceGroup { key.group }
        public var label: String { key.label }
    }

    /// То, о чём приложение обязано сказать вслух, а не умолчать.
    public enum Notice: Sendable, Hashable {
        /// В выбранной озвучке потолок ниже, чем есть вообще.
        /// Именно это сообщение не даёт смене качества молча поменять перевод.
        case betterResolutionElsewhere(
            hereMax: Resolution,
            voice: VoiceKey,
            thereMax: Resolution
        )
        /// Ни одной озвучки из списка предпочтений не нашлось.
        /// Показываем, что есть, вместо того чтобы прятать фильм.
        case noPreferredVoice(available: [VoiceKey])
        /// Раздачи есть, но все — экранки, а они скрыты настройкой.
        case onlyScreenersHidden(count: Int)
        case empty
    }

    public let voiceOptions: [VoiceOption]
    public let selectedVoice: VoiceKey?
    /// Раздачи выбранной озвучки, отранжированные.
    public let qualityOptions: [TorrentCandidate]
    public let selected: TorrentCandidate?
    public let notice: Notice?

    public var isEmpty: Bool { voiceOptions.isEmpty }
}

/// Собирает `SourceSelection` из плоского списка раздач.
public struct SourceSelector: Sendable {
    private let ranker: Ranker

    public init(ranker: Ranker = Ranker()) {
        self.ranker = ranker
    }

    /// - Parameters:
    ///   - voice: уже выбранная пользователем озвучка. Для сериала сюда
    ///     передаётся выбор, залипший на сезон: третья серия, внезапно
    ///     заговорившая другим голосом, — худший из возможных багов.
    ///   - keeping: ранее выбранная раздача. Если она всё ещё подходит
    ///     под озвучку, выбор сохраняется.
    public func select(
        from candidates: [TorrentCandidate],
        preferences: RankingPreferences = .default,
        voice: VoiceKey? = nil,
        keeping previous: InfoHash? = nil
    ) -> SourceSelection {
        let screeners = candidates.filter(\.parsed.isScreener).count
        let visible = candidates.filter { preferences.allowScreeners || !$0.parsed.isScreener }

        guard !visible.isEmpty else {
            return SourceSelection(
                voiceOptions: [], selectedVoice: nil, qualityOptions: [], selected: nil,
                notice: screeners > 0 ? .onlyScreenersHidden(count: screeners) : .empty
            )
        }

        let options = voiceOptions(from: visible, preferences: preferences)
        let chosen = voice.flatMap { key in options.contains { $0.key == key } ? key : nil }
            ?? preferred(in: options, preferences: preferences)
            ?? options.first?.key

        guard let chosen else {
            return SourceSelection(
                voiceOptions: options, selectedVoice: nil, qualityOptions: [],
                selected: nil, notice: .empty
            )
        }

        let inGroup = ranker.rank(
            visible.filter { $0.parsed.contains(chosen) },
            preferences: preferences
        )
        let selected = previous.flatMap { hash in inGroup.first { $0.infoHash == hash } }
            ?? inGroup.first

        return SourceSelection(
            voiceOptions: options,
            selectedVoice: chosen,
            qualityOptions: inGroup,
            selected: selected,
            notice: notice(for: chosen, options: options, preferences: preferences)
        )
    }

    // MARK: - Верхний уровень

    private func voiceOptions(
        from candidates: [TorrentCandidate],
        preferences: RankingPreferences
    ) -> [SourceSelection.VoiceOption] {
        var byKey: [VoiceKey: [TorrentCandidate]] = [:]
        for candidate in candidates {
            // Раздача попадает во все группы, дорожки которых содержит.
            for key in candidate.parsed.voiceKeys {
                byKey[key, default: []].append(candidate)
            }
        }

        return byKey
            .map { key, items in
                SourceSelection.VoiceOption(
                    key: key,
                    count: items.count,
                    bestResolution: items.compactMap(\.parsed.resolution).max(),
                    studios: studios(in: items, group: key.group)
                )
            }
            .sorted { a, b in
                let ra = rank(a.key, preferences)
                let rb = rank(b.key, preferences)
                return ra == rb ? a.count > b.count : ra < rb
            }
    }

    /// Позиция в списке предпочтений. Чужой язык всегда ниже родного,
    /// но не исчезает из списка.
    private func rank(_ key: VoiceKey, _ preferences: RankingPreferences) -> Int {
        let base = preferences.voiceOrder.firstIndex(of: key.group) ?? preferences.voiceOrder.count
        let matchesLanguage = key.matches(group: key.group, language: preferences.language)
        return matchesLanguage ? base : base + 100
    }

    private func preferred(
        in options: [SourceSelection.VoiceOption],
        preferences: RankingPreferences
    ) -> VoiceKey? {
        for group in preferences.voiceOrder {
            if let match = options.first(where: {
                $0.key.matches(group: group, language: preferences.language)
            }) {
                return match.key
            }
        }
        return nil
    }

    private func studios(in items: [TorrentCandidate], group: VoiceGroup) -> [String] {
        var counts: [String: Int] = [:]
        for item in items {
            for voice in item.parsed.voices where voice.kind.group == group {
                if let studio = voice.studio { counts[studio, default: 0] += 1 }
            }
        }
        return counts.sorted { $0.value > $1.value }.prefix(3).map(\.key)
    }

    // MARK: - Сообщения

    private func notice(
        for chosen: VoiceKey,
        options: [SourceSelection.VoiceOption],
        preferences: RankingPreferences
    ) -> SourceSelection.Notice? {
        if preferred(in: options, preferences: preferences) == nil {
            return .noPreferredVoice(available: options.map(\.key))
        }

        guard let here = options.first(where: { $0.key == chosen })?.bestResolution,
              let better = options
                .filter({ $0.key != chosen })
                .compactMap({ option in option.bestResolution.map { (option.key, $0) } })
                .max(by: { $0.1 < $1.1 }),
              better.1 > here
        else { return nil }

        return .betterResolutionElsewhere(hereMax: here, voice: better.0, thereMax: better.1)
    }
}
