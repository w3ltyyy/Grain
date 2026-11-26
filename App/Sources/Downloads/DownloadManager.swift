import SwiftUI
import Network
import GrainCore
import GrainTorrent
import GrainLibrary

/// Что скачать: фильм или одна серия. Раздача ещё не открыта — файл внутри
/// неё найдёт очередь, когда дойдёт до этой записи.
struct DownloadPlan {
    let session: WatchSession
    /// «Сезон 1 · Серия 3», у фильма пусто.
    let details: String
    /// Оценка размера: точный станет известен, когда откроется раздача.
    let expectedBytes: Int64
}

/// Загрузки для просмотра без интернета.
///
/// Файл читается из встроенного движка тем же потоком, что и при
/// просмотре, и пишется на диск. Движок живёт внутри приложения: свёрнутому
/// оно качает, пока время даёт система (``BackgroundDownloads``), а где она
/// его не даёт — экран на время загрузки не гаснет сам. Оборванная загрузка продолжается с того же байта, а после перезапуска
/// приложения — сама.
///
/// В очереди бывают и записи без файла — серии, выбранные в карточке
/// списком: раздачу каждой очередь открывает сама, а если та не отвечает,
/// берёт запасную того же перевода.
@MainActor
@Observable
final class DownloadManager {

    private(set) var records: [DownloadRecord] = []
    /// Скорость активной загрузки, байт/с.
    private(set) var speed: Double = 0
    /// Сколько скачано прямо сейчас — отдельно от `records`. Ход загрузки
    /// меняется дважды в секунду, и раньше вместе с ним перерисовывалось
    /// всё, что читает список: панель вкладок, карточка тайтла, главная.
    /// Теперь ход читают только индикаторы — через `fresh(_:)`, — а список
    /// меняется, когда меняется статус.
    private(set) var live: [UUID: Int64] = [:]
    /// Сколько загрузок активно. Хранится, а не вычисляется: значок вкладки
    /// не должен перечитывать список на каждом шаге.
    private(set) var activeCount = 0
    /// Почему очередь стоит, хотя в ней есть что качать.
    private(set) var hold: Hold?

    enum Hold: Equatable {
        case offline, waitingForWiFi

        var message: String {
            switch self {
            case .offline: String(localized: "Нет подключения к интернету")
            case .waitingForWiFi: String(localized: "Ожидание Wi‑Fi")
            }
        }
    }

    /// Откуда брать движок. Задаётся моделью приложения.
    @ObservationIgnored var clientProvider: (() async throws -> TorrServerClient)?
    /// Загрузка завершилась — для уведомления.
    @ObservationIgnored var onFinished: ((DownloadRecord) -> Void)?
    /// Раздачу держит плеер — очереди её выгружать нельзя.
    @ObservationIgnored var isPlaying: ((String) -> Bool)?

    @ObservationIgnored private var worker: DownloadWorker?
    @ObservationIgnored private var preparing: Task<Void, Never>?
    @ObservationIgnored private var preparingID: UUID?
    @ObservationIgnored private var lastSample: (date: Date, bytes: Int64)?
    @ObservationIgnored private var lastSave = Date.distantPast
    /// Сколько байт было, когда загрузка стартовала: поток, оборвавшийся на
    /// том же месте, не перезапускается по кругу.
    @ObservationIgnored private var startBytes: [UUID: Int64] = [:]
    @ObservationIgnored private let pathMonitor = NWPathMonitor()
    @ObservationIgnored private var online = true
    @ObservationIgnored private var cellular = false
    #if os(macOS)
    /// Mac не засыпает, пока идут загрузки.
    @ObservationIgnored private var sleepGuard: NSObjectProtocol?
    #else
    @ObservationIgnored private let background = BackgroundDownloads()
    /// Что уже было в очереди с её начала.
    @ObservationIgnored private var batch: Set<UUID> = []
    #endif

    static let cellularKey = "downloadsOnCellular"

    static let directory: URL = {
        let url = AppFolder.root.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        // Гигабайты фильмов в резервной копии iCloud никому не нужны.
        var excluded = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? excluded.setResourceValues(values)
        return url
    }()

    private static let indexURL = directory.appendingPathComponent("Downloads.json")

