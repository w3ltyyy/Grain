#if canImport(MobileVLCKit) || canImport(VLCKit)
import AVFoundation
import CoreGraphics
import Foundation
import Observation
#if canImport(MobileVLCKit)
import MobileVLCKit
#else
import VLCKit
#endif
import CVLCVideo

/// Кадры при перемотке: куда попадёшь.
///
/// Кадр снимает отдельный маленький плеер — по одному на кадр: так первый
/// же показанный кадр точно тот самый, а не остаток прошлого места. Звук,
/// субтитры и аппаратный декодер ему не нужны: читается один ключевой кадр.
@MainActor
@Observable
public final class ScrubPreview {

    /// Кадр под пальцем. Пока точный не готов — ближайший из снятых.
    public private(set) var image: CGImage?

    /// Можно ли просить кадры у раздачи, а не только у файла на диске.
    @ObservationIgnored public var allowsStreaming = true

    @ObservationIgnored private var url: URL?
    @ObservationIgnored private var usesSystem = false
    @ObservationIgnored private var duration: TimeInterval = 0
    @ObservationIgnored private var frames: [Int: CGImage] = [:]
    /// В каком порядке снимали — старые уходят первыми.
    @ObservationIgnored private var order: [Int] = []
    @ObservationIgnored private var wanted: Int?
    @ObservationIgnored private var working: Task<Void, Never>?
    /// Места, где кадра не вышло: второй раз за перемотку не пробуем.
    @ObservationIgnored private var failed: Set<Int> = []

    private static let limit = 120

    public init() {}

    /// Другое видео: прежние кадры ни к чему.
    func reset(url: URL?, usesSystem: Bool = false) {
        guard url != self.url || usesSystem != self.usesSystem else { return }
        self.url = url
        self.usesSystem = usesSystem
        working?.cancel()
        working = nil
        wanted = nil
        frames = [:]
        order = []
        failed = []
        image = nil
    }

    /// Шаг кадров: у двухчасового фильма — десять секунд.
    static func step(for duration: TimeInterval) -> TimeInterval {
        min(15, max(4, (duration / 720).rounded()))
    }

    /// Палец на этой секунде.
    public func show(at time: TimeInterval, duration: TimeInterval) {
        guard let url, duration > 0, url.isFileURL || allowsStreaming else { return }
        self.duration = duration
        let step = Self.step(for: duration)
        let slot = Int(max(0, min(duration - 1, time)) / step)
        image = nearest(to: slot)
        guard frames[slot] == nil, !failed.contains(slot), wanted != slot else { return }
        wanted = slot
        run()
    }

    /// Палец убран.
    public func hide() {
        working?.cancel()
        working = nil
        wanted = nil
        image = nil
        failed = []
    }

    /// Ближе полуминуты — лучше, чем пустая рамка; дальше — обманывает.
    private func nearest(to slot: Int) -> CGImage? {
        if let exact = frames[slot] { return exact }
        let reach = Int(30 / Self.step(for: duration))
        for distance in stride(from: 1, through: max(1, reach), by: 1) {
            if let found = frames[slot - distance] ?? frames[slot + distance] { return found }
        }
        return nil
    }

    /// Один кадр за раз: следующим берётся тот, что нужен сейчас.
    private func run() {
        guard working == nil, let url else { return }
        // Раздачу не дёргаем на каждое движение: только там, где палец
        // задержался.
        let pause: Duration = url.isFileURL ? .milliseconds(40) : .milliseconds(300)
        working = Task { [weak self] in
            while let self, !Task.isCancelled, let slot = self.wanted {
                try? await Task.sleep(for: pause)
                guard !Task.isCancelled else { return }
                if self.wanted != slot { continue }
                let time = (Double(slot) + 0.5) * Self.step(for: self.duration)
                // MP4 снимает системный плеер: VLC у этого формата отдаёт
                // сначала самый первый кадр файла, а не нужный.
                let frame = self.usesSystem || ["mp4", "m4v", "mov"].contains(url.pathExtension.lowercased())
                    ? await Self.systemFrame(url, at: time)
                    : await FrameGrabber.frame(url, at: time, timeout: url.isFileURL ? 5 : 12)
                guard !Task.isCancelled, self.url == url else { return }
                if let frame { self.keep(frame, for: slot) } else { self.failed.insert(slot) }
                if self.wanted == slot {
                    self.wanted = nil
                    if let frame { self.image = frame }
                }
            }
            self?.working = nil
        }
    }

