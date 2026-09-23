#if canImport(MobileVLCKit)
import Foundation
import UIKit
import AVKit
import SwiftUI
import CoreMedia
import MobileVLCKit
import CVLCVideo

/// «Картинка в картинке» для любого файла, включая MKV.
///
/// Системный PiP умеет показывать только свой плеер или готовые кадры в
/// `AVSampleBufferDisplayLayer`. Поэтому на время PiP видео открывает
/// второй VLC с той же секунды, но рисует он не на экран, а в память:
/// каждый кадр (уже с субтитрами) уходит в слой, а слой — в окошко PiP.
/// Основной плеер в это время стоит и после PiP продолжает с того же места.
@MainActor
@Observable
public final class PictureInPicture: NSObject {

    public struct Source {
        let url: URL
        let audio: [URL]
        let subtitles: [URL]
        let options: [String: Any]
        let position: TimeInterval
        let duration: TimeInterval
        let audioTrack: Int32?
        let subtitleTrack: Int32?
        let delays: (subtitle: TimeInterval, audio: TimeInterval)
        let rate: Float
    }

    /// Окошко PiP на экране.
    public private(set) var isActive = false
    /// PiP запускается: второй плеер открывает файл.
    public private(set) var isStarting = false

    public static var isSupported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    /// Вид со слоем кадров. Должен быть в окне, когда зритель жмёт PiP:
    /// окошко вылетает из него.
    public let displayView = SampleLayerView()

    /// Зритель нажал «вернуть в приложение».
    @ObservationIgnored public var onRestore: (() -> Void)?
    /// PiP закрыт: где остановились и играть ли дальше в приложении.
    @ObservationIgnored public var onFinish: ((_ position: TimeInterval, _ playing: Bool) -> Void)?

    @ObservationIgnored private var controller: AVPictureInPictureController?
    @ObservationIgnored private var player: VLCMediaPlayer?
    @ObservationIgnored private var sink: FrameSink?
    @ObservationIgnored private var source: Source?
    @ObservationIgnored private var timebase: CMTimebase?
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    @ObservationIgnored private var possibleObservation: NSKeyValueObservation?
    @ObservationIgnored private var appliedTracks = false
    @ObservationIgnored private var restoring = false

    public override init() {
        super.init()
    }

    /// Где сейчас видео в окошке.
    public var time: TimeInterval {
        guard let player else { return source?.position ?? 0 }
        let now = TimeInterval(player.time.intValue) / 1000
        return now > 0 ? now : source?.position ?? 0
    }

    public var isPlaying: Bool { player?.isPlaying ?? false }

    // MARK: - Запуск

    func start(_ source: Source) {
        guard Self.isSupported, player == nil else { return }
        self.source = source
        appliedTracks = false
        restoring = false
        isStarting = true

        let layer = displayView.sampleLayer
        layer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
        var timebase: CMTimebase?
        CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &timebase)
        if let timebase {
            CMTimebaseSetTime(timebase, time: CMTime(seconds: source.position, preferredTimescale: 600))
            CMTimebaseSetRate(timebase, rate: 0)
            layer.controlTimebase = timebase
        }
        self.timebase = timebase

        let sink = FrameSink(layer: layer)
        self.sink = sink
        let player = VLCMediaPlayer()
        self.player = player
        guard let native = Self.nativePlayer(player) else {
            teardown()
            return
        }
        // VLC может позвать колбэк и после остановки плеера: приёмник
        // кадров не освобождается никогда. Он крошечный — пул буферов
        // отпускается, когда VLC закрывает вывод.
        let opaque = Unmanaged.passRetained(sink).toOpaque()
        libvlc_video_set_format_callbacks(native, frameFormat, frameCleanup)
        libvlc_video_set_callbacks(native, frameLock, frameUnlock, frameDisplay, opaque)

        let media = VLCMedia(url: source.url)
        // Данные уже в кэше движка — большой запас не нужен.
        media.addOptions(["network-caching": 2500, "start-time": source.position])
        media.addOptions(source.options)
        player.media = media
        for audio in source.audio { player.addPlaybackSlave(audio, type: .audio, enforce: false) }
        for subtitle in source.subtitles { player.addPlaybackSlave(subtitle, type: .subtitle, enforce: false) }
        player.play()
        if source.rate != 1 { player.rate = source.rate }

