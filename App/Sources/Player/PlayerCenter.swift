import SwiftUI
import AVFoundation
import GrainPlayer
import GrainLibrary

/// Воспроизведение на уровне всего приложения.
///
/// Плеер один и живёт над всеми экранами: его можно свернуть в мини-плеер
/// и ходить по каталогу, а следующая серия загружается в тот же плеер —
/// без закрытия и чёрного экрана. Экраны только просят «сыграй это».
@MainActor
@Observable
final class PlayerCenter {

    enum Mode { case full, mini }

    enum NextState: Equatable {
        case idle
        case preparing
        case ready
        case failed
    }

    let video = VideoPlayerModel()
    private(set) var request: PlaybackRequest?
    var mode: Mode = .full
    /// Готовность следующей серии: её готовят заранее, к титрам.
    private(set) var nextState: NextState = .idle
    /// Идёт переход на следующую серию — поверх кадра заставка с её номером.
    private(set) var switchingTo: String?
    /// Почему следующая серия не включилась — плашка в плеере.
    private(set) var nextError: String?
    /// Системный плеер на время AirPlay. Пока он есть, VLC стоит.
    private(set) var airPlayer: AVPlayer?
    /// Позиция уже восстановлена — до этого сохранять нельзя, иначе
    /// начало файла затрёт настоящее место.
    private(set) var resumed = false
    private(set) var resumeBanner: TimeInterval?
    /// Выученное о сериале: заставка и титры.
    private(set) var timings = ShowTimings()
    /// Зритель нажал «Пропустить заставку» и может ещё докрутить вперёд.
    private var introSkippedAt: Date?

    @ObservationIgnored private var nextTask: Task<PlaybackRequest?, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored weak var model: AppModel?

    var isActive: Bool { request != nil }

    // MARK: - Управление

    func play(_ request: PlaybackRequest) {
        if self.request != nil { saveProgress() }
        start(request)
        withAnimation(.spring(response: 0.45, dampingFraction: 0.88)) { mode = .full }
    }

    func minimize() {
        withAnimation(.spring(response: 0.45, dampingFraction: 0.88)) { mode = .mini }
    }

    func expand() {
        withAnimation(.spring(response: 0.45, dampingFraction: 0.88)) { mode = .full }
    }