    private func keep(_ frame: CGImage, for slot: Int) {
        frames[slot] = frame
        order.append(slot)
        while order.count > Self.limit { frames[order.removeFirst()] = nil }
    }

    /// HDR, Dolby Vision и обычный MP4.
    nonisolated private static func systemFrame(_ url: URL, at time: TimeInterval) async -> CGImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 400, height: 400)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 8, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 8, preferredTimescale: 600)
        return try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
    }
}

// MARK: - Кадр из VLC

/// Один кадр одним плеером.
private final class FrameGrabber: @unchecked Sendable {
    private static let width: UInt32 = 400
    /// Открывает и закрывает плееры: и то и другое ждёт потоки VLC.
    private static let queue = DispatchQueue(label: "app.grain.scrub", qos: .userInitiated)

    private let lock = NSLock()
    private var continuation: CheckedContinuation<CGImage?, Never>?
    private var buffer: UnsafeMutableRawPointer?
    private var size: (width: Int, height: Int, pitch: Int) = (0, 0, 0)
    private var player: VLCMediaPlayer?

    static func frame(_ url: URL, at time: TimeInterval, timeout: TimeInterval) async -> CGImage? {
        let grabber = FrameGrabber()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.async { grabber.start(url, at: time, timeout: timeout, continuation) }
            }
        } onCancel: {
            grabber.finish(nil)
        }
    }

    private func start(_ url: URL, at time: TimeInterval, timeout: TimeInterval, _ continuation: CheckedContinuation<CGImage?, Never>) {
        // Отменили раньше, чем начали.
        let cancelled = lock.withLock { () -> Bool in
            if done { return true }
            self.continuation = continuation
            return false
        }
        if cancelled { return continuation.resume(returning: nil) }

        let player = VLCMediaPlayer()
        guard let native = NativePlayerPointer.of(player) else { return finish(nil) }
        lock.withLock { self.player = player }
        let opaque = Unmanaged.passRetained(self).toOpaque()
        libvlc_video_set_format_callbacks(native, grabFormat, grabCleanup)
        libvlc_video_set_callbacks(native, grabLock, grabUnlock, grabDisplay, opaque)

        let media = VLCMedia(url: url)
        media.addOptions([
            "start-time": time,
            "no-audio": NSNull(), "no-spu": NSNull(), "no-sub-autodetect-file": NSNull(),
            "input-fast-seek": NSNull(),
            "network-caching": 150, "file-caching": 100,
            "codec": "avcodec,none", "avcodec-hw": "none", "avcodec-skiploopfilter": 4, "avcodec-fast": NSNull(),
        ])
        player.media = media
        player.play()
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in self?.finish(nil) }
    }

    private var done = false

    func finish(_ image: CGImage?) {
        let (waiting, player) = lock.withLock { () -> (CheckedContinuation<CGImage?, Never>?, VLCMediaPlayer?) in
            guard !done else { return (nil, nil) }
            done = true
            defer {
                continuation = nil
                self.player = nil
            }
            return (continuation, self.player)
        }
        waiting?.resume(returning: image)
        guard let player else { return }
        nonisolated(unsafe) let closing = player
        // Не с потока VLC. Остановка идёт в фоне, и колбэки приходят ещё
        // какое-то время: приёмник отпускается только в ``cleanup()``.
        Self.queue.async { closing.stop() }
    }

    /// VLC закрыл вывод: память под кадр больше не нужна. Сам приёмник живёт
    /// ещё немного — на случай запоздавшего колбэка.
    fileprivate func cleanup() {
        let first = lock.withLock { () -> Bool in
            buffer?.deallocate()
            buffer = nil
            defer { cleaned = true }
            return !cleaned
        }
        guard first else { return }
        DispatchQueue.global().asyncAfter(deadline: .now() + 30) { Unmanaged.passUnretained(self).release() }
    }

    private var cleaned = false

    // MARK: Колбэки

    fileprivate func configure(
        chroma: UnsafeMutablePointer<CChar>, width: inout UInt32, height: inout UInt32,
        pitches: UnsafeMutablePointer<UInt32>, lines: UnsafeMutablePointer<UInt32>
    ) -> UInt32 {
        guard width > 0, height > 0 else { return 0 }
        for (index, byte) in "BGRA".utf8.enumerated() { chroma[index] = CChar(bitPattern: byte) }
        if width > Self.width {
            height = max(2, UInt32((Double(height) * Double(Self.width) / Double(width)).rounded()) & ~1)
            width = Self.width
        }
        // Строки — с запасом на выравнивание: масштабировщик пишет блоками.
        let pitch = (Int(width) * 4 + 63) & ~63
        pitches[0] = UInt32(pitch)
        lines[0] = height
        let size = (width: Int(width), height: Int(height), pitch: pitch)
        lock.withLock {
            buffer?.deallocate()
            buffer = .allocate(byteCount: pitch * (size.height + 16), alignment: 64)
            self.size = size
        }
        return 1
    }

    fileprivate func memory() -> UnsafeMutableRawPointer? { lock.withLock { buffer } }

    fileprivate func display() {
        let image: CGImage? = lock.withLock {
            guard !done, let buffer, size.width > 0 else { return nil }
            let data = Data(bytes: buffer, count: size.pitch * size.height)
            guard let provider = CGDataProvider(data: data as CFData) else { return nil }
            return CGImage(
                width: size.width, height: size.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size.pitch,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
            )
        }
        if let image { finish(image) }
    }

    deinit { buffer?.deallocate() }
}

