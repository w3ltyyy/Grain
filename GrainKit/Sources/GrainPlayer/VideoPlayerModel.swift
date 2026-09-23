#if canImport(MobileVLCKit)
import Foundation
import UIKit
import SwiftUI
import MobileVLCKit
import AVFoundation

/// Плеер на VLCKit.
///
/// Системный AVPlayer не читает Matroska, а в MKV лежит большинство
/// раздач — с несколькими звуковыми дорожками, AC3 и DTS. Поэтому
/// воспроизведение идёт через VLC, а переключение озвучки — это
/// переключение дорожки внутри файла или подключение внешней.
@MainActor
@Observable
public final class VideoPlayerModel: NSObject {

    public enum Status: Equatable, Sendable {
        case opening, buffering, playing, paused, ended
        case failed
    }

    public private(set) var status: Status = .opening
    public private(set) var time: TimeInterval = 0
    public private(set) var duration: TimeInterval = 0
    public private(set) var audioTracks: [PlayerTrack] = []
    public private(set) var currentAudio: Int32?
    public private(set) var subtitleTracks: [PlayerTrack] = []
    public private(set) var currentSubtitle: Int32?
    /// Скорость воспроизведения.
    public private(set) var rate: Float = 1
    /// Соотношение сторон кадра — чтобы заполнить экран без полос,
    /// увеличив поверхность ровно настолько, насколько нужно.
    public private(set) var videoAspect: CGFloat?

    /// Поверхность, на которую VLC рисует видео.
    public let surface = UIView()

    @ObservationIgnored private let player = VLCMediaPlayer()
    @ObservationIgnored private var preferredVoice: String?
    @ObservationIgnored private var appliedPreferences = false
    /// Подписи внешних дорожек в порядке подключения. VLC называет их
    /// безлико — «Track 3», — и без этого выбрать язык невозможно.
    @ObservationIgnored private var externalAudioLabels: [String] = []
    @ObservationIgnored private var externalSubtitleLabels: [String] = []

    public override init() {
        super.init()
        surface.backgroundColor = .black
        player.drawable = surface
        player.delegate = self
    }

    /// - Parameters:
    ///   - externalAudio: звуковые дорожки отдельными файлами, например
    ///     перевод Гоблина в `.ac3` рядом с видео.
    ///   - voice: перевод, выбранный в листе «Как смотреть». Совпадающая
    ///     дорожка включится сама.
    public func load(
        _ url: URL,
        externalAudio: [LabeledTrack] = [],
        subtitles: [LabeledTrack] = [],
        voice: String? = nil
    ) {
        activateAudioSession()
        preferredVoice = voice
        appliedPreferences = false
        externalAudioLabels = externalAudio.map(\.label)
        externalSubtitleLabels = subtitles.map(\.label)

        let media = VLCMedia(url: url)
        // Торрент отдаёт данные неровно: без запаса в несколько секунд
        // картинка будет замирать на каждом провале скорости.
        media.addOptions(["network-caching": 5000])
        player.media = media

        for audio in externalAudio {
            player.addPlaybackSlave(audio.url, type: .audio, enforce: false)
        }
        for subtitle in subtitles {
            player.addPlaybackSlave(subtitle.url, type: .subtitle, enforce: false)
        }
        player.play()
    }

    public func togglePlay() {
        if player.isPlaying { player.pause() } else { player.play() }
    }

    public func seek(to seconds: TimeInterval) {
        guard duration > 0 else { return }
        player.position = Float(max(0, min(1, seconds / duration)))
        time = seconds
    }

    public func skip(by seconds: TimeInterval) {
        seek(to: max(0, min(duration, time + seconds)))
    }

    public func setRate(_ value: Float) {
        player.rate = value
        rate = value
    }

    public func selectAudio(_ track: PlayerTrack) {
        player.currentAudioTrackIndex = track.id
        currentAudio = track.id
    }

    public func selectSubtitle(_ track: PlayerTrack?) {
        let id = track?.id ?? -1
        player.currentVideoSubTitleIndex = id
        currentSubtitle = track?.id
    }