    /// Закрывает плеер совсем. Раздача выгружается, если её не качают.
    func close() {
        guard let request else { return }
        saveProgress()
        airPlayer?.pause()
        airPlayer = nil
        learnCredits()
        video.stop()
        nextTask?.cancel()
        nextTask = nil
        saveTask?.cancel()
        if let hash = request.torrentHash {
            model?.releaseTorrent(hash: hash)
        }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) {
            self.request = nil
            mode = .full
        }
        nextState = .idle
    }

    func isPlaying(hash: String) -> Bool {
        request?.torrentHash?.lowercased() == hash.lowercased()
    }

    private func start(_ request: PlaybackRequest) {
        nextTask?.cancel()
        nextTask = nil
        nextState = .idle
        resumed = false
        resumeBanner = nil
        introSkippedAt = nil
        timings = request.titleKey.flatMap { model?.timings(for: $0) } ?? ShowTimings()
        self.request = request
        video.load(
            request.url,
            externalAudio: request.externalAudio,
            subtitles: request.subtitles,
            voice: request.voice,
            style: model?.subtitleStyle ?? SubtitleStyle()
        )
        startAutosave()
    }

    // MARK: - Ход воспроизведения

    /// Вызывается на каждом тике времени и смене состояния.
    func tick() {
        resumeIfNeeded()
        guard let request, video.duration > 0 else { return }
        let remaining = video.duration - video.time
        // Следующая серия готовится за три минуты до конца: к титрам
        // раздача найдена и буфер набран.
        if request.next != nil, nextState == .idle, remaining < 180, video.time > 60 {
            prepareNext()
        }
        if video.status == .ended, remaining < 30, request.next != nil {
            Task { await advance() }
        }
    }

    /// Карточка «Следующая серия» — там, где начинаются титры.
    var nextCardLead: TimeInterval {
        timings.nextCardLead(duration: video.duration)
    }

    func prepareNext() {
        guard let next = request?.next, nextTask == nil else { return }
        nextState = .preparing
        nextTask = Task { [weak self] in
            let prepared = await next.prepare()
            self?.nextState = prepared == nil ? .failed : .ready
            return prepared
        }
    }

    /// Следующая серия — в том же плеере. Если её ещё не приготовили,
    /// зритель видит заставку «Серия 4», а не закрытый плеер.
    func advance() async {
        guard let next = request?.next, switchingTo == nil else { return }
        learnCredits()
        saveProgress()
        withAnimation(.easeInOut(duration: 0.35)) {
            switchingTo = next.label ?? "Следующая серия"
        }
        if nextTask == nil { prepareNext() }
        let prepared = await nextTask?.value
        guard let prepared else {
            withAnimation { switchingTo = nil }
            nextState = .failed
            showNextError(model?.nextFailure ?? "Следующую серию подготовить не удалось.")
            return
        }
        start(prepared)
        try? await Task.sleep(for: .milliseconds(600))
        withAnimation(.easeInOut(duration: 0.5)) { switchingTo = nil }
    }

    private func showNextError(_ message: String) {
        withAnimation(.snappy) { nextError = message }
        Task {
            try? await Task.sleep(for: .seconds(7))
            withAnimation(.snappy) { self.nextError = nil }
        }
    }

    // MARK: - AirPlay

    /// Можно ли отдать текущее видео через AirPlay.
    var canAirPlay: Bool {
        guard let url = request?.url else { return false }
        return AirPlay.isSupported(url) && AirPlay.reachableURL(for: url) != nil
    }

    /// Переключает на системный плеер с той же секунды. Устройство зритель
    /// выбирает значком AirPlay — системный плеер его показывает.
    func startAirPlay() {
        guard let url = request?.url, let reachable = AirPlay.reachableURL(for: url) else { return }
        let position = video.time
        video.pause()
        let player = AVPlayer(url: reachable)
        player.allowsExternalPlayback = true
        player.usesExternalPlaybackWhileExternalScreenIsActive = true
        player.seek(to: CMTime(seconds: position, preferredTimescale: 600))
        player.play()
        withAnimation(.snappy) { airPlayer = player }
    }

    /// Обратно на телефон — с того места, где остановился телевизор.
    func stopAirPlay() {
        guard let player = airPlayer else { return }
        let position = player.currentTime().seconds
        player.pause()
        withAnimation(.snappy) { airPlayer = nil }
        if position.isFinite, position > 0 { video.seek(to: position) }
        video.resume()
    }

    // MARK: - Заставка

    var showsSkipIntro: Bool {
        guard request?.isEpisode == true, resumed || request?.resumeAt == nil else { return false }
        return timings.showsSkipIntro(at: video.time, duration: video.duration)
    }

    func skipIntro() {
        video.seek(to: timings.skipTarget(from: video.time))
        introSkippedAt = Date()
    }

    /// Перемотка вскоре после «Пропустить заставку» уточняет, где она кончается.
    func noteSeek(to position: TimeInterval) {
        guard let skipped = introSkippedAt, Date().timeIntervalSince(skipped) < 20,
              let key = request?.titleKey else { return }
        timings.learnIntro(end: position)
        model?.storeTimings(timings, for: key)
    }

    /// Зритель ушёл с серии в самом конце — значит, там титры.
    private func learnCredits() {
        guard let key = request?.titleKey, request?.isEpisode == true, video.duration > 0 else { return }
        let before = timings
        timings.learnCredits(remaining: video.duration - video.time, duration: video.duration)
        if timings != before { model?.storeTimings(timings, for: key) }
    }

    // MARK: - Позиция

    private func resumeIfNeeded() {
        guard !resumed, let request else { return }
        guard let position = request.resumeAt else {
            resumed = true
            return
        }
        guard video.status == .playing, video.duration > 0 else { return }
        resumed = true
        video.seek(to: position)
        withAnimation(.snappy) { resumeBanner = position }
        Task {
            try? await Task.sleep(for: .seconds(6))
            withAnimation(.snappy) { self.resumeBanner = nil }
        }
    }

    func restartFromBeginning() {
        video.seek(to: 0)
        withAnimation(.snappy) { resumeBanner = nil }
    }

    /// Позиция сохраняется раз в десять секунд: если приложение выгрузят
    /// посреди фильма, потеряется не больше.
    private func startAutosave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                self?.saveProgress()
            }
        }
    }

    func saveProgress() {
        guard let request else { return }
        // Во время AirPlay время знает системный плеер.
        if let airPlayer, let item = airPlayer.currentItem {
            let time = airPlayer.currentTime().seconds
            let duration = item.duration.seconds
            if time.isFinite, duration.isFinite, time > 0, duration > 0 {
                request.onProgress?(time, duration)
            }
            return
        }
        guard resumed, video.duration > 0, video.time > 0 else { return }
        request.onProgress?(video.time, video.duration)
    }
}
