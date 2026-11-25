#if os(iOS)
import BackgroundTasks
import UIKit

/// Загрузки при свёрнутом приложении.
///
/// С iOS 26 — штатная задача с продолжением: система показывает её
/// прогресс на экране блокировки и даёт остановить. Раньше — только
/// последние полминуты, чтобы остановиться аккуратно.
@MainActor
final class BackgroundDownloads {
    struct Snapshot: Equatable {
        var title: String
        var subtitle: String
        var received: Int64
        var total: Int64
    }

    /// Система забрала время — очередь нужно приостановить.
    var onExpire: (() -> Void)?

    /// Задача с продолжением идёт: экран может гаснуть.
    private(set) var isRunning = false

    private var snapshot: Snapshot?
    /// Хранится как базовый класс: сам тип есть только с iOS 26.
    private var task: BGTask?
    private var submitted = false
    /// Отказ — не повод спрашивать снова на каждый мегабайт.
    private var refusedUntil = Date.distantPast
    private var registered: Bool?
    private var grace: UIBackgroundTaskIdentifier = .invalid

    /// Номер — от настоящего номера приложения: AltStore и SideStore меняют
    /// его при установке, а система требует их совпадения.
    private static let taskID = (Bundle.main.bundleIdentifier ?? "app.grain.Grain") + ".downloads.queue"

    init() {
        NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.enteredBackground() } }
        NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.endGrace() } }
    }

    /// Как идёт очередь. `nil` — качать больше нечего.
    func update(_ next: Snapshot?) {
        guard next != snapshot else { return }
        snapshot = next
        guard let next else { return complete() }
        if #available(iOS 26, *) {
            if let running = task as? BGContinuedProcessingTask {
                report(next, to: running)
            } else {
                submit(next)
            }
        }
    }

    // MARK: - Задача с продолжением

    /// Просить время можно только на экране.
    @available(iOS 26, *)
    private func submit(_ snapshot: Snapshot) {
        guard !submitted, Date() > refusedUntil, UIApplication.shared.applicationState == .active, register() else { return }
        let request = BGContinuedProcessingTaskRequest(
            identifier: Self.taskID, title: snapshot.title, subtitle: snapshot.subtitle
        )
        do {
            try BGTaskScheduler.shared.submit(request)
            submitted = true
        } catch {
            refusedUntil = Date().addingTimeInterval(120)
            GrainLog.app.error("Фоновые загрузки: \(error.localizedDescription, privacy: .public)")
        }
    }

    @available(iOS 26, *)
    private func register() -> Bool {
        if let registered { return registered }
        let done = BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.taskID, using: .main) { [weak self] task in
            MainActor.assumeIsolated { self?.began(task) }
        }
        registered = done
        return done
    }

    private func began(_ task: BGTask) {
        guard #available(iOS 26, *), let task = task as? BGContinuedProcessingTask, let snapshot else {
            submitted = false
            return task.setTaskCompleted(success: true)
        }
        self.task = task
        isRunning = true
        task.expirationHandler = { [weak self] in
            Task { @MainActor in self?.expired() }
        }
        report(snapshot, to: task)
    }

    @available(iOS 26, *)
    private func report(_ snapshot: Snapshot, to task: BGContinuedProcessingTask) {
        task.progress.totalUnitCount = max(1, snapshot.total)
        task.progress.completedUnitCount = min(snapshot.received, max(1, snapshot.total))
        if task.title != snapshot.title || task.subtitle != snapshot.subtitle {
            task.updateTitle(snapshot.title, subtitle: snapshot.subtitle)
        }
    }

    private func complete() {
        endGrace()
        submitted = false
        isRunning = false
        guard let task else {
            if #available(iOS 26, *) { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskID) }
            return
        }
        self.task = nil
        task.setTaskCompleted(success: true)
    }

    /// Остановил зритель или система.
    private func expired() {
        let task = task
        self.task = nil
        submitted = false
        isRunning = false
        // На экране очередь идёт и без этого времени.
        if UIApplication.shared.applicationState != .active { onExpire?() }
        snapshot = nil
        task?.setTaskCompleted(success: false)
    }

    // MARK: - Последние полминуты

    private func enteredBackground() {
        guard snapshot != nil, task == nil, grace == .invalid else { return }
        grace = UIApplication.shared.beginBackgroundTask(withName: "downloads") { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Задача с продолжением могла начаться уже после сворачивания.
                if self.task == nil { self.onExpire?() }
                self.endGrace()
            }
        }
    }

    private func endGrace() {
        guard grace != .invalid else { return }
        UIApplication.shared.endBackgroundTask(grace)
        grace = .invalid
    }
}
#endif