    public func stop() {
        player.stop()
        // Другие приложения — музыка, подкасты — получают звук обратно.
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Сессия воспроизведения фильма.
    ///
    /// Без неё iOS применяет категорию по умолчанию, которая подчиняется
    /// переключателю беззвучного режима: фильм на телефоне в беззвучном
    /// режиме шёл бы без звука. И фоновый звук, объявленный в Info.plist,
    /// без активной сессии воспроизведения не работает.
    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, policy: .longFormVideo)
        try? session.setActive(true)
    }

    // MARK: - Состояние

    fileprivate func refreshState() {
        switch player.state {
        case .opening: status = .opening
        case .buffering: status = player.isPlaying ? .playing : .buffering
        case .playing: status = .playing
        case .paused: status = .paused
        case .ended, .stopped: status = .ended
        case .error: status = .failed
        default: break
        }
        refreshTracks()
    }

    fileprivate func refreshTime() {
        if videoAspect == nil {
            let size = player.videoSize
            if size.width > 0, size.height > 0 { videoAspect = size.width / size.height }
        }
        time = TimeInterval(player.time.intValue) / 1000
        if let length = player.media?.length.intValue, length > 0 {
            duration = TimeInterval(length) / 1000
        }
        if status == .opening || status == .buffering, player.isPlaying { status = .playing }
        refreshTracks()
    }

    private func refreshTracks() {
        let audio = Self.label(
            Self.tracks(names: player.audioTrackNames, indexes: player.audioTrackIndexes),
            external: externalAudioLabels
        )
        if audio != audioTracks { audioTracks = audio }
        currentAudio = player.currentAudioTrackIndex

        let subtitles = Self.label(
            Self.tracks(names: player.videoSubTitlesNames, indexes: player.videoSubTitlesIndexes)
                .filter { $0.id >= 0 },
            external: externalSubtitleLabels
        )
        if subtitles != subtitleTracks { subtitleTracks = subtitles }
        let subtitle = player.currentVideoSubTitleIndex
        currentSubtitle = subtitle >= 0 ? subtitle : nil

        // Дорожки становятся известны только после начала воспроизведения,
        // поэтому выбор применяется здесь и один раз: дальше решает зритель.
        if !appliedPreferences, !audio.isEmpty, player.isPlaying {
            appliedPreferences = true
            if let match = TrackMatcher.bestAudio(in: audio, voice: preferredVoice),
               match.id != player.currentAudioTrackIndex {
                selectAudio(match)
            }
            // VLC сам включает первые подключённые субтитры — часто на
            // чужом языке. При переводе они выключены, при оригинале — русские.
            selectSubtitle(TrackMatcher.bestSubtitle(in: subtitles, voice: preferredVoice))
        }
    }

    /// Подменяет безликие имена внешних дорожек подписями из раздачи.
    /// Внешние дорожки VLC добавляет в конец списка в порядке подключения.
    private static func label(_ tracks: [PlayerTrack], external labels: [String]) -> [PlayerTrack] {
        let generic = tracks.filter { TrackMatcher.isGenericName($0.name) }
        let tail = generic.suffix(labels.count)
        var names: [Int32: String] = [:]
        if !labels.isEmpty, tail.count == labels.count {
            for (track, label) in zip(tail, labels) { names[track.id] = label }
        }
        return tracks.map { track in
            PlayerTrack(id: track.id, name: names[track.id] ?? TrackMatcher.displayName(track.name))
        }
    }

    private static func tracks(names: [Any]?, indexes: [Any]?) -> [PlayerTrack] {
        let names = (names ?? []).map { "\($0)" }
        let ids = (indexes ?? []).compactMap { ($0 as? NSNumber)?.int32Value }
        return zip(ids, names).map { PlayerTrack(id: $0, name: $1) }
    }
}

extension VideoPlayerModel: VLCMediaPlayerDelegate {
    // VLC зовёт делегата со своих потоков, поэтому состояние переносится
    // на главный поток явно.
    nonisolated public func mediaPlayerStateChanged(_ aNotification: Notification) {
        Task { @MainActor in self.refreshState() }
    }

    nonisolated public func mediaPlayerTimeChanged(_ aNotification: Notification) {
        Task { @MainActor in self.refreshTime() }
    }
}

/// Внешняя дорожка с человеческой подписью.
public struct LabeledTrack: Sendable, Hashable {
    public let url: URL
    public let label: String

    public init(url: URL, label: String) {
        self.url = url
        self.label = label
    }
}

/// Поверхность видео для SwiftUI.
public struct VideoSurface: UIViewRepresentable {
    let model: VideoPlayerModel

    public init(model: VideoPlayerModel) {
        self.model = model
    }

    public func makeUIView(context: Context) -> UIView { model.surface }
    public func updateUIView(_ uiView: UIView, context: Context) {}
}
#endif
