import Foundation
import GrainCore

/// Внешняя дорожка: звук или субтитры отдельным файлом.
///
/// Существует потому, что часть раздач кладёт перевод рядом с видео, а не
/// внутрь контейнера: `S01/Goblin/101 Pilot.ac3` при `S01/101 Pilot.mkv`.
/// Без подгрузки такой дорожки зритель получит только оригинальный звук.
public struct ExternalTrack: Sendable, Hashable {
    public let file: TorrentFile
    /// Имя папки, в которой лежит дорожка. Чаще всего это и есть название
    /// студии или тип перевода: `Goblin`, `RUS Sub`, `Дубляж`.
    public let label: String?

    public init(file: TorrentFile, label: String?) {
        self.file = file
        self.label = label
    }
}

/// Одна серия со всем, что к ней относится.
public struct EpisodeEntry: Sendable, Hashable, Identifiable {
    public let season: Int?
    public let episode: Int
    public let video: TorrentFile
    public let audioTracks: [ExternalTrack]
    public let subtitles: [ExternalTrack]

    public var id: Int { video.id }

    public var label: String {
        if let season { return "S\(String(format: "%02d", season))E\(String(format: "%02d", episode))" }
        return String(localized: "Серия \(episode)")
    }
}

/// Раскладка файлов раздачи.
public struct MediaLayout: Sendable {
    public let episodes: [EpisodeEntry]
    /// Бонусы, вырезанные сцены, «как снимали».
    public let extras: [TorrentFile]
    /// Видео, которое не удалось привязать к серии. Показывается списком,
    /// чтобы у зрителя всегда оставался ручной выход.
    public let unmatched: [TorrentFile]
    public let confidence: Confidence?

    public var seasons: [Int] {
        Array(Set(episodes.compactMap(\.season))).sorted()
    }

    public func episodes(inSeason season: Int) -> [EpisodeEntry] {
        episodes.filter { $0.season == season }.sorted { $0.episode < $1.episode }
    }
}

/// Раскладывает файлы раздачи по сериям.
///
/// Самая грязная часть разбора: внутри раздачи файлы называются как угодно,
/// и единого формата нет. Правила ниже выведены из настоящих раздач, а не
/// придуманы, и идут от однозначных к рискованным.
public struct EpisodeMatcher: Sendable {

    public init() {}

    /// - Parameter expectedEpisodeCount: сколько серий в сезоне по данным
    ///   каталога. Нужен для позиционного запасного варианта, когда в
    ///   именах нет вообще никаких номеров.
    public func match(
        files: [TorrentFile],
        expectedEpisodeCount: Int? = nil
    ) -> MediaLayout {
        let videos = files.filter(\.isPlayableVideo)
        let extras = videos.filter { isExtra($0) }
        let candidates = videos
            .filter { !isExtra($0) }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }

        var entries: [(season: Int?, episode: Int, file: TorrentFile)] = []
        var unmatched: [TorrentFile] = []

        for file in candidates {
            if let number = number(in: file) {
                entries.append((number.season, number.episode, file))
            } else {
                unmatched.append(file)
            }
        }

        var confidence: Confidence? = entries.isEmpty ? nil : .explicit

        // Позиционный запасной вариант. Срабатывает, только когда номеров
        // нет ни у одного файла и число видео совпадает с числом серий по
        // каталогу — иначе раскладка была бы выдумкой.
        if entries.isEmpty,
           let expected = expectedEpisodeCount,
           candidates.count == expected {
            let season = candidates.compactMap { seasonFromFolders($0) }.first
            entries = candidates.enumerated().map { (season, $0.offset + 1, $0.element) }
            unmatched = []
            confidence = .inferred
        }

        let audio = files.filter { $0.isExternalAudio }
        let subtitles = files.filter(\.isSubtitle)

        let episodes = entries.map { entry in
            EpisodeEntry(
                season: entry.season,
                episode: entry.episode,
                video: entry.file,
                audioTracks: companions(of: entry.file, among: audio),
                subtitles: companions(of: entry.file, among: subtitles)
            )
        }
        .sorted {
            ($0.season ?? 0, $0.episode) < ($1.season ?? 0, $1.episode)
        }