        let controller = self.controller ?? makeController()
        if controller.isPictureInPicturePossible {
            controller.startPictureInPicture()
        } else {
            possibleObservation = controller.observe(\.isPictureInPicturePossible, options: [.new]) { [weak self] controller, _ in
                guard controller.isPictureInPicturePossible else { return }
                Task { @MainActor in
                    guard let self, self.possibleObservation != nil else { return }
                    self.possibleObservation = nil
                    self.controller?.startPictureInPicture()
                }
            }
        }
        startSync()
    }

    /// Закрыть окошко, например зритель открыл другое видео.
    public func stop() {
        if let controller, controller.isPictureInPictureActive {
            controller.stopPictureInPicture()
        } else if player != nil {
            finish()
        }
    }

    /// Вернуть видео в приложение и играть дальше здесь.
    public func restore() {
        restoring = true
        stop()
    }

    /// Убрать без передачи позиции: плеер закрыт совсем.
    func cancel() {
        onFinish = nil
        stop()
        teardown()
    }

    private func makeController() -> AVPictureInPictureController {
        let content = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: displayView.sampleLayer, playbackDelegate: self
        )
        let controller = AVPictureInPictureController(contentSource: content)
        controller.delegate = self
        controller.requiresLinearPlayback = false
        self.controller = controller
        return controller
    }

    /// Указатель на плеер libvlc внутри VLCKit: свойство есть, но в
    /// публичных заголовках не объявлено.
    private static func nativePlayer(_ player: VLCMediaPlayer) -> OpaquePointer? {
        let selector = NSSelectorFromString("libVLCMediaPlayer")
        guard player.responds(to: selector) else { return nil }
        typealias Getter = @convention(c) (AnyObject, Selector) -> UnsafeMutableRawPointer?
        let getter = unsafeBitCast(player.method(for: selector), to: Getter.self)
        return getter(player, selector).map { OpaquePointer($0) }
    }

    // MARK: - Ход

    /// Часы слоя идут за VLC: по ним окошко рисует полосу прогресса.
    private func startSync() {
        syncTask?.cancel()
        syncTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.sync()
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private func sync() {
        guard let player, let timebase else { return }
        let playing = player.isPlaying
        if playing, !appliedTracks { applyTracks() }
        if playing, isStarting, sink?.hasFrames == true { isStarting = false }
        let now = time
        let current = CMTimebaseGetTime(timebase).seconds
        if abs(current - now) > 0.6 {
            CMTimebaseSetTime(timebase, time: CMTime(seconds: now, preferredTimescale: 600))
        }
        let rate = playing ? Double(player.rate) : 0
        if CMTimebaseGetRate(timebase) != rate {
            CMTimebaseSetRate(timebase, rate: rate)
            controller?.invalidatePlaybackState()
        }
        if player.state == .ended || player.state == .error {
            stop()
        }
    }

    /// Та же озвучка, субтитры и сдвиги, что в основном плеере.
    private func applyTracks() {
        guard let player, let source else { return }
        appliedTracks = true
        if let audio = source.audioTrack { player.currentAudioTrackIndex = audio }
        player.currentVideoSubTitleIndex = source.subtitleTrack ?? -1
        if source.delays.subtitle != 0 { player.currentVideoSubTitleDelay = Int(source.delays.subtitle * 1_000_000) }
        if source.delays.audio != 0 { player.currentAudioPlaybackDelay = Int(source.delays.audio * 1_000_000) }
    }

    private func finish() {
        let position = time
        // Играть дальше в приложении — только если окошко вернули сюда;
        // закрытое крестиком видео стоит на паузе, как у системного плеера.
        let playing = isPlaying && restoring
        teardown()
        onFinish?(position, playing)
    }

    private func teardown() {
        syncTask?.cancel()
        syncTask = nil
        possibleObservation = nil
        if let player {
            player.stop()
            self.player = nil
        }
        sink = nil
        displayView.sampleLayer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
        isStarting = false
        isActive = false
    }
}

// MARK: - Делегаты PiP

extension PictureInPicture: AVPictureInPictureControllerDelegate {
    nonisolated public func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        Task { @MainActor in self.isActive = true }
    }

    nonisolated public func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        Task { @MainActor in self.finish() }
    }

    nonisolated public func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        nonisolated(unsafe) let completion = completionHandler
        Task { @MainActor in
            self.restoring = true
            self.onRestore?()
            completion(true)
        }
    }

    nonisolated public func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        Task { @MainActor in
            if self.player != nil { self.finish() }
        }
    }
}

extension PictureInPicture: AVPictureInPictureSampleBufferPlaybackDelegate {
    nonisolated public func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {
        Task { @MainActor in
            guard let player = self.player else { return }
            if playing { player.play() } else { player.pause() }
            self.sync()
        }
    }

    nonisolated public func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        MainActor.assumeIsolated {
            let duration = source.map { $0.duration } ?? 0
            guard duration > 0 else { return CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity) }
            return CMTimeRange(start: .zero, duration: CMTime(seconds: duration, preferredTimescale: 600))
        }
    }

    nonisolated public func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool {
        MainActor.assumeIsolated {
            guard let player else { return true }
            return !player.isPlaying
        }
    }

    nonisolated public func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        didTransitionToRenderSize newRenderSize: CMVideoDimensions
    ) {}

    nonisolated public func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        skipByInterval skipInterval: CMTime,
        completion completionHandler: @escaping @Sendable () -> Void
    ) {
        Task { @MainActor in
            if let player = self.player, let source = self.source, source.duration > 0 {
                let target = max(0, min(source.duration - 1, self.time + skipInterval.seconds))
                player.position = Float(target / source.duration)
                if let timebase = self.timebase {
                    CMTimebaseSetTime(timebase, time: CMTime(seconds: target, preferredTimescale: 600))
                }
            }
            completionHandler()
        }
    }
}

