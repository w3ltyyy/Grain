#if canImport(MobileVLCKit) || canImport(VLCKit)
import Foundation
#if canImport(MobileVLCKit)
import UIKit
#else
import AppKit
#endif
import AVKit
import SwiftUI
import CoreMedia
#if canImport(MobileVLCKit)
import MobileVLCKit
#else
import VLCKit
#endif
import CVLCVideo

/// «Картинка в картинке» для любого файла, включая MKV.
///
/// Системный PiP умеет показывать только свой плеер или готовые кадры в
/// `AVSampleBufferDisplayLayer`. VLC отдаёт кадры в память через свои
/// видеоколбэки, а мы — в слой. Режимов два:
///
/// - **Встроенный.** Основной плеер всё время рисует в этот слой, и он же
///   показывает видео в приложении. Тогда окошко открывается само, когда
///   зритель уходит из приложения, и следующая серия продолжается прямо в
///   нём. Цена — копия каждого кадра, поэтому режим выключаемый.
/// - **Передача.** Основной плеер рисует как обычно, а на время PiP с той
///   же секунды открывается второй VLC, который рисует в слой. Основной
///   ждёт и потом продолжает с места, где остановилось окошко.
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
    /// Основной плеер рисует в слой PiP — окошко откроется само.
    public private(set) var isInline = false

    public static var isSupported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    /// Вид со слоем кадров. Должен быть в окне, когда PiP запускается:
    /// окошко вылетает из него.
    public let displayView = SampleLayerView()

    /// Зритель вернул окошко в приложение.
    @ObservationIgnored public var onRestore: (() -> Void)?
    /// Передача закончилась: где остановились и играть ли дальше.
    @ObservationIgnored public var onFinish: ((_ position: TimeInterval, _ playing: Bool) -> Void)?
    /// Окошко открывается само при выходе из приложения. Видео рисуется
    /// через слой всегда, настройка решает только это.
    @ObservationIgnored public var startsAutomatically = true {
        didSet {
            #if os(iOS)
            if isInline { controller?.canStartPictureInPictureAutomaticallyFromInline = startsAutomatically }
            #endif
        }
    }

    @ObservationIgnored private var controller: AVPictureInPictureController?
    @ObservationIgnored private var player: VLCMediaPlayer?
    @ObservationIgnored private var source: Source?
    @ObservationIgnored private var inlineDuration: (() -> TimeInterval)?
    @ObservationIgnored private var timebase: CMTimebase?
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    @ObservationIgnored private var possibleObservation: NSKeyValueObservation?
    @ObservationIgnored private var appliedTracks = false
    @ObservationIgnored private var restoring = false
    @ObservationIgnored private var sink: FrameSink?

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

    private var duration: TimeInterval {
        isInline ? inlineDuration?() ?? 0 : source?.duration ?? 0
    }

    // MARK: - Встроенный режим

    /// Основной плеер рисует в слой. Вызывается один раз для плеера:
    /// колбэки libvlc снять нельзя.
    func attach(to player: VLCMediaPlayer, duration: @escaping () -> TimeInterval) {
        guard let native = Self.nativePlayer(player) else { return }
        isInline = true
        self.player = player
        inlineDuration = duration
        install(on: native, format: .native)
        let controller = self.controller ?? makeController()
        #if os(iOS)
        controller.canStartPictureInPictureAutomaticallyFromInline = startsAutomatically
        #endif
        startSync()
    }

    /// Основной плеер снова рисует сам.
    func detach() {
        guard isInline else { return }
        if let controller, controller.isPictureInPictureActive { controller.stopPictureInPicture() }
        #if os(iOS)
        controller?.canStartPictureInPictureAutomaticallyFromInline = false
        #endif
        syncTask?.cancel()
        syncTask = nil
        player = nil
        sink = nil
        inlineDuration = nil
        isInline = false
        isActive = false
        flush()
    }

    /// Новое видео: старый кадр не должен висеть.
    func flush() {
        displayView.sampleLayer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
    }

    // MARK: - Запуск

    /// Встроенный режим: окошко из того же плеера.
    func startInline() {
        guard isInline, let controller else { return }
        restoring = false
        startWhenPossible(controller)
    }

    /// Передача: второй плеер с той же секунды.
    func start(_ source: Source) {
        guard Self.isSupported, !isInline, player == nil else { return }
        self.source = source
        appliedTracks = false
        restoring = false
        isStarting = true
        flush()

        let player = VLCMediaPlayer()
        self.player = player
        guard let native = Self.nativePlayer(player) else {
            teardown()
            return
        }
        // Окошко маленькое: больше 1280 точек по ширине не нужно.
        install(on: native, format: .bgra(maxWidth: 1280))

        let media = VLCMedia(url: source.url)
        // Данные уже в кэше движка — большой запас не нужен.
        media.addOptions(["network-caching": 2500, "start-time": source.position])
        media.addOptions(source.options)
        player.media = media
        for audio in source.audio { player.addPlaybackSlave(audio, type: .audio, enforce: false) }
        for subtitle in source.subtitles { player.addPlaybackSlave(subtitle, type: .subtitle, enforce: false) }
        player.play()
        if source.rate != 1 { player.rate = source.rate }

        startWhenPossible(controller ?? makeController())
        startSync()
    }

    private func startWhenPossible(_ controller: AVPictureInPictureController) {
        if controller.isPictureInPicturePossible {
            controller.startPictureInPicture()
            return
        }
        possibleObservation = controller.observe(\.isPictureInPicturePossible, options: [.new]) { [weak self] controller, _ in
            guard controller.isPictureInPicturePossible else { return }
            Task { @MainActor in
                guard let self, self.possibleObservation != nil else { return }
                self.possibleObservation = nil
                self.controller?.startPictureInPicture()
            }
        }
    }

    /// Закрыть окошко.
    public func stop() {
        if let controller, controller.isPictureInPictureActive {
            controller.stopPictureInPicture()
        } else if !isInline, player != nil {
            finish()
        }
    }

    /// Вернуть видео в приложение и играть дальше здесь.
    public func restore() {
        restoring = true
        stop()
    }

    /// Плеер закрыт совсем или открыто другое видео. Во встроенном режиме
    /// новое видео (следующая серия) остаётся в окошке — закрывает его
    /// только остановка плеера.
    func cancel(closing: Bool) {
        if isInline {
            if closing, let controller, controller.isPictureInPictureActive { controller.stopPictureInPicture() }
            return
        }
        onFinish = nil
        stop()
        teardown()
    }

    private func install(on native: OpaquePointer, format: FrameSink.Format) {
        timebase = makeTimebase()
        let sink = FrameSink(layer: displayView.sampleLayer, format: format)
        self.sink = sink
        // VLC может позвать колбэк и после остановки плеера: приёмник
        // кадров не освобождается никогда. Он крошечный — пул буферов
        // отпускается, когда VLC закрывает вывод.
        let opaque = Unmanaged.passRetained(sink).toOpaque()
        libvlc_video_set_format_callbacks(native, frameFormat, frameCleanup)
        libvlc_video_set_callbacks(native, frameLock, frameUnlock, frameDisplay, opaque)
    }

    private func makeTimebase() -> CMTimebase? {
        var timebase: CMTimebase?
        CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &timebase)
        if let timebase {
            CMTimebaseSetTime(timebase, time: CMTime(seconds: source?.position ?? 0, preferredTimescale: 600))
            CMTimebaseSetRate(timebase, rate: 0)
            displayView.sampleLayer.controlTimebase = timebase
        }
        return timebase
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
        if !isInline {
            if playing, !appliedTracks { applyTracks() }
            if playing, isStarting, sink?.hasFrames == true { isStarting = false }
        }
        let now = time
        if abs(CMTimebaseGetTime(timebase).seconds - now) > 0.6 {
            CMTimebaseSetTime(timebase, time: CMTime(seconds: now, preferredTimescale: 600))
        }
        let rate = playing ? Double(player.rate) : 0
        if CMTimebaseGetRate(timebase) != rate {
            CMTimebaseSetRate(timebase, rate: rate)
            controller?.invalidatePlaybackState()
        }
        if !isInline, player.state == .ended || player.state == .error {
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
        guard !isInline else { return }
        syncTask?.cancel()
        syncTask = nil
        possibleObservation = nil
        if let player {
            player.stop()
            self.player = nil
        }
        sink = nil
        flush()
        isStarting = false
        isActive = false
    }

    fileprivate func didStop() {
        possibleObservation = nil
        if isInline {
            isActive = false
            isStarting = false
            // Закрыли крестиком — пауза, как у системного плеера.
            if !restoring { player?.pause() }
            restoring = false
        } else if player != nil {
            finish()
        }
    }
}

