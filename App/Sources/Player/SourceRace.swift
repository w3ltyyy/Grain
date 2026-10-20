import Foundation
import GrainCore
import GrainRelease
import GrainTorrent
import GrainLibrary

/// Несколько раздач, открытых в движке разом, и выбор живой.
///
/// Одна и та же механика нужна в трёх местах: на экране подготовки, при
/// подготовке следующей серии и при спасении застрявшей раздачи посреди
/// просмотра. Раньше в каждом месте был свой цикл, и в каждом — свои
/// ошибки: раздачи добавлялись по очереди, мёртвая раздача со списком
/// файлов побеждала, а при уходе с экрана проигравшие оставались в
/// движке и отъедали соединения у той, что играет.
@MainActor
final class SourceRace {

    struct Runner {
        let entry: RaceLineup.Entry
        let hash: String
        var state: EngineTorrent?
        var layout: MediaLayout?
        /// Нужный файл, когда список файлов уже пришёл. У сериала — файл
        /// нужной серии; нет его — раздача гонку не выиграет.
        var file: TorrentFile?

        var candidate: TorrentCandidate { entry.candidate }
        var isFallback: Bool { entry.isFallback }
        var hasFileList: Bool { !(state?.files.isEmpty ?? true) }
    }

    enum Outcome {
        case won(Runner)
        /// Все раздачи ответили, но нужной серии нет ни в одной. Раскладка
        /// первой — чтобы зритель мог выбрать серию сам.
        case missingEpisode(Runner)
        case timedOut
    }

    let client: TorrServerClient
    let target: EpisodeTarget?
    private(set) var runners: [Runner] = []
    /// Раздача нужна кому-то ещё — играет или качается в загрузки.
    private let isBusy: (String) -> Bool

    init(client: TorrServerClient, target: EpisodeTarget?, isBusy: @escaping (String) -> Bool) {
        self.client = client
        self.target = target
        self.isBusy = isBusy
    }

    var hashes: [String] { runners.map(\.hash) }

    /// Самая живая из открытых — её цифры показываются, пока идёт гонка.
    var liveliest: Runner? {
        runners.max { ($0.state?.activePeers ?? 0) < ($1.state?.activePeers ?? 0) }
    }

    // MARK: - Состав

    /// Добавляет раздачи в движок разом, а не по очереди: каждая
    /// добавляется за секунду-другую, и очередь съедала начало гонки.
    func open(_ entries: [RaceLineup.Entry]) async {
        let known = Set(runners.map(\.candidate.infoHash))
        let fresh = entries.filter { !known.contains($0.candidate.infoHash) }
        guard !fresh.isEmpty else { return }
        let client = client
        let added = await withTaskGroup(of: (Int, EngineTorrent?).self) { group in
            for (index, entry) in fresh.enumerated() {
                let link = entry.candidate.magnet, title = entry.candidate.title
                group.addTask { (index, try? await client.add(link: link, title: title)) }
            }
            var result: [Int: EngineTorrent] = [:]
            for await (index, torrent) in group { if let torrent { result[index] = torrent } }
            return result
        }
        for (index, entry) in fresh.enumerated() {
            guard let torrent = added[index], !runners.contains(where: { $0.hash == torrent.hash }) else { continue }
            runners.append(Runner(entry: entry, hash: torrent.hash, state: torrent))
        }
    }

    /// Свежие состояния всех раздач — тоже разом.
    func refresh() async {
        let client = client
        let states = await withTaskGroup(of: (String, EngineTorrent?).self) { group in
            for hash in hashes {
                group.addTask { (hash, try? await client.torrent(hash: hash)) }
            }
            var result: [String: EngineTorrent] = [:]
            for await (hash, state) in group { if let state { result[hash] = state } }
            return result
        }
        for index in runners.indices {
            guard let state = states[runners[index].hash] else { continue }
            runners[index].state = state
            // Раскладка считается один раз: список файлов не меняется.
            if runners[index].layout == nil, !state.files.isEmpty {
                let layout = EpisodeMatcher().match(files: state.files)
                runners[index].layout = layout
                runners[index].file = Self.file(in: state, layout: layout, candidate: runners[index].candidate, target: target)
            }
        }
    }

