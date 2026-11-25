#if canImport(MobileVLCKit) || canImport(VLCKit)
import Foundation
import AVFoundation
import AVKit
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
import GrainPlayerCore

/// Системный плеер Apple — для HDR и Dolby Vision.
///
/// VLC показывает HDR тускло (кадр сводится к 8 битам без перевода в
/// яркость экрана), а Dolby Vision без HDR-основы красит в зелёный и
/// фиолетовый. AVPlayer показывает и то и другое как задумано — но читает
/// только MP4 и MOV, не Matroska, и не подключает внешние звуковые
/// дорожки. Поэтому он берётся только для таких файлов, остальное играет VLC.
@MainActor
final class NativePlayback: NSObject {
    let player = AVPlayer()
    let view = PlayerLayerView()

    var onState: ((VideoPlayerModel.Status) -> Void)?
    var onTime: ((TimeInterval, TimeInterval) -> Void)?
    var onTracks: (([PlayerTrack], Int32?, [PlayerTrack], Int32?) -> Void)?
    var onAspect: ((CGFloat) -> Void)?
    /// Зритель вернул окошко «картинки в картинке» в приложение.
    var onRestore: (() -> Void)?

    private var timeObserver: Any?
    private var observations: [NSKeyValueObservation] = []
    private var endObserver: NSObjectProtocol?
    private var audioOptions: [AVMediaSelectionOption] = []
    private var subtitleOptions: [AVMediaSelectionOption] = []
    private var audibleGroup: AVMediaSelectionGroup?
    private var legibleGroup: AVMediaSelectionGroup?
    private var pictureInPicture: AVPictureInPictureController?

    /// Можно ли сыграть файл системным плеером с полным HDR.
    static func suits(_ url: URL, externalAudio: Bool) -> Bool {
        guard !externalAudio else { return false }
        // В адресе движка имя файла — последний компонент пути.
        return ["mp4", "m4v", "mov"].contains(url.pathExtension.lowercased())
    }

    override init() {
        super.init()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        player.allowsExternalPlayback = true
        player.automaticallyWaitsToMinimizeStalling = true
    }

