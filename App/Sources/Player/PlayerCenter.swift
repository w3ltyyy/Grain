import SwiftUI
import AVFoundation
import GrainPlayer
import GrainLibrary
import GrainMetadata

/// Воспроизведение на уровне всего приложения.
///
/// Плеер один и живёт над всеми экранами: его можно свернуть в мини-плеер
/// и ходить по каталогу, а следующая серия загружается в тот же плеер —
/// без закрытия и чёрного экрана. Экраны только просят «сыграй это».
@MainActor
@Observable
final class PlayerCenter {

    enum Mode { case full, mini }

    /// Раздача застряла, и плеер ищет другую.
    enum Rescue: Equatable {
        case searching
        case switched
        case failed
    }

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
    /// Метки этой серии из TheIntroDB, если они там есть.
    private(set) var databaseSegments: EpisodeSegments?
    @ObservationIgnored private var segmentsTask: Task<Void, Never>?
    /// Сколько байт следующей серии уже скачано заранее.
    private(set) var nextBuffered: Int64 = 0
    /// Спасение застрявшей раздачи — плашка в плеере.
    private(set) var rescue: Rescue?
    /// Пока картинка стоит: скорость и пиры — «оно грузится или умерло?».
    private(set) var stallInfo: String?
    /// Скорость раздачи, пока видео ждёт данные, — в кольце на кнопке паузы.
    private(set) var stallSpeed: Double?
    /// Серия перематывается: откуда началась перемотка и где она сейчас.
    /// Короткие перемотки подряд — одна: так пропускают заставку вручную.
    @ObservationIgnored private var seekBurst: (from: TimeInterval, to: TimeInterval, at: Date)?

    @ObservationIgnored private var nextTask: Task<PlaybackRequest?, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var watchTask: Task<Void, Never>?
    @ObservationIgnored private var rescueTask: Task<Void, Never>?
    @ObservationIgnored private var prefetcher: Prefetcher?
    /// С какого момента видео стоит на буфере посреди просмотра.
    @ObservationIgnored private var stalledSince: Date?
    /// После неудачного спасения следующая попытка — не раньше.
    @ObservationIgnored private var rescueAllowedAfter = Date.distantPast
    /// Сколько раз переоткрывали поток после обрыва — не больше двух.
    @ObservationIgnored private var reopenAttempts = 0
    /// Следующая серия, приготовленная заранее. Её раздачу надо выгрузить,
    /// если до неё так и не дошли.
    @ObservationIgnored private var preparedNext: PlaybackRequest?
    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored private lazy var nowPlaying = NowPlaying(center: self)

    var isActive: Bool { request != nil }

    init() {
        // Окошко вернули в приложение — плеер снова во весь экран. Во
        // встроенном режиме окошко открывается само, без кнопки, поэтому
        // обработчик ставится заранее.
        video.pictureInPicture.onRestore = { [weak self] in self?.expand() }
    }

    /// Окошко само при выходе из приложения — настройка, по умолчанию
    /// включена.
    static var autoPictureInPicture: Bool {
        UserDefaults.standard.object(forKey: "autoPiP") as? Bool ?? true
    }

    // MARK: - Управление