    /// Файл для просмотра. Для фильма — первый из раскладки или самый
    /// большой; для серии — только файл этой серии, без подмены.
    static func file(
        in torrent: EngineTorrent, layout: MediaLayout, candidate: TorrentCandidate, target: EpisodeTarget?
    ) -> TorrentFile? {
        guard let target else {
            return layout.episodes.first?.video ?? torrent.playableFiles.max { $0.length < $1.length }
        }
        if let found = EpisodeMatcher().file(
            season: target.season, episode: target.episode, in: layout, files: torrent.files
        ) {
            return found
        }
        // Раздача одной серии, у файла которой номер не подписан: годится,
        // только если сама раздача объявлена именно этой серией.
        let playable = torrent.playableFiles
        if layout.episodes.isEmpty, playable.count == 1,
           candidate.parsed.episodes == target.episode...target.episode {
            return playable.first
        }
        return nil
    }

    var probes: [CandidateRace.Probe] {
        runners.enumerated().map { index, runner in
            CandidateRace.Probe(
                index: index,
                hasFiles: runner.file != nil,
                activePeers: runner.state?.activePeers ?? 0,
                seeders: runner.state?.connectedSeeders ?? 0,
                speed: runner.state?.downloadSpeed ?? 0,
                isFallback: runner.isFallback
            )
        }
    }

    // MARK: - Гонка

    /// Ждёт победителя.
    ///
    /// - Parameters:
    ///   - reinforcements: раздачи, которые подмешиваются в гонку, если за
    ///     восемь секунд никто не ожил. Нужны «Продолжить просмотр»: там
    ///     известна одна раздача, и если она умерла, раньше экран просто
    ///     ждал две минуты.
    ///   - onTick: после каждого опроса — для экрана.
    func run(
        timeout: TimeInterval,
        poll: Duration = .milliseconds(600),
        patience: TimeInterval = 6,
        reinforcements: Task<[RaceLineup.Entry], Never>? = nil,
        onTick: (SourceRace, TimeInterval) -> Void = { _, _ in }
    ) async throws -> Outcome {
        let started = Date()
        var reinforced = reinforcements == nil
        while Date().timeIntervalSince(started) < timeout {
            try Task.checkCancellation()
            await refresh()
            let waited = Date().timeIntervalSince(started)
            onTick(self, waited)

            if let winner = CandidateRace.winner(probes, waited: waited, patience: patience) {
                return .won(runners[winner])
            }
            // Все ответили списком файлов, а серии нет ни у кого — ждать
            // нечего, а подкрепление может её и привезти.
            if reinforced, !runners.isEmpty, runners.allSatisfy(\.hasFileList),
               runners.allSatisfy({ $0.file == nil }) {
                return .missingEpisode(runners[0])
            }
            if !reinforced, waited >= 8, let reinforcements {
                reinforced = true
                await open(await reinforcements.value)
            }
            try await Task.sleep(for: poll)
        }
        return .timedOut
    }

    // MARK: - Уборка

    /// Выгружает всех, кроме оставленных и занятых.
    func drop(keeping keep: Set<String> = []) {
        let client = client
        let doomed = runners.filter { !keep.contains($0.hash) && !isBusy($0.hash) }.map(\.hash)
        runners.removeAll { doomed.contains($0.hash) }
        guard !doomed.isEmpty else { return }
        Task.detached {
            for hash in doomed { try? await client.drop(hash: hash) }
        }
    }

    /// То же, но с ожиданием — когда эти же раздачи сейчас добавятся
    /// заново и запоздавшая выгрузка выбила бы их.
    func dropAll() async {
        let doomed = runners.filter { !isBusy($0.hash) }.map(\.hash)
        runners.removeAll()
        for hash in doomed { try? await client.drop(hash: hash) }
    }

    /// Убирает раздачу из гонки, не выгружая из движка: она стала основной.
    func detach(_ hash: String) {
        runners.removeAll { $0.hash == hash }
    }
}

extension SourceRace {
    /// Состав гонки для сессии просмотра.
    static func lineup(for session: WatchSession) -> [RaceLineup.Entry] {
        RaceLineup.make(primary: session.candidate, alternates: session.alternates, reserves: session.reserves)
    }
}
