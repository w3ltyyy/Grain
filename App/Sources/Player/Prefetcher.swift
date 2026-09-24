import Foundation

/// Заранее качает начало следующей серии, пока идёт текущая.
///
/// Движок качает торрент только тогда, когда его читают, поэтому
/// следующая серия читается как поток — данные никуда не пишутся, но
/// куски оседают в кэше движка на диске. Дойдя до лимита, чтение не
/// закрывается, а замирает: без читателя движок выгрузил бы раздачу через
/// полминуты вместе со скачанным.
///
/// Текущая серия важнее: пока она стоит на буфере, чтение тоже стоит.
final class Prefetcher: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let url: URL
    private let limit: Int64
    private let lock = NSLock()
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var received: Int64 = 0
    private var held = false
    private var finished = false

    /// Сколько скачано, байт, — с главного потока.
    @MainActor var onProgress: ((Int64) -> Void)?

    init(url: URL, limit: Int64) {
        self.url = url
        self.limit = limit
    }

    var bytes: Int64 { lock.withLock { received } }

    func start() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        // Замершее чтение не должно отвалиться по таймауту.
        configuration.timeoutIntervalForRequest = 24 * 3600
        configuration.timeoutIntervalForResource = 24 * 3600
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
        let task = session.dataTask(with: url)
        lock.withLock {
            self.session = session
            self.task = task
        }
        task.resume()
    }

    /// Текущая серия буферизуется — отдаём ей всю скорость.
    func hold(_ value: Bool) {
        lock.withLock {
            held = value
            guard let task, !finished else { return }
            if value || received >= limit {
                task.suspend()
            } else {
                task.resume()
            }
        }
    }

    func cancel() {
        lock.withLock {
            finished = true
            task?.cancel()
            session?.invalidateAndCancel()
            task = nil
            session = nil
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let total: Int64 = lock.withLock {
            received += Int64(data.count)
            if received >= limit { dataTask.suspend() }
            return received
        }
        Task { @MainActor in self.onProgress?(total) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.withLock { finished = true }
    }
}