    func load(_ url: URL, at position: TimeInterval?, voice: String?, autoPiP: Bool) {
        tearDownObservers()
        let item = AVPlayerItem(url: url)
        // Торрент отдаёт неровно: запас в несколько секунд, как у VLC.
        item.preferredForwardBufferDuration = 8
        player.replaceCurrentItem(with: item)
        onState?(.opening)

        observations.append(item.observe(\.status, options: [.new]) { [weak self] item, _ in
            Task { @MainActor in self?.itemStatusChanged(item, position: position, voice: voice) }
        })
        observations.append(player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            Task { @MainActor in self?.timeControlChanged(player.timeControlStatus) }
        })
        observations.append(item.observe(\.presentationSize, options: [.new]) { [weak self] item, _ in
            let size = item.presentationSize
            guard size.width > 0, size.height > 0 else { return }
            Task { @MainActor in self?.onAspect?(size.width / size.height) }
        })
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, let item = self.player.currentItem else { return }
                let total = item.duration.seconds
                self.onTime?(time.seconds, total.isFinite ? total : 0)
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.onState?(.ended) }
        }
        setUpPictureInPicture(autoStart: autoPiP)
        player.play()
    }

    private func itemStatusChanged(_ item: AVPlayerItem, position: TimeInterval?, voice: String?) {
        switch item.status {
        case .failed: onState?(.failed)
        case .readyToPlay:
            if let position, position > 1 {
                player.seek(to: CMTime(seconds: position, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            }
            Task { await readTracks(item, voice: voice) }
        default: break
        }
    }

    private func timeControlChanged(_ status: AVPlayer.TimeControlStatus) {
        switch status {
        case .playing: onState?(.playing)
        case .paused: onState?(player.currentItem?.status == .readyToPlay ? .paused : .opening)
        case .waitingToPlayAtSpecifiedRate: onState?(.buffering)
        @unknown default: break
        }
    }

    /// Дорожки звука и субтитров из файла. Озвучка из листа включается сама.
    private func readTracks(_ item: AVPlayerItem, voice: String?) async {
        let asset = item.asset
        let audible = try? await asset.loadMediaSelectionGroup(for: .audible)
        let legible = try? await asset.loadMediaSelectionGroup(for: .legible)
        audibleGroup = audible
        legibleGroup = legible
        audioOptions = audible?.options ?? []
        subtitleOptions = legible?.options.filter { !$0.hasMediaCharacteristic(.containsOnlyForcedSubtitles) } ?? []
        let audio = audioOptions.enumerated().map { PlayerTrack(id: Int32($0.offset), name: Self.name($0.element)) }
        let subtitles = subtitleOptions.enumerated().map { PlayerTrack(id: Int32($0.offset), name: Self.name($0.element)) }
        if let audible, let match = TrackMatcher.bestAudio(in: audio, voice: voice) {
            item.select(audioOptions[Int(match.id)], in: audible)
        }
        if let legible {
            let wanted = TrackMatcher.bestSubtitle(in: subtitles, voice: voice)
            item.select(wanted.map { subtitleOptions[Int($0.id)] }, in: legible)
        }
        publishTracks()
    }

    private func publishTracks() {
        guard let item = player.currentItem else { return }
        let audio = audioOptions.enumerated().map { PlayerTrack(id: Int32($0.offset), name: Self.name($0.element)) }
        let subtitles = subtitleOptions.enumerated().map { PlayerTrack(id: Int32($0.offset), name: Self.name($0.element)) }
        let selection = item.currentMediaSelection
        var currentAudio: Int32?
        var currentSubtitle: Int32?
        if let group = audibleGroup,
           let chosen = selection.selectedMediaOption(in: group) {
            currentAudio = audioOptions.firstIndex(of: chosen).map(Int32.init)
        }
        if let group = legibleGroup,
           let chosen = selection.selectedMediaOption(in: group) {
            currentSubtitle = subtitleOptions.firstIndex(of: chosen).map(Int32.init)
        }
        onTracks?(audio, currentAudio, subtitles, currentSubtitle)
    }

    private static func name(_ option: AVMediaSelectionOption) -> String {
        let title = option.displayName(with: Locale(identifier: Bundle.main.preferredLocalizations.first ?? "ru"))
        return TrackMatcher.displayName(title)
    }

    // MARK: - Управление

    var isPlaying: Bool { player.timeControlStatus != .paused }

    func play() { player.play() }
    func pause() { player.pause() }

    func seek(to seconds: TimeInterval) {
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func setRate(_ rate: Float) {
        player.defaultRate = rate
        if isPlaying { player.rate = rate }
    }

    func setVolume(_ percent: Int) { player.volume = Float(min(100, percent)) / 100 }
    func setMuted(_ muted: Bool) { player.isMuted = muted }

    func selectAudio(_ id: Int32) {
        guard let item = player.currentItem, audioOptions.indices.contains(Int(id)),
              let group = audibleGroup else { return }
        item.select(audioOptions[Int(id)], in: group)
        publishTracks()
    }

    func selectSubtitle(_ id: Int32?) {
        guard let item = player.currentItem,
              let group = legibleGroup else { return }
        item.select(id.flatMap { subtitleOptions.indices.contains(Int($0)) ? subtitleOptions[Int($0)] : nil }, in: group)
        publishTracks()
    }

    // MARK: - Картинка в картинке

    var canPictureInPicture: Bool { pictureInPicture?.isPictureInPicturePossible ?? false }

    func startPictureInPicture() { pictureInPicture?.startPictureInPicture() }

    private func setUpPictureInPicture(autoStart: Bool) {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        if pictureInPicture == nil {
            pictureInPicture = AVPictureInPictureController(playerLayer: view.playerLayer)
            pictureInPicture?.delegate = self
        }
        #if os(iOS)
        pictureInPicture?.canStartPictureInPictureAutomaticallyFromInline = autoStart
        #endif
    }

    func stop() {
        pictureInPicture?.stopPictureInPicture()
        player.pause()
        player.replaceCurrentItem(with: nil)
        tearDownObservers()
    }

    private func tearDownObservers() {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        observations.forEach { $0.invalidate() }
        observations = []
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        audioOptions = []
        subtitleOptions = []
        audibleGroup = nil
        legibleGroup = nil
    }
}

extension NativePlayback: AVPictureInPictureControllerDelegate {
    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completion: @escaping (Bool) -> Void
    ) {
        // Система зовёт делегата на главном потоке.
        MainActor.assumeIsolated { self.onRestore?() }
        completion(true)
    }
}

/// Вид со слоем системного плеера: растягивается вместе с поверхностью.
#if canImport(UIKit)
final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
#else
final class PlayerLayerView: NSView {
    let playerLayer = AVPlayerLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer = playerLayer
    }

    required init?(coder: NSCoder) { fatalError() }
}
#endif
#endif
