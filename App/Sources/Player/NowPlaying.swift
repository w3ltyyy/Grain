import Foundation
import AVFoundation
import MediaPlayer
import GrainMetadata
import GrainPlayer
import GrainUI

/// Что сейчас играет — для системы: экран блокировки, Пункт управления,
/// наушники, медиаклавиши Mac.
///
/// Системный плеер AirPlay сообщает о себе сам, и на это время Grain
/// молчит: иначе карточка на экране блокировки мигала бы между ними.
@MainActor
final class NowPlaying {
    private weak var center: PlayerCenter?
    private var registered = false
    private var observers: [NSObjectProtocol] = []
    /// Что отправлено в прошлый раз и когда: время система считает сама, и
    /// слать его каждый тик незачем.
    private var sent: (state: State, at: Date)?
    private var artwork: (url: URL, image: PlatformImage)?
    private var artworkTask: Task<Void, Never>?
    /// Фильм прервал звонок — после него продолжится сам.
    private var interrupted = false

    private struct State: Equatable {
        var request: UUID
        var time: TimeInterval
        var duration: TimeInterval
        var playing: Bool
        var rate: Float
        var hasNext: Bool
        var hasArtwork: Bool
    }

    init(center: PlayerCenter) {
        self.center = center
    }

    /// Вызывается на каждом тике и раз в секунду: в фоне экраны не
    /// обновляются, а карточка должна.
    func refresh() {
        guard let center, let request = center.request else { return clear() }
        guard center.airPlayer == nil else { return }
        register()
        let video = center.video
        let playing = video.status == .playing
        let state = State(
            request: request.id, time: video.time, duration: video.duration,
            playing: playing, rate: video.rate, hasNext: request.next != nil,
            hasArtwork: artwork?.url == artworkURL(request)
        )
        loadArtwork(request)
        guard isNews(state) else { return }
        sent = (state, Date())

        let commands = MPRemoteCommandCenter.shared()
        commands.nextTrackCommand.isEnabled = state.hasNext
        commands.changePlaybackPositionCommand.isEnabled = state.duration > 0

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: request.title,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: state.time,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? Double(state.rate) : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
        ]
        if state.duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = state.duration }
        if let label = request.episodeLabel { info[MPMediaItemPropertyArtist] = label }
        if let artwork, state.hasArtwork { info[MPMediaItemPropertyArtwork] = Self.artwork(artwork.image) }
        let system = MPNowPlayingInfoCenter.default()
        system.nowPlayingInfo = info
        system.playbackState = playing ? .playing : .paused
    }

    /// Плеер закрыт — карточка уходит и команды больше не наши.
    func clear() {
        guard registered else { return }
        registered = false
        sent = nil
        artwork = nil
        artworkTask?.cancel()
        artworkTask = nil
        interrupted = false
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        let commands = MPRemoteCommandCenter.shared()
        for command in Self.used(commands) { command.removeTarget(nil) }
        let system = MPNowPlayingInfoCenter.default()
        system.nowPlayingInfo = nil
        system.playbackState = .stopped
    }

    /// Новость — всё, кроме времени, которое система посчитала бы и сама.
    private func isNews(_ state: State) -> Bool {
        guard let sent else { return true }
        var expected = sent.state
        if expected.playing { expected.time += Date().timeIntervalSince(sent.at) * Double(expected.rate) }
        let drift = abs(expected.time - state.time)
        expected.time = state.time
        return expected != state || drift > 2
    }

    // MARK: - Обложка

    private func artworkURL(_ request: PlaybackRequest) -> URL? {
        guard let item = request.item, let images = center?.model?.images else { return nil }
        return images.url(item.posterPath, .posterLarge) ?? images.url(item.backdropPath, .backdrop)
    }

    private func loadArtwork(_ request: PlaybackRequest) {
        guard let url = artworkURL(request), artwork?.url != url, artworkTask == nil else { return }
        artworkTask = Task { [weak self] in
            let image = await RemoteImage.image(for: url)
            guard let self, !Task.isCancelled else { return }
            self.artworkTask = nil
            guard let image else { return }
            self.artwork = (url, image)
            self.refresh()
        }
    }

    /// Вне главного актора: картинку система запрашивает со своего потока.
    nonisolated private static func artwork(_ image: PlatformImage) -> MPMediaItemArtwork {
        nonisolated(unsafe) let image = image
        return MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    // MARK: - Команды

    private static func used(_ commands: MPRemoteCommandCenter) -> [MPRemoteCommand] {
        [commands.playCommand, commands.pauseCommand, commands.togglePlayPauseCommand, commands.skipForwardCommand,
         commands.skipBackwardCommand, commands.nextTrackCommand, commands.changePlaybackPositionCommand]
    }

    private func register() {
        guard !registered else { return }
        registered = true
        let commands = MPRemoteCommandCenter.shared()
        commands.skipForwardCommand.preferredIntervals = [10]
        commands.skipBackwardCommand.preferredIntervals = [10]
        on(commands.playCommand) { $0.video.resume() }
        on(commands.pauseCommand) { $0.video.pause() }
        on(commands.togglePlayPauseCommand) { $0.video.togglePlay() }
        on(commands.skipForwardCommand) { $0.skipFromSystem(by: 10) }
        on(commands.skipBackwardCommand) { $0.skipFromSystem(by: -10) }
        on(commands.nextTrackCommand) { center in Task { await center.advance() } }
        commands.changePlaybackPositionCommand.isEnabled = true
        commands.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            Task { @MainActor in self?.run { $0.video.seek(to: position) } }
            return .success
        }
        watchAudio()
    }

    private func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor @Sendable (PlayerCenter) -> Void) {
        command.isEnabled = true
        command.addTarget { [weak self] _ in
            Task { @MainActor in self?.run(action) }
            return .success
        }
    }

    private func run(_ action: @MainActor (PlayerCenter) -> Void) {
        guard let center, center.isActive else { return }
        action(center)
        Task {
            // Состояние VLC меняет не сразу.
            try? await Task.sleep(for: .milliseconds(150))
            refresh()
        }
    }

    // MARK: - Звонки и наушники

    /// Звонок ставит фильм на паузу и возвращает обратно; снятые наушники —
    /// только пауза: динамик на весь вагон никому не нужен.
    private func watchAudio() {
        #if os(iOS)
        let notifications = NotificationCenter.default
        observers.append(notifications.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let info = note.userInfo
            let type = (info?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            let options = AVAudioSession.InterruptionOptions(rawValue: info?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            Task { @MainActor in self?.interruption(type, resumes: options.contains(.shouldResume)) }
        })
        observers.append(notifications.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            guard reason == .oldDeviceUnavailable else { return }
            Task { @MainActor in self?.run { $0.video.pause() } }
        })
        #endif
    }

    #if os(iOS)
    private func interruption(_ type: AVAudioSession.InterruptionType?, resumes: Bool) {
        guard let center, center.isActive, center.video.castingTo == nil else { return }
        switch type {
        case .began:
            // Система уже могла остановить звук сама — важно, что до
            // звонка фильм шёл.
            interrupted = sent?.state.playing ?? false
            center.video.pause()
        case .ended:
            if interrupted, resumes { center.video.resume() }
            interrupted = false
        default: break
        }
        refresh()
    }
    #endif
}