    func play(_ request: PlaybackRequest) {
        // Последний рубеж: в детском профиле — только проверенное.
        if let model, !model.isVisible(request.item) { return }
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
        learnCreditsFromExit()
        video.stop()
        nextTask?.cancel()
        nextTask = nil
        saveTask?.cancel()
        stopWatching()
        discardPreparedNext(keeping: nil)
        withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) {
            self.request = nil
            mode = .full
        }
        nowPlaying.clear()
        nextState = .idle
        // После сброса запроса: пока он есть, раздача считается играющей
        // и не выгружается.
        if let hash = request.torrentHash {
            model?.releaseTorrent(hash: hash)
        }
    }

    func isPlaying(hash: String) -> Bool {
        request?.torrentHash?.lowercased() == hash.lowercased()
    }

    private func start(_ request: PlaybackRequest) {
        nextTask?.cancel()
        nextTask = nil
        nextState = .idle
        stopWatching()
        // Приготовленная серия, до которой не дошли (включили другое),
        // не должна качаться дальше и отнимать скорость.
        discardPreparedNext(keeping: request.torrentHash)
        reopenAttempts = 0
        resumed = false
        resumeBanner = nil
        seekBurst = nil
        timings = request.titleKey.flatMap { model?.timings(for: $0) } ?? ShowTimings()
        databaseSegments = nil
        self.request = request
        loadDatabaseSegments(for: request)
        video.pictureInPicture.startsAutomatically = Self.autoPictureInPicture
        // По сотовой кадры при перемотке — только из скачанного.
        video.scrubPreview.allowsStreaming = model?.isOnCellular != true
        GrainLog.playback.info("Плеер: «\(request.title, privacy: .public)», \(request.url.isFileURL ? String(localized: "файл") : String(localized: "поток")), HDR-движок: \(request.prefersNative)")
        video.load(
            request.url,
            externalAudio: request.externalAudio,
            subtitles: request.subtitles,
            voice: request.voice,
            style: model?.subtitleStyle ?? SubtitleStyle(),
            preferNative: request.prefersNative
        )
        startAutosave()
        startWatching()
    }

    // MARK: - Ход воспроизведения

    /// Вызывается на каждом тике времени и смене состояния.
    func tick() {
        resumeIfNeeded()
        settleSeekBurst()
        nowPlaying.refresh()
        guard let request, video.duration > 0 else { return }
        let remaining = video.duration - video.time
        // Следующая серия готовится задолго до конца — с середины серии
        // или за четверть часа: к титрам её начало уже скачано, и даже
        // слабая раздача включится сразу.
        if request.next != nil, nextState == .idle, video.status == .playing, video.time > 90,
           remaining < 900 || video.time > video.duration * 0.4 {
            prepareNext()
        }
        // Сам — только один раз: если следующая не приготовилась, раньше
        // каждое обновление пробовало снова и плашка ошибки мигала без конца.
        if video.status == .ended, remaining <= Self.cutShortMargin, request.next != nil,
           nextState != .failed, switchingTo == nil {
            Task { await advance(byViewer: false) }
        }
    }

    /// Что сейчас с кнопкой «Следующая серия»: не видна, спокойная
    /// кнопка или отсчёт. Отсчёт — только когда титры уже идут.
    var nextPhase: SegmentGuide.NextPhase {
        guard request?.next != nil, switchingTo == nil, video.status != .opening,
              resumed else { return .hidden }
        return SegmentGuide.nextPhase(at: video.time, duration: video.duration, segments: segments)
    }

    func prepareNext() {
        guard let next = request?.next, nextTask == nil else { return }
        nextState = .preparing
        nextTask = Task { [weak self] in
            let prepared = await next.prepare()
            guard let self, !Task.isCancelled else {
                if let hash = prepared?.torrentHash { self?.model?.releaseTorrent(hash: hash) }
                return nil
            }
            self.nextState = prepared == nil ? .failed : .ready
            self.preparedNext = prepared
            if let prepared { self.prefetch(prepared) }
            return prepared
        }
    }

    private func discardPreparedNext(keeping hash: String?) {
        guard let prepared = preparedNext else { return }
        preparedNext = nil
        guard let old = prepared.torrentHash, old != hash, old != request?.torrentHash else { return }
        model?.releaseTorrent(hash: old)
    }

    /// Качает начало приготовленной серии, пока идёт текущая. Из той же
    /// раздачи — меньше: кэш у них общий, и текущей нужно место.
    private func prefetch(_ next: PlaybackRequest) {
        prefetcher?.cancel()
        nextBuffered = 0
        let sameTorrent = next.torrentHash != nil && next.torrentHash == request?.torrentHash
        let fetcher = Prefetcher(url: next.url, limit: (sameTorrent ? 120 : 220) << 20)
        fetcher.onProgress = { [weak self] bytes in self?.nextBuffered = bytes }
        prefetcher = fetcher
        fetcher.start()
    }

    // MARK: - Застрявшая раздача

    /// Раз в секунду: не стоит ли видео на буфере слишком долго. Время в
    /// это время не идёт, поэтому обычного тика нет — нужен свой.
    private func startWatching() {
        watchTask?.cancel()
        stalledSince = nil
        watchTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.nowPlaying.refresh()
                await self?.watchStall()
            }
        }
    }

    private func stopWatching() {
        watchTask?.cancel()
        watchTask = nil
        rescueTask?.cancel()
        rescueTask = nil
        prefetcher?.cancel()
        prefetcher = nil
        nextBuffered = 0
        stalledSince = nil
        stallInfo = nil
        stallSpeed = nil
        if rescue == .searching { rescue = nil }
    }

    private func watchStall() async {
        guard let request else { return }
        let elsewhere = airPlayer != nil || video.castingTo != nil || video.pictureInPicture.isActive
        // Во время трансляции время стоит, пока буферизует телевизор, —
        // телефону это не повод показывать загрузку.
        if !elsewhere { video.checkStall() }
        if !elsewhere, await recoverBrokenStream(request) { return }

        let status = video.status
        let stalled = !elsewhere && (status == .buffering || status == .opening)
        // Текущая серия важнее заранее скачиваемой.
        prefetcher?.hold(stalled && status == .buffering)
        guard stalled else {
            stalledSince = nil
            if stallInfo != nil { stallInfo = nil }
            if stallSpeed != nil { stallSpeed = nil }
            if rescue == .searching {
                // Ожила сама — искать другую незачем.
                rescueTask?.cancel()
                rescueTask = nil
                withAnimation(.snappy) { rescue = nil }
            }
            return
        }
        let since = stalledSince ?? Date()
        stalledSince = since
        let waited = Date().timeIntervalSince(since)

        // Что с раздачей — когда пауза уже заметна. Запрос к движку на
        // петле дешёвый, а скорость нужна и для решения ниже.
        var speed: Double?
        // Секунда — и скорость уже видна в кольце на кнопке паузы.
        if waited >= 1, let hash = request.torrentHash,
           let state = try? await model?.engineClient().torrent(hash: hash) {
            speed = state.downloadSpeed
            stallSpeed = state.downloadSpeed
            let mbps = state.downloadSpeed / 1_048_576
            stallInfo = String(format: String(localized: "%.1f МБ/с"), mbps) + " · " + Plural.peers(state.activePeers)
        }

        guard request.rescue != nil, rescueTask == nil, Date() > rescueAllowedAfter else { return }
        // Открытие и самое начало ждут дольше: пиры ещё подключаются.
        let patience: TimeInterval = status == .opening ? 25 : (video.time > 3 ? 12 : 20)
        guard waited >= patience else { return }
        // Раздача качает бодро — просто догоняет после перемотки. Ей
        // даём больше времени.
        if waited < 30, let speed, speed > 1_500_000 { return }
        startRescue(at: position)
    }

    /// Видео кончилось раньше конца больше чем на минуту — поток оборвался,
    /// и его переоткрывают. Ближе к концу это уже титры: следующая серия.
    /// Одна граница на оба решения — иначе между ними оставалась щель,
    /// где плеер просто стоял на «кончилось».
    static let cutShortMargin: TimeInterval = 60

    /// Где зритель на самом деле: пока позиция продолжения не применена,
    /// время плеера — ноль, и спасение начало бы фильм сначала.
    private var position: TimeInterval {
        resumed ? video.time : (request?.resumeAt ?? video.time)
    }

    /// Поток оборвался: VLC считает фильм законченным посреди серии или
    /// не смог его открыть. Сначала переоткрываем с того же места — чаще
    /// всего это всё, что нужно, — а если не помогло, ищем другую раздачу.
    private func recoverBrokenStream(_ request: PlaybackRequest) async -> Bool {
        let status = video.status
        let cutShort = status == .ended && video.duration > 0 && video.duration - video.time > Self.cutShortMargin
        guard cutShort || status == .failed else { return false }
        if reopenAttempts < 2 {
            reopenAttempts += 1
            video.reopen()
            return true
        }
        if request.rescue != nil, rescueTask == nil, Date() > rescueAllowedAfter {
            startRescue(at: position)
            return true
        }
        return false
    }

    /// Повтор вручную с экрана ошибки.
    func retry() {
        reopenAttempts = 0
        video.reopen()
    }

    /// Другая раздача вручную — с экрана ошибки или когда надоело ждать.
    func findAnotherSource() {
        guard request?.rescue != nil, rescueTask == nil else { return }
        rescueAllowedAfter = .distantPast
        startRescue(at: position)
    }

    var canFindAnotherSource: Bool { request?.rescue != nil && rescueTask == nil }

    private func startRescue(at position: TimeInterval) {
        guard let current = request, let rescuer = current.rescue else { return }
        withAnimation(.snappy) { rescue = .searching }
        rescueTask = Task { [weak self] in
            let found = await rescuer.prepare(position)
            guard let self, !Task.isCancelled else { return }
            self.rescueTask = nil
            guard let found, self.request?.id == current.id else {
                self.rescueAllowedAfter = Date().addingTimeInterval(60)
                withAnimation(.snappy) { self.rescue = .failed }
                try? await Task.sleep(for: .seconds(6))
                if self.rescue == .failed { withAnimation(.snappy) { self.rescue = nil } }
                return
            }
            self.saveProgress()
            let old = current.torrentHash
            self.start(found)
            if let old, old != found.torrentHash { self.model?.releaseTorrent(hash: old) }
            withAnimation(.snappy) { self.rescue = .switched }
            try? await Task.sleep(for: .seconds(5))
            if self.rescue == .switched { withAnimation(.snappy) { self.rescue = nil } }
        }
    }

    /// Следующая серия — в том же плеере. Если её ещё не приготовили,
    /// зритель видит заставку «Серия 4», а не закрытый плеер.
    ///
    /// Нажатие зрителя учит, где у сериала титры; переход по отсчёту — нет.
    func advance(byViewer: Bool = true) async {
        guard let next = request?.next, switchingTo == nil else { return }
        if byViewer { learnCreditsFromNext() }
        saveProgress()
        withAnimation(.easeInOut(duration: 0.35)) {
            switchingTo = next.label ?? String(localized: "Следующая серия")
        }
        // Прошлая попытка не удалась — зритель нажал снова: пробуем заново.
        if nextState == .failed {
            nextTask = nil
            nextState = .idle
        }
        if nextTask == nil { prepareNext() }
        let prepared = await nextTask?.value
        guard let prepared else {
            withAnimation { switchingTo = nil }
            nextState = .failed
            showNextError(model?.nextFailure ?? String(localized: "Следующую серию подготовить не удалось."))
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
        nowPlaying.clear()
        let player = AVPlayer(url: reachable)
        player.allowsExternalPlayback = true
        #if os(iOS)
        player.usesExternalPlaybackWhileExternalScreenIsActive = true
        #endif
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

    // MARK: - Картинка в картинке

    func startPictureInPicture() {
        video.startPictureInPicture { [weak self] in
            // Зритель вернул окошко — плеер снова во весь экран.
            self?.expand()
        }
    }

    // MARK: - Заставка и титры

    /// Где в этой серии заставка, краткое содержание и титры: по главам
    /// файла, по общей базе меток, а без них — по выученному у сериала.
    var segments: Segments {
        let chapters = video.chapters.map { Chapter(name: $0.name, start: $0.start, duration: $0.duration) }
        let learned = request?.isEpisode == true ? timings : ShowTimings()
        return SegmentGuide.segments(chapters: chapters, duration: video.duration, timings: learned,
                                     database: databaseSegments)
    }

    /// Метки из TheIntroDB — когда серия пошла и известна её длительность:
    /// по ней база выбирает подходящее издание.
    private func loadDatabaseSegments(for request: PlaybackRequest) {
        segmentsTask?.cancel()
        guard let item = request.item, item.kind == .tv,
              let season = request.season, let episode = request.episode else { return }
        segmentsTask = Task { [weak self] in
            for _ in 0..<60 where !Task.isCancelled {
                if let duration = self?.video.duration, duration > 0 { break }
                try? await Task.sleep(for: .milliseconds(500))
            }
            guard !Task.isCancelled else { return }
            let duration = self?.video.duration
            let found = await IntroDBClient.shared.segments(
                tmdbID: item.id, season: season, episode: episode,
                duration: duration.flatMap { $0 > 0 ? $0 : nil }
            )
            guard !Task.isCancelled, let self, self.request?.url == request.url else { return }
            self.databaseSegments = found
            if found != nil {
                GrainLog.playback.info("Метки серии из TheIntroDB: S\(season)E\(episode)")
            }
        }
    }

    /// Кнопка «Пропустить…», если сейчас есть что пропускать.
    var skipOffer: (label: String, target: TimeInterval)? {
        guard request != nil, airPlayer == nil, resumed, video.duration > 0 else { return nil }
        return SegmentGuide.skip(at: video.time, in: segments)
    }

    /// Перемотка с экрана блокировки или наушников.
    func skipFromSystem(by seconds: TimeInterval) {
        noteSeek(from: video.time, to: video.time + seconds)
        video.skip(by: seconds)
    }

    func skipSegment() {
        guard let offer = skipOffer else { return }
        noteSeek(from: video.time, to: offer.target)
        video.seek(to: offer.target)
    }

    /// Любая перемотка зрителя. Серия коротких перемоток вперёд в первые
    /// минуты — это пропущенная вручную заставка: так её и выучиваем.
    func noteSeek(from origin: TimeInterval, to position: TimeInterval) {
        if let burst = seekBurst, Date().timeIntervalSince(burst.at) < 4 {
            seekBurst = (burst.from, position, Date())
        } else {
            seekBurst = (origin, position, Date())
        }
    }

    private func settleSeekBurst() {
        guard let burst = seekBurst, Date().timeIntervalSince(burst.at) >= 4 else { return }
        seekBurst = nil
        // Главы и так знают границы — учиться нечему.
        guard request?.isEpisode == true, segments.introSource != .chapter,
              let key = request?.titleKey else { return }
        if timings.learnIntro(from: burst.from, to: burst.to) {
            model?.storeTimings(timings, for: key)
        }
    }

    /// «Следующая серия» нажата — отсюда у сериала титры.
    private func learnCreditsFromNext() {
        guard let key = request?.titleKey, request?.isEpisode == true, video.duration > 0 else { return }
        let before = timings
        timings.learnCreditsFromNext(remaining: video.duration - video.time, duration: video.duration)
        if timings != before { model?.storeTimings(timings, for: key) }
    }

    /// Зритель ушёл с серии в самом конце — похоже, там титры.
    private func learnCreditsFromExit() {
        guard let key = request?.titleKey, request?.isEpisode == true, video.duration > 0 else { return }
        let before = timings
        timings.learnCreditsFromExit(remaining: video.duration - video.time, duration: video.duration)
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
        // Во время PiP основной плеер стоит, а идёт окошко.
        let pip = video.pictureInPicture
        let time = pip.isActive ? pip.time : video.time
        request.onProgress?(time, video.duration)
    }
}