// MARK: - Слой

/// Вид, чей слой — `AVSampleBufferDisplayLayer`.
public final class SampleLayerView: UIView {
    public override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }

    var sampleLayer: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        sampleLayer.videoGravity = .resizeAspect
        backgroundColor = .black
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// Слой кадров PiP для SwiftUI: лежит под видео основного плеера.
public struct PictureInPictureLayer: UIViewRepresentable {
    let pip: PictureInPicture

    public init(pip: PictureInPicture) {
        self.pip = pip
    }

    public func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.isUserInteractionEnabled = false
        pip.displayView.removeFromSuperview()
        pip.displayView.frame = container.bounds
        pip.displayView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(pip.displayView)
        return container
    }

    public func updateUIView(_ uiView: UIView, context: Context) {}
}

// MARK: - Кадры из VLC

/// Принимает кадры VLC с его потока вывода и отдаёт их слою.
///
/// VLC сначала просит память под кадр (`lock`), рисует туда картинку
/// с субтитрами, отпускает (`unlock`) и говорит «показать» (`display`).
/// Память — буферы `CVPixelBuffer` из пула, чтобы слой брал их без копий.
final class FrameSink: @unchecked Sendable {
    private let layer: AVSampleBufferDisplayLayer
    private let lock = NSLock()
    private var pool: CVPixelBufferPool?
    private var format: CMVideoFormatDescription?
    private var pending: CVPixelBuffer?
    private(set) var hasFrames = false

    init(layer: AVSampleBufferDisplayLayer) {
        self.layer = layer
    }

    /// Окошко PiP маленькое: больше 1280 точек по ширине не нужно, а
    /// перевод кадров в BGRA дешевле на меньшем размере.
    func configure(width: inout UInt32, height: inout UInt32) -> UInt32? {
        guard width > 0, height > 0 else { return nil }
        if width > 1280 {
            height = UInt32((Double(height) * 1280 / Double(width)).rounded()) & ~1
            width = 1280
        }
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(width),
            kCVPixelBufferHeightKey as String: Int(height),
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ]
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attributes as CFDictionary, &pool)
        guard let pool else { return nil }
        var sample: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &sample)
        guard let sample else { return nil }
        lock.withLock {
            self.pool = pool
            format = nil
        }
        return UInt32(CVPixelBufferGetBytesPerRow(sample))
    }

    func acquire() -> UnsafeMutableRawPointer? {
        lock.withLock {
            guard let pool else { return nil }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer)
            guard let buffer else { return nil }
            CVPixelBufferLockBaseAddress(buffer, [])
            pending = buffer
            return CVPixelBufferGetBaseAddress(buffer)
        }
    }

    func release() {
        lock.withLock {
            if let pending { CVPixelBufferUnlockBaseAddress(pending, []) }
        }
    }

    func display() {
        let buffer: CVPixelBuffer? = lock.withLock {
            defer { pending = nil }
            return pending
        }
        guard let buffer else { return }
        if format == nil {
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescriptionOut: &format)
        }
        guard let format else { return }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescription: format,
            sampleTiming: &timing, sampleBufferOut: &sample
        )
        guard let sample else { return }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dictionary = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dictionary,
                                 Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        let renderer = layer.sampleBufferRenderer
        if renderer.status == .failed { renderer.flush() }
        renderer.enqueue(sample)
        hasFrames = true
    }

    func reset() {
        lock.withLock {
            pool = nil
            pending = nil
            format = nil
        }
    }
}

private func sink(_ opaque: UnsafeMutableRawPointer?) -> FrameSink? {
    opaque.map { Unmanaged<FrameSink>.fromOpaque($0).takeUnretainedValue() }
}

private let frameFormat: libvlc_video_format_cb = { opaque, chroma, width, height, pitches, lines in
    guard let opaque, let target = sink(opaque.pointee), let chroma, let width, let height,
          let pitches, let lines else { return 0 }
    for (index, byte) in "BGRA".utf8.enumerated() { chroma[index] = CChar(bitPattern: byte) }
    guard let pitch = target.configure(width: &width.pointee, height: &height.pointee) else { return 0 }
    pitches[0] = pitch
    lines[0] = height.pointee
    return 1
}

private let frameCleanup: libvlc_video_cleanup_cb = { opaque in
    sink(opaque)?.reset()
}

private let frameLock: libvlc_video_lock_cb = { opaque, planes in
    planes?[0] = sink(opaque)?.acquire()
    return nil
}

private let frameUnlock: libvlc_video_unlock_cb = { opaque, _, _ in
    sink(opaque)?.release()
}

private let frameDisplay: libvlc_video_display_cb = { opaque, _ in
    sink(opaque)?.display()
}
#endif