    init() {
        if let data = try? Data(contentsOf: Self.indexURL),
           let stored = try? JSONDecoder().decode([DownloadRecord].self, from: data) {
            records = DownloadPlanner.afterRelaunch(stored)
        }
        recount()
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            let cellular = path.usesInterfaceType(.cellular) && !path.usesInterfaceType(.wifi)
            Task { @MainActor in self?.networkChanged(online: online, cellular: cellular) }
        }
        pathMonitor.start(queue: DispatchQueue(label: "app.grain.downloads.network"))
        #if os(iOS)
        background.onExpire = { [weak self] in self?.suspend() }
        #endif
    }

    // MARK: - Состояние

    func localURL(_ record: DownloadRecord) -> URL {
        Self.directory.appendingPathComponent(record.localName)
    }

    func record(infoHash: InfoHash, fileID: Int) -> DownloadRecord? {
        records.first { $0.matches(infoHash: infoHash, fileID: fileID) }
    }

    /// Загрузка серии или фильма, какой бы раздачей она ни шла.
    func record(titleKey: String, season: Int?, episode: Int?) -> DownloadRecord? {
        records.first { $0.covers(titleKey: titleKey, season: season, episode: episode) }
    }

    /// Скачанный файл серии или фильма, если он на месте.
    func finished(titleKey: String, season: Int?, episode: Int?) -> DownloadRecord? {
        guard let found = records.first(where: {
            $0.isFinished && $0.covers(titleKey: titleKey, season: season, episode: episode)
        }) else { return nil }
        return FileManager.default.fileExists(atPath: localURL(found).path) ? found : nil
    }

    func records(titleKey: String) -> [DownloadRecord] {
        records.filter { $0.titleKey == titleKey }
    }

    /// Раздача сейчас качается — подготовке нельзя её выгружать.
    func isBusy(hash: String) -> Bool {
        records.contains { $0.isActive && $0.candidate.infoHash.value.lowercased() == hash.lowercased() }
    }

    /// Запись с текущим ходом загрузки — для индикаторов.
    func fresh(_ record: DownloadRecord) -> DownloadRecord {
        guard let bytes = live[record.id], bytes != record.receivedBytes else { return record }
        var copy = record
        copy.receivedBytes = bytes
        return copy
    }
    var isPaused: Bool { activeCount == 0 && records.contains { $0.status == .paused } }

    // MARK: - Действия

    enum EnqueueError: Error {
        case noRoom(needed: Int64, available: Int64)

        var message: String {
            switch self {
            case .noRoom(let needed, let available):
                String(localized: "Недостаточно места: нужно \(ByteCountFormatter.string(fromByteCount: needed, countStyle: .file)), свободно \(ByteCountFormatter.string(fromByteCount: available, countStyle: .file)).")
            }
        }
    }

    @discardableResult
    func enqueue(
        session: WatchSession, file: TorrentFile, details: String,
        season: Int?, episode: Int?
    ) throws -> DownloadRecord {
        if let existing = record(infoHash: session.candidate.infoHash, fileID: file.id)
            ?? record(titleKey: session.titleKey, season: season, episode: episode) {
            if case .failed = existing.status { resume(existing) }
            return existing
        }
        try checkRoom(for: file.length)
        let record = DownloadRecord(
            titleKey: session.titleKey,
            item: session.item,
            title: session.item?.title ?? session.candidate.title,
            details: details,
            season: season,
            episode: episode,
            candidate: session.candidate,
            voice: session.voice,
            fileID: file.id,
            fileName: file.name,
            totalBytes: file.length,
            alternates: session.alternates
        )
        records.append(record)
        recount()
        save()
        startNext()
        return record
    }

    /// Ставит в очередь фильм или несколько серий сразу. Уже скачанное и
    /// то, что уже в очереди, второй раз не добавляется.
    func enqueue(_ plans: [DownloadPlan]) throws {
        let fresh = plans.filter { plan in
            let target = plan.session.target
            guard let existing = record(titleKey: plan.session.titleKey, season: target?.season, episode: target?.episode)
            else { return true }
            if case .failed = existing.status { resume(existing) }
            return false
        }
        try checkRoom(for: fresh.reduce(0) { $0 + $1.expectedBytes })
        let now = Date()
        for (index, plan) in fresh.enumerated() {
            let session = plan.session
            records.append(DownloadRecord(
                titleKey: session.titleKey,
                item: session.item,
                title: session.item?.title ?? session.candidate.title,
                details: plan.details,
                season: session.target?.season,
                episode: session.target?.episode,
                candidate: session.candidate,
                voice: session.voice,
                fileID: DownloadRecord.unresolvedFile,
                fileName: "",
                totalBytes: plan.expectedBytes,
                // Порядок серий сохраняется и в очереди.
                createdAt: now.addingTimeInterval(Double(index) * 0.001),
                alternates: session.alternates
            ))
        }
        recount()
        save()
        startNext()
    }

    private func checkRoom(for bytes: Int64) throws {
        let available = Self.availableSpace()
        let pending = DownloadPlanner.pending(in: records.map(fresh))
        guard DownloadPlanner.hasRoom(available: available - pending, needed: bytes) else {
            throw EnqueueError.noRoom(needed: bytes + pending, available: available)
        }
    }

    func pause(_ record: DownloadRecord) {
        update(record.id) { $0.status = .paused }
        stop(record.id)
        startNext()
    }

    func resume(_ record: DownloadRecord) {
        update(record.id) { $0.status = .queued }
        startBytes[record.id] = nil
        startNext()
    }

    func pauseAll() {
        for record in records where record.isActive {
            update(record.id) { $0.status = .paused }
            stop(record.id)
        }
        refreshIdleTimer()
    }

    func resumeAll() {
        for record in records where record.status == .paused { update(record.id) { $0.status = .queued } }
        startNext()
    }

    func delete(_ record: DownloadRecord) {
        delete([record])
    }

    func delete(_ doomed: [DownloadRecord]) {
        for record in doomed {
            stop(record.id)
            try? FileManager.default.removeItem(at: localURL(record))
        }
        let ids = Set(doomed.map(\.id))
        records.removeAll { ids.contains($0.id) }
        for id in ids { live[id] = nil }
        recount()
        save()
        startNext()
    }

    /// Вызывается при возврате приложения на экран: движок мог остановиться.
    func wake() { startNext() }

    /// Время в фоне кончилось: текущая загрузка встаёт в очередь на том же
    /// байте и продолжится, когда приложение откроют.
    private func suspend() {
        guard let id = worker?.id ?? preparingID else { return }
        stop(id)
        if current(id)?.status == .downloading { update(id) { $0.status = .queued } }
        save()
    }

    /// Настройка «По сотовой сети» поменялась.
    func policyChanged() { networkChanged(online: online, cellular: cellular) }

    // MARK: - Сеть

    private func networkChanged(online: Bool, cellular: Bool) {
        self.online = online
        self.cellular = cellular
        // Ушли на сотовую, а качать по ней нельзя — ставим на ожидание.
        if currentHold != nil, let id = worker?.id ?? preparingID {
            stop(id)
            if current(id)?.status == .downloading { update(id) { $0.status = .queued } }
        }
        startNext()
    }

    private var currentHold: Hold? {
        if !online { return .offline }
        if cellular, !UserDefaults.standard.bool(forKey: Self.cellularKey) { return .waitingForWiFi }
        return nil
    }

    // MARK: - Очередь

    private func startNext() {
        refreshIdleTimer()
        hold = records.contains(where: { $0.status == .queued }) ? currentHold : nil
        guard hold == nil, worker == nil, preparing == nil,
              let next = DownloadPlanner.next(in: records) else { return }
        update(next.id) { $0.status = .downloading }
        preparingID = next.id
        preparing = Task { await start(next) }
    }

    private func start(_ record: DownloadRecord) async {
        let id = record.id
        defer {
            if preparingID == id {
                preparing = nil
                preparingID = nil
            }
        }
        do {
            guard let clientProvider else { throw CancellationError() }
            let client = try await clientProvider()
            let hash = try await resolve(record, client: client)
            try Task.checkCancellation()
            guard let ready = current(id), ready.status == .downloading else { return }

            guard DownloadPlanner.hasRoom(
                available: Self.availableSpace(), needed: ready.totalBytes,
                alreadyReceived: ready.receivedBytes, reserve: 1 << 28
            ) else { throw DownloadFailure.noSpace }

            let url = client.streamURL(hash: hash, fileID: ready.fileID, name: ready.fileName)
            let worker = DownloadWorker(
                id: id,
                fileURL: localURL(ready),
                onProgress: { [weak self] bytes in
                    Task { @MainActor in self?.progress(id, bytes) }
                },
                onFinish: { [weak self] bytes, error in
                    Task { @MainActor in self?.finish(id, bytes, error) }
                }
            )
            self.worker = worker
            lastSample = nil
            startBytes[id] = ready.receivedBytes
            worker.start(url: url)
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            preparing = nil
            preparingID = nil
            fail(id, Self.message(for: error))
        }
    }

    /// Открывает раздачу и находит в ней файл. Основная не ответила —
    /// открываются запасные, и берётся та, что оживёт первой.
    private func resolve(_ record: DownloadRecord, client: TorrServerClient) async throws -> String {
        // Файл известен (или уже начат): та же раздача, с трекерами из
        // магнита — после перезапуска движок о ней ничего не помнит.
        if record.isResolved {
            let patience: TimeInterval = record.receivedBytes == 0 && !(record.alternates ?? []).isEmpty ? 45 : 120
            if let hash = try await open(record.candidate, client: client, patience: patience, title: record.title) {
                return hash
            }
            guard record.receivedBytes == 0, !(record.alternates ?? []).isEmpty else { throw DownloadFailure.noAnswer }
        }

        let target = record.season.flatMap { s in record.episode.map { EpisodeTarget(season: s, episode: $0) } }
        let race = SourceRace(client: client, target: target) { [weak self] hash in
            self?.isBusy(hash: hash) == true || self?.isPlaying?(hash) == true
        }
        await race.open(RaceLineup.make(
            primary: record.candidate, alternates: record.alternates ?? [], reserves: []
        ))
        let outcome: SourceRace.Outcome
        do {
            outcome = try await race.run(timeout: 120, poll: .seconds(1))
        } catch {
            race.drop()
            throw error
        }
        switch outcome {
        case .won(let winner):
            guard let file = winner.file else {
                race.drop()
                throw DownloadFailure.noFile
            }
            race.detach(winner.hash)
            race.drop()
            update(record.id) {
                $0.candidate = winner.candidate
                $0.alternates = ([record.candidate] + (record.alternates ?? []))
                    .filter { $0.infoHash != winner.candidate.infoHash }
                $0.fileID = file.id
                $0.fileName = file.name
                $0.totalBytes = file.length
            }
            return winner.hash
        case .missingEpisode:
            race.drop()
            throw DownloadFailure.noFile
        case .timedOut:
            race.drop()
            throw DownloadFailure.noAnswer
        }
    }

    private func open(
        _ candidate: TorrentCandidate, client: TorrServerClient, patience: TimeInterval, title: String
    ) async throws -> String? {
        let added = try await client.add(link: candidate.magnet, title: title)
        let deadline = Date().addingTimeInterval(patience)
        var info = added
        while info.files.isEmpty, Date() < deadline {
            try await Task.sleep(for: .seconds(1))
            info = (try? await client.torrent(hash: added.hash)) ?? info
        }
        return info.files.isEmpty ? nil : added.hash
    }

    private func progress(_ id: UUID, _ bytes: Int64) {
        guard worker?.id == id else { return }
        live[id] = bytes
        let now = Date()
        if let sample = lastSample, now.timeIntervalSince(sample.date) >= 1 {
            let instant = Double(bytes - sample.bytes) / now.timeIntervalSince(sample.date)
            speed = speed == 0 ? instant : speed * 0.7 + instant * 0.3
            lastSample = (now, bytes)
        } else if lastSample == nil {
            lastSample = (now, bytes)
        }
        reportBackground()
        // Индекс на диск — не чаще раза в пять секунд: байты и так на месте.
        if now.timeIntervalSince(lastSave) > 5 { save() }
    }

    private func finish(_ id: UUID, _ bytes: Int64, _ error: Error?) {
        guard worker?.id == id else { return }
        worker = nil
        speed = 0
        guard let record = current(id) else { startNext(); return }
        update(id) { $0.receivedBytes = bytes }
        if DownloadPlanner.isComplete(received: bytes, total: record.totalBytes) {
            startBytes[id] = nil
            update(id) { $0.status = .finished }
            if let done = current(id) {
                onFinished?(done)
                releaseIfIdle(done.candidate)
            }
        } else if record.status == .downloading {
            if let error {
                // Пропал интернет — это не ошибка загрузки: докачает сама.
                if currentHold != nil {
                    update(id) { $0.status = .queued }
                } else {
                    fail(id, Self.message(for: error))
                    return
                }
            } else if bytes > startBytes[id] ?? 0 {
                // Поток закрылся раньше времени: докачка продолжится с
                // этого же байта.
                update(id) { $0.status = .queued }
            } else {
                fail(id, DownloadFailure.interrupted.message)
                return
            }
        }
        startNext()
    }

    /// Раздача больше ничего не качает и её не смотрят — движок свободен.
    private func releaseIfIdle(_ candidate: TorrentCandidate) {
        let hash = candidate.infoHash.value
        guard !isBusy(hash: hash), isPlaying?(hash) != true, let clientProvider else { return }
        Task { try? await (try await clientProvider()).drop(hash: hash.lowercased()) }
    }

    /// Одна загрузка не удалась — очередь идёт дальше.
    private func fail(_ id: UUID, _ message: String) {
        GrainLog.playback.error("Загрузка: \(message, privacy: .public)")
        // Без сети «не ответила» любая раздача — ждём сеть, а не ошибку.
        if currentHold != nil {
            update(id) { $0.status = .queued }
        } else {
            update(id) { $0.status = .failed(message) }
        }
        stop(id)
        startNext()
    }

    private func stop(_ id: UUID) {
        if worker?.id == id {
            worker?.cancel()
            worker = nil
            speed = 0
        }
        if preparingID == id {
            preparing?.cancel()
            preparing = nil
            preparingID = nil
        }
    }

    private static func message(for error: Error) -> String {
        switch error {
        case let failure as DownloadFailure: return failure.message
        case let error as TorrServerClient.ClientError: return error.message
        default: break
        }
        let cocoa = error as NSError
        let outOfSpace = cocoa.domain == NSCocoaErrorDomain && cocoa.code == NSFileWriteOutOfSpaceError
            || cocoa.domain == NSPOSIXErrorDomain && cocoa.code == Int(ENOSPC)
        if outOfSpace { return DownloadFailure.noSpace.message }
        if (error as? URLError)?.code == .timedOut { return DownloadFailure.noAnswer.message }
        return DownloadFailure.interrupted.message
    }

    // MARK: - Хранение

    private func current(_ id: UUID) -> DownloadRecord? {
        records.first { $0.id == id }.map(fresh)
    }

    private func update(_ id: UUID, persist: Bool = true, _ change: (inout DownloadRecord) -> Void) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        // Сначала — накопленный ход: статус меняется вместе с ним.
        var record = fresh(records[index])
        change(&record)
        records[index] = record
        recount()
        if persist { save() }
    }

    private func recount() {
        let count = records.filter(\.isActive).count
        if count != activeCount { activeCount = count }
    }

    private func save() {
        lastSave = Date()
        guard let data = try? JSONEncoder().encode(records.map(fresh)) else { return }
        try? data.write(to: Self.indexURL, options: .atomic)
    }

    /// Пока идёт загрузка, экран не гаснет сам: иначе телефон уснёт,
    /// движок остановится вместе с приложением и загрузка встанет.
    private func refreshIdleTimer() {
        let busy = records.contains { $0.isActive } && currentHold == nil
        reportBackground()
        #if os(iOS)
        // Время в фоне есть — экрану можно гаснуть.
        UIApplication.shared.isIdleTimerDisabled = busy && !background.isRunning
        #else
        // Mac не засыпает, пока качаются загрузки.
        if busy, sleepGuard == nil {
            sleepGuard = ProcessInfo.processInfo.beginActivity(
                options: [.idleSystemSleepDisabled, .userInitiated], reason: "Загрузки Grain"
            )
        } else if !busy, let guardToken = sleepGuard {
            ProcessInfo.processInfo.endActivity(guardToken)
            sleepGuard = nil
        }
        #endif
    }

    /// Что качается сейчас — для прогресса на экране блокировки.
    private func reportBackground() {
        #if os(iOS)
        let active = records.filter(\.isActive)
        guard let shown = active.first(where: { $0.status == .downloading }) ?? active.first, currentHold == nil else {
            batch = []
            return background.update(nil)
        }
        // Доля — по всей очереди вместе с уже скачанным из неё: полоса не
        // прыгает назад после каждой серии.
        batch.formUnion(active.map(\.id))
        let whole = records.filter { batch.contains($0.id) && ($0.isActive || $0.isFinished) }
        let total = whole.reduce(0) { $0 + $1.totalBytes }
        let received = whole.reduce(0) { $0 + fresh($1).receivedBytes }
        var details = [shown.details].filter { !$0.isEmpty }
        if active.count > 1 { details.append(String(localized: "Осталось загрузок: \(active.count)")) }
        if details.isEmpty {
            details = [ByteCountFormatter.string(fromByteCount: total, countStyle: .file)]
        }
        background.update(.init(title: shown.title, subtitle: details.joined(separator: " · "), received: received, total: total))
        #endif
    }

    static func availableSpace() -> Int64 {
        let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }
}

