import SwiftUI
import GrainCore
import GrainTorrent
import GrainLibrary

/// Загрузки для просмотра без интернета.
///
/// Файл читается из встроенного движка тем же потоком, что и при
/// просмотре, и пишется на диск. Движок живёт внутри приложения, поэтому
/// качается, пока приложение открыто: на это время экран не гаснет сам.
/// Оборванная загрузка продолжается с того же байта, а после перезапуска
/// приложения — сама.
@MainActor
@Observable
final class DownloadManager {

    private(set) var records: [DownloadRecord] = []
    /// Скорость активной загрузки, байт/с.
    private(set) var speed: Double = 0

    /// Откуда брать движок. Задаётся моделью приложения.
    @ObservationIgnored var clientProvider: (() async throws -> TorrServerClient)?

    @ObservationIgnored private var worker: DownloadWorker?
    @ObservationIgnored private var preparing: Task<Void, Never>?
    @ObservationIgnored private var lastSample: (date: Date, bytes: Int64)?
    @ObservationIgnored private var lastSave = Date.distantPast
    #if os(macOS)
    /// Mac не засыпает, пока идут загрузки.
    @ObservationIgnored private var sleepGuard: NSObjectProtocol?
    #endif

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
    }

    // MARK: - Состояние

    func localURL(_ record: DownloadRecord) -> URL {
        Self.directory.appendingPathComponent(record.localName)
    }

    func record(infoHash: InfoHash, fileID: Int) -> DownloadRecord? {
        records.first { $0.matches(infoHash: infoHash, fileID: fileID) }
    }

    /// Раздача сейчас качается — подготовке нельзя её выгружать.
    func isBusy(hash: String) -> Bool {
        records.contains { $0.isActive && $0.candidate.infoHash.value.lowercased() == hash.lowercased() }
    }

    var activeCount: Int { records.filter(\.isActive).count }

    // MARK: - Действия

    enum EnqueueError: Error {
        case noRoom(needed: Int64)

        var message: String {
            switch self {
            case .noRoom(let needed):
                "Не хватает места: нужно \(ByteCountFormatter.string(fromByteCount: needed, countStyle: .file)) и ещё гигабайт про запас."
            }
        }
    }

    @discardableResult
    func enqueue(
        session: WatchSession, file: TorrentFile, details: String,
        season: Int?, episode: Int?
    ) throws -> DownloadRecord {
        if let existing = record(infoHash: session.candidate.infoHash, fileID: file.id) {
            if case .failed = existing.status { resume(existing) }
            return existing
        }
        let available = Self.availableSpace()
        guard DownloadPlanner.hasRoom(available: available, needed: file.length) else {
            throw EnqueueError.noRoom(needed: file.length)
        }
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
            totalBytes: file.length
        )
        records.append(record)
        save()
        startNext()
        return record
    }

    func pause(_ record: DownloadRecord) {
        update(record.id) { $0.status = .paused }
        if worker?.id == record.id { stopWorker() }
        startNext()
    }

    func resume(_ record: DownloadRecord) {
        update(record.id) { $0.status = .queued }
        startNext()
    }

    func delete(_ record: DownloadRecord) {
        if worker?.id == record.id { stopWorker() }
        try? FileManager.default.removeItem(at: localURL(record))
        records.removeAll { $0.id == record.id }
        save()
        startNext()
    }

    /// Вызывается при возврате приложения на экран: движок мог остановиться.
    func wake() { startNext() }

    // MARK: - Очередь

    private func startNext() {
        refreshIdleTimer()
        guard worker == nil, preparing == nil,
              let next = DownloadPlanner.next(in: records) else { return }
        update(next.id) { $0.status = .downloading }
        preparing = Task { await start(next) }
    }

    private func start(_ record: DownloadRecord) async {
        defer { preparing = nil }
        do {
            guard let clientProvider else { throw CancellationError() }
            let client = try await clientProvider()
            // Раздача добавляется заново с трекерами из магнита: после
            // перезапуска движок о ней ничего не помнит.
            let added = try await client.add(link: record.candidate.magnet, title: record.title)
            let deadline = Date().addingTimeInterval(120)
            var info = added
            while info.files.isEmpty, Date() < deadline, !Task.isCancelled {
                try await Task.sleep(for: .seconds(1))
                info = try await client.torrent(hash: added.hash)
            }
            guard !info.files.isEmpty else {
                fail(record.id, "Раздача не ответила. Попробуйте позже.")
                return
            }
            guard current(record.id)?.status == .downloading else { return }

            let url = client.streamURL(hash: added.hash, fileID: record.fileID, name: record.fileName)
            let id = record.id
            let worker = DownloadWorker(
                id: id,
                fileURL: localURL(record),
                onProgress: { [weak self] bytes in
                    Task { @MainActor in self?.progress(id, bytes) }
                },
                onFinish: { [weak self] bytes, error in
                    Task { @MainActor in self?.finish(id, bytes, error) }
                }
            )
            self.worker = worker
            lastSample = nil
            worker.start(url: url)
        } catch is CancellationError {
            return
        } catch let error as TorrServerClient.ClientError {
            fail(record.id, error.message)
        } catch {
            fail(record.id, error.localizedDescription)
        }
    }

    private func progress(_ id: UUID, _ bytes: Int64) {
        update(id, persist: false) { $0.receivedBytes = bytes }
        let now = Date()
        if let sample = lastSample, now.timeIntervalSince(sample.date) >= 1 {
            let instant = Double(bytes - sample.bytes) / now.timeIntervalSince(sample.date)
            speed = speed == 0 ? instant : speed * 0.7 + instant * 0.3
            lastSample = (now, bytes)
        } else if lastSample == nil {
            lastSample = (now, bytes)
        }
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
            update(id) { $0.status = .finished }
        } else if record.status == .downloading {
            // Обрыв посреди файла: ставим обратно в очередь, докачка
            // продолжится с этого же байта.
            let message = (error as? URLError)?.code == .cancelled ? nil : error?.localizedDescription
            if let message {
                fail(id, "Связь с раздачей прервалась: \(message)")
            } else {
                update(id) { $0.status = .queued }
            }
        }
        startNext()
    }

    private func fail(_ id: UUID, _ message: String) {
        update(id) { $0.status = .failed(message) }
        if worker?.id == id { stopWorker() }
        refreshIdleTimer()
    }

    private func stopWorker() {
        worker?.cancel()
        worker = nil
        preparing?.cancel()
        preparing = nil
        speed = 0
    }

    // MARK: - Хранение

    private func current(_ id: UUID) -> DownloadRecord? {
        records.first { $0.id == id }
    }

    private func update(_ id: UUID, persist: Bool = true, _ change: (inout DownloadRecord) -> Void) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        change(&records[index])
        if persist { save() }
    }

    private func save() {
        lastSave = Date()
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: Self.indexURL, options: .atomic)
    }

    /// Пока идёт загрузка, экран не гаснет сам: иначе телефон уснёт,
    /// движок остановится вместе с приложением и загрузка встанет.
    private func refreshIdleTimer() {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = records.contains { $0.isActive }
        #else
        // Mac не засыпает, пока качаются загрузки.
        let busy = records.contains { $0.isActive }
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

    private static func availableSpace() -> Int64 {
        let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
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
        completionHandler(status < 400 ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        handle?.write(data)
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
        onFinish(received, error)
    }
}