private func grabber(_ opaque: UnsafeMutableRawPointer?) -> FrameGrabber? {
    opaque.map { Unmanaged<FrameGrabber>.fromOpaque($0).takeUnretainedValue() }
}

private let grabFormat: libvlc_video_format_cb = { opaque, chroma, width, height, pitches, lines in
    guard let opaque, let target = grabber(opaque.pointee), let chroma, let width, let height,
          let pitches, let lines else { return 0 }
    return target.configure(chroma: chroma, width: &width.pointee, height: &height.pointee, pitches: pitches, lines: lines)
}

private let grabCleanup: libvlc_video_cleanup_cb = { grabber($0)?.cleanup() }

private let grabLock: libvlc_video_lock_cb = { opaque, planes in
    planes?[0] = grabber(opaque)?.memory()
    return nil
}

private let grabUnlock: libvlc_video_unlock_cb = { _, _, _ in }

private let grabDisplay: libvlc_video_display_cb = { opaque, _ in
    grabber(opaque)?.display()
}

/// Указатель на плеер libvlc внутри VLCKit: свойство есть, но в публичных
/// заголовках не объявлено.
enum NativePlayerPointer {
    static func of(_ player: VLCMediaPlayer) -> OpaquePointer? {
        let selector = NSSelectorFromString("libVLCMediaPlayer")
        guard player.responds(to: selector) else { return nil }
        typealias Getter = @convention(c) (AnyObject, Selector) -> UnsafeMutableRawPointer?
        let getter = unsafeBitCast(player.method(for: selector), to: Getter.self)
        return getter(player, selector).map { OpaquePointer($0) }
    }
}
#endif