// MARK: - Делегаты PiP

extension PictureInPicture: AVPictureInPictureControllerDelegate {
    nonisolated public func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        Task { @MainActor in
            self.isActive = true
            self.isStarting = false
        }
    }

    nonisolated public func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        Task { @MainActor in self.didStop() }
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
        Task { @MainActor in self.didStop() }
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
            let duration = self.duration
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
            let duration = self.duration
            if let player = self.player, duration > 0 {
                let target = max(0, min(duration - 1, self.time + skipInterval.seconds))
                player.position = Float(target / duration)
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
public final class SampleLayerView: PlatformView {
    #if os(iOS)
    public override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
    #else
    public override func makeBackingLayer() -> CALayer { AVSampleBufferDisplayLayer() }
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }
    #endif

    var sampleLayer: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        #if os(iOS)
        backgroundColor = .black
        isUserInteractionEnabled = false
        #else
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        #endif
        sampleLayer.videoGravity = .resizeAspect
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// Слой кадров для SwiftUI в режиме передачи: лежит под видео основного
/// плеера. Во встроенном режиме слой живёт внутри поверхности видео.
public struct PictureInPictureLayer {
    let pip: PictureInPicture

    public init(pip: PictureInPicture) {
        self.pip = pip
    }

    @MainActor
    fileprivate func makeContainer() -> PlatformView {
        let container = PlatformView()
        #if os(iOS)
        container.isUserInteractionEnabled = false
        #endif
        if !pip.isInline {
            pip.displayView.removeFromSuperview()
            pip.displayView.frame = container.bounds
            pip.displayView.autoresizingMask = PlatformView.fillsParent
            container.addSubview(pip.displayView)
        }
        return container
    }
}

#if os(iOS)
extension PictureInPictureLayer: UIViewRepresentable {
    public func makeUIView(context: Context) -> UIView { makeContainer() }
    public func updateUIView(_ uiView: UIView, context: Context) {}
}
#else
extension PictureInPictureLayer: NSViewRepresentable {
    public func makeNSView(context: Context) -> NSView { makeContainer() }
    public func updateNSView(_ nsView: NSView, context: Context) {}
}
#endif

// MARK: - Кадры из VLC

/// Принимает кадры VLC с его потока вывода и отдаёт их слою.
///
/// VLC берёт память под кадр (`lock`), рисует туда картинку с субтитрами,
/// просит показать (`display`) и отпускает (`unlock`). Кадров в работе
/// несколько сразу, поэтому каждый — отдельный `CVPixelBuffer` из пула:
/// его адрес и есть «номер» кадра в колбэках.
final class FrameSink: @unchecked Sendable {
    enum Format {
        /// Как отдаёт декодер — без пересчёта цвета, только копия: кадр
        /// аппаратного декодера в BGRA так и берётся, остальное — в NV12.
        /// Свой вывод VLC на iOS 10-битный кадр (HEVC Main10, HDR) рисует
        /// зелёно-фиолетовым, а здесь VLC сам сводит его к 8 битам.
        case native
        /// Для окошка передачи: меньше и проще.
        case bgra(maxWidth: UInt32)
    }

    /// Очередь кадров слоя. Сам слой живёт на главном потоке, а его
    /// очередь Apple разрешает пополнять из любого — с потока VLC.
    private let renderer: AVSampleBufferVideoRenderer
    private let format: Format
    private let lock = NSLock()
    private var pool: CVPixelBufferPool?
    private var description: CMVideoFormatDescription?
    private(set) var hasFrames = false

    @MainActor
    init(layer: AVSampleBufferDisplayLayer, format: Format) {
        self.renderer = layer.sampleBufferRenderer
        self.format = format
    }

    /// Размеры и шаг строк для VLC. Возвращает число кадров в пуле VLC.
    func configure(
        chroma: UnsafeMutablePointer<CChar>, width: inout UInt32, height: inout UInt32,
        pitches: UnsafeMutablePointer<UInt32>, lines: UnsafeMutablePointer<UInt32>
    ) -> UInt32 {
        guard width > 0, height > 0 else { return 0 }
        let pixelFormat: OSType
        let code: String
        let offered = String(decoding: (0..<4).map { UInt8(bitPattern: chroma[$0]) }, as: UTF8.self)
        switch format {
        case .native where ["CVPB", "BGRA", "RV32"].contains(offered):
            pixelFormat = kCVPixelFormatType_32BGRA
            code = "BGRA"
        case .native:
            pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            code = "NV12"
            width &= ~1
            height &= ~1
        case .bgra(let maxWidth):
            pixelFormat = kCVPixelFormatType_32BGRA
            code = "BGRA"
            if width > maxWidth {
                height = UInt32((Double(height) * Double(maxWidth) / Double(width)).rounded()) & ~1
                width = maxWidth
            }
        }
        for (index, byte) in code.utf8.enumerated() { chroma[index] = CChar(bitPattern: byte) }

        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
            kCVPixelBufferWidthKey as String: Int(width),
            kCVPixelBufferHeightKey as String: Int(height),
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ]
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attributes as CFDictionary, &pool)
        guard let pool else { return 0 }
        var sample: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &sample)
        guard let sample else { return 0 }
        if CVPixelBufferIsPlanar(sample) {
            for plane in 0..<CVPixelBufferGetPlaneCount(sample) {
                pitches[plane] = UInt32(CVPixelBufferGetBytesPerRowOfPlane(sample, plane))
                lines[plane] = UInt32(CVPixelBufferGetHeightOfPlane(sample, plane))
            }
        } else {
            pitches[0] = UInt32(CVPixelBufferGetBytesPerRow(sample))
            lines[0] = height
        }
        lock.withLock {
            self.pool = pool
            description = nil
        }
        return 3
    }

    /// Кадры в работе. VLC отпускает кадр (`unlock`) и просит показать его
    /// (`display`) в разном порядке, поэтому буфер живёт здесь до показа.
    /// Незнакомый адрес просто пропускается — ничего не разыменовывается.
    private var live: [(id: UnsafeMutableRawPointer, buffer: CVPixelBuffer, locked: Bool)] = []

    /// Память под новый кадр.
    func acquire(_ planes: UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> UnsafeMutableRawPointer? {
        guard let pool = lock.withLock({ self.pool }) else { return nil }
        var created: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &created)
        guard let buffer = created else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        if CVPixelBufferIsPlanar(buffer) {
            for plane in 0..<CVPixelBufferGetPlaneCount(buffer) {
                planes[plane] = CVPixelBufferGetBaseAddressOfPlane(buffer, plane)
            }
        } else {
            planes[0] = CVPixelBufferGetBaseAddress(buffer)
        }
        let id = Unmanaged.passUnretained(buffer).toOpaque()
        lock.withLock {
            live.append((id, buffer, true))
            // Пропущенные кадры не показываются — держим только последние.
            while live.count > 8 {
                let dropped = live.removeFirst()
                if dropped.locked { CVPixelBufferUnlockBaseAddress(dropped.buffer, []) }
            }
        }
        return id
    }

    func release(_ picture: UnsafeMutableRawPointer?) {
        guard let picture else { return }
        lock.withLock {
            guard let index = live.firstIndex(where: { $0.id == picture }), live[index].locked else { return }
            CVPixelBufferUnlockBaseAddress(live[index].buffer, [])
            live[index].locked = false
        }
    }

    func display(_ picture: UnsafeMutableRawPointer?) {
        guard let picture else { return }
        let buffer: CVPixelBuffer? = lock.withLock {
            guard let index = live.firstIndex(where: { $0.id == picture }) else { return nil }
            let entry = live.remove(at: index)
            if entry.locked { CVPixelBufferUnlockBaseAddress(entry.buffer, []) }
            return entry.buffer
        }
        guard let buffer else { return }
        if description == nil {
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescriptionOut: &description)
        }
        guard let description else { return }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescription: description,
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
        if renderer.status == .failed { renderer.flush() }
        renderer.enqueue(sample)
        hasFrames = true
    }

    func reset() {
        lock.withLock {
            for entry in live where entry.locked { CVPixelBufferUnlockBaseAddress(entry.buffer, []) }
            live = []
            pool = nil
            description = nil
        }
    }
}

private func sink(_ opaque: UnsafeMutableRawPointer?) -> FrameSink? {
    opaque.map { Unmanaged<FrameSink>.fromOpaque($0).takeUnretainedValue() }
}

private let frameFormat: libvlc_video_format_cb = { opaque, chroma, width, height, pitches, lines in
    guard let opaque, let target = sink(opaque.pointee), let chroma, let width, let height,
          let pitches, let lines else { return 0 }
    return target.configure(chroma: chroma, width: &width.pointee, height: &height.pointee, pitches: pitches, lines: lines)
}

private let frameCleanup: libvlc_video_cleanup_cb = { opaque in
    sink(opaque)?.reset()
}

private let frameLock: libvlc_video_lock_cb = { opaque, planes in
    guard let planes else { return nil }
    return sink(opaque)?.acquire(planes)
}

private let frameUnlock: libvlc_video_unlock_cb = { opaque, picture, _ in
    sink(opaque)?.release(picture)
}

private let frameDisplay: libvlc_video_display_cb = { opaque, picture in
    sink(opaque)?.display(picture)
}
#endif