        return MediaLayout(
            episodes: episodes,
            extras: extras,
            unmatched: unmatched,
            confidence: confidence
        )
    }

    // MARK: - Номер серии

    struct Number: Equatable {
        var season: Int?
        var episode: Int
    }

    /// Ищет номер сначала в имени файла, потом с оглядкой на папки.
    func number(in file: TorrentFile) -> Number? {
        let name = (file.path as NSString).lastPathComponent
        let folderSeason = seasonFromFolders(file)

        if let found = Patterns.seasonEpisode(in: name) {
            return Number(season: found.season ?? folderSeason, episode: found.episode)
        }
        // Сезон словами в самом имени: `3 сезон 7 серия`, `Сезон 3. Серия 07`.
        let stem = (name as NSString).deletingPathExtension
        let nameSeason = Patterns.season(in: stem)
        // Слитная нумерация `101 Pilot.mkv` в папке `S01`: первые цифры —
        // сезон, последние две — серия. Без сезона из папки такой номер
        // неотличим от сто первой серии сквозной нумерации, поэтому
        // правило работает только когда сезон уже известен.
        if let season = folderSeason, let episode = combinedNumber(in: name, season: season) {
            return Number(season: season, episode: episode)
        }
        if let episode = Patterns.bareEpisode(in: name) {
            return Number(season: nameSeason ?? folderSeason, episode: episode)
        }
        // Файлы, названные номером, в папке сезона: `Season 3/07. One Minute`.
        // Без известного сезона правило не работает — в фильмах `01. Intro`.
        if let season = folderSeason ?? nameSeason, let episode = Patterns.leadingEpisode(in: name),
           (1...99).contains(episode) {
            return Number(season: season, episode: episode)
        }
        return nil
    }

    // MARK: - Нужная серия

    /// Файл серии. Ненайденная серия — `nil`, а не первая попавшаяся:
    /// лучше честно сказать «нет», чем включить не то.
    ///
    /// По порядку: точное совпадение сезона и серии; серия без сезона —
    /// если такая в раздаче одна (сезонный пак без номеров сезона); и
    /// последним — позиция по порядку в папке нужного сезона, когда номеров
    /// в именах нет вовсе.
    public func file(season: Int, episode: Int, in layout: MediaLayout, files: [TorrentFile]) -> TorrentFile? {
        if let exact = layout.episodes.first(where: { $0.season == season && $0.episode == episode }) {
            return exact.video
        }
        let seasonless = layout.episodes.filter { $0.season == nil && $0.episode == episode }
        let otherSeasons = Set(layout.episodes.compactMap(\.season)).subtracting([season])
        if seasonless.count == 1, otherSeasons.isEmpty {
            return seasonless[0].video
        }
        // Папка нужного сезона, где ни у одного файла нет номера.
        let inFolder = files
            .filter { $0.isPlayableVideo && !isExtra($0) && seasonFromFolders($0) == season }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        let numbered = Set(layout.episodes.map(\.video.id))
        if !inFolder.isEmpty, inFolder.allSatisfy({ !numbered.contains($0.id) }), episode <= inFolder.count {
            return inFolder[episode - 1]
        }
        return nil
    }

    /// `101` при сезоне 1 -> серия 1; `211` при сезоне 2 -> серия 11.
    private func combinedNumber(in name: String, season: Int) -> Int? {
        let prefix = String(season)
        for match in Patterns.standaloneNumbers(in: name) {
            guard match.count == prefix.count + 2, match.hasPrefix(prefix) else { continue }
            guard let episode = Int(match.suffix(2)), episode >= 1, episode <= 99 else { continue }
            return episode
        }
        return nil
    }

    /// Сезон из имени любой из родительских папок: `S01`, `Season 3`,
    /// `Сезон 2` или просто `1`, как в раздачах с сезонами по папкам.
    func seasonFromFolders(_ file: TorrentFile) -> Int? {
        let components = file.path.split(separator: "/").dropLast().map(String.init)
        for component in components.reversed() {
            if let season = Patterns.season(in: component) { return season }
            if component.count <= 2, let bare = Int(component), (1...60).contains(bare) {
                return bare
            }
        }
        return nil
    }

    // MARK: - Отсев

    private static let extraFolders = [
        "bonus", "bonuses", "extra", "extras", "featurette", "featurettes",
        "special", "specials", "deleted", "behind the scenes", "making of",
        "доп", "дополнительные", "бонус", "бонусы", "допматериалы",
        "материалы", "трейлер", "trailer", "sample", "proof",
    ]

    /// Бонус или сэмпл, а не серия.
    ///
    /// Одного размера мало: «как снимали» в разобранной раздаче весит
    /// 649 МБ и порог по объёму его не отсечёт. Решает имя папки.
    func isExtra(_ file: TorrentFile) -> Bool {
        if file.looksLikeSample { return true }
        let lowered = file.path.lowercased()
        let folders = lowered.split(separator: "/").dropLast().map(String.init)
        for folder in folders {
            if Self.extraFolders.contains(where: { folder.contains($0) }) { return true }
        }
        let name = (lowered as NSString).lastPathComponent
        return Self.extraFolders.contains { name.hasPrefix($0) }
    }

    // MARK: - Внешние дорожки

    /// Привязывает звук и субтитры к серии по совпадению имени без
    /// расширения: `101 Pilot.mkv` и `Goblin/101 Pilot.ac3` — одна серия.
    private func companions(
        of video: TorrentFile,
        among files: [TorrentFile]
    ) -> [ExternalTrack] {
        let base = baseName(video.path)
        return files.compactMap { file in
            let candidate = baseName(file.path)
            guard candidate == base || candidate.hasPrefix(base) || base.hasPrefix(candidate)
            else { return nil }
            return ExternalTrack(file: file, label: parentFolder(file.path))
        }
    }

    private func baseName(_ path: String) -> String {
        ((path as NSString).lastPathComponent as NSString)
            .deletingPathExtension
            .lowercased()
            .trimmingCharacters(in: .whitespaces)
    }

    private func parentFolder(_ path: String) -> String? {
        let components = path.split(separator: "/").dropLast()
        return components.last.map(String.init)
    }
}