/// Почему загрузка не удалась — словами для зрителя.
enum DownloadFailure: Error {
    case noAnswer, noFile, interrupted, noSpace, rejected

    var message: String {
        switch self {
        case .noAnswer: String(localized: "Раздача не отвечает")
        case .noFile: String(localized: "Нужной серии в раздаче нет")
        case .interrupted: String(localized: "Загрузка прервана")
        case .noSpace: String(localized: "Недостаточно места на устройстве")
        case .rejected: String(localized: "Раздача недоступна")
        }
    }
}

/// Одна загрузка: поток из движка в файл.
///
/// Пишет на своей очереди, а не на главной: данные идут мегабайтами в
/// секунду, и главный поток получает только сводку раз в полсекунды.
final class DownloadWorker: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    let id: UUID
    private let fileURL: URL
    private let onProgress: @Sendable (Int64) -> Void
    private let onFinish: @Sendable (Int64, Error?) -> Void

    private var handle: FileHandle?
    private var session: URLSession?
    private var received: Int64 = 0
    private var lastReport = Date.distantPast
    /// Настоящая причина остановки: сама отмена запроса выглядит одинаково.
    private var failure: Error?

    init(
        id: UUID, fileURL: URL,
        onProgress: @escaping @Sendable (Int64) -> Void,
        onFinish: @escaping @Sendable (Int64, Error?) -> Void
    ) {
        self.id = id
        self.fileURL = fileURL
        self.onProgress = onProgress
        self.onFinish = onFinish
    }

    func start(url: URL) {
        let files = FileManager.default
        if !files.fileExists(atPath: fileURL.path) {
            files.createFile(atPath: fileURL.path, contents: nil)
        }
        handle = try? FileHandle(forWritingTo: fileURL)
        guard handle != nil else {
            onFinish(0, DownloadFailure.noSpace)
            return
        }
        received = Int64((try? handle?.seekToEnd()) ?? 0)

        var request = URLRequest(url: url)
        if let range = DownloadPlanner.rangeHeader(received: received) {
            request.setValue(range, forHTTPHeaderField: "Range")
        }
        let configuration = URLSessionConfiguration.ephemeral
        // Пока движок ищет куски, поток может молчать долго — это не обрыв.
        configuration.timeoutIntervalForRequest = 180
        configuration.timeoutIntervalForResource = 60 * 60 * 24
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
        session?.dataTask(with: request).resume()
    }

    func cancel() {
        session?.invalidateAndCancel()
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        if status == 200, received > 0 {
            // Движок проигнорировал Range и отдаёт файл с начала —
            // начатое приходится выбросить.
            try? handle?.truncate(atOffset: 0)
            received = 0
        }
        // Докачан до последнего байта: просить больше нечего.
        if status == 416 {
            completionHandler(.cancel)
            return
        }
        if status >= 400 { failure = DownloadFailure.rejected }
        completionHandler(status < 400 ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        do {
            // Не `write(_:)`: на заполненном диске он роняет приложение.
            try handle?.write(contentsOf: data)
        } catch {
            failure = error
            dataTask.cancel()
            return
        }
        received += Int64(data.count)
        let now = Date()
        if now.timeIntervalSince(lastReport) > 0.5 {
            lastReport = now
            onProgress(received)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        try? handle?.synchronize()
        try? handle?.close()
        handle = nil
        session.finishTasksAndInvalidate()
        onFinish(received, failure ?? error)
    }
}
