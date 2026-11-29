#if canImport(MobileVLCKit) || canImport(VLCKit)
import Foundation
import SwiftUI
import AVFoundation
import Network
#if canImport(MobileVLCKit)
import UIKit
import MobileVLCKit
/// Вид, на который рисует VLC, — свой на каждой платформе.
public typealias PlatformView = UIView
#else
import AppKit
import VLCKit
public typealias PlatformView = NSView
#endif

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

    public private(set) var status: Status = .opening {
        didSet { if status != oldValue { keepDisplayAwake() } }
    }
    public private(set) var time: TimeInterval = 0
    public private(set) var duration: TimeInterval = 0
    public private(set) var audioTracks: [PlayerTrack] = []
    public private(set) var currentAudio: Int32?
    public private(set) var subtitleTracks: [PlayerTrack] = []
    public private(set) var currentSubtitle: Int32?
    /// Скорость воспроизведения.
    public private(set) var rate: Float = 1
    /// Выбранной озвучки среди дорожек нет — какой она была и что включено.
    public private(set) var voiceMismatch: (wanted: String, playing: String)?
    /// Соотношение сторон кадра — чтобы заполнить экран без полос,
    /// увеличив поверхность ровно настолько, насколько нужно.
    public private(set) var videoAspect: CGFloat?
    /// Главы файла: у рипов с BluRay и WEB-DL бывают «Opening» и «Credits».
    public private(set) var chapters: [PlayerChapter] = []

    /// Поверхность, на которую VLC рисует видео.
    public let surface = PlatformView()
    /// «Картинка в картинке»: пока окошко открыто, этот плеер стоит.
    public let pictureInPicture = PictureInPicture()
    /// Кадры при перемотке.
    public let scrubPreview = ScrubPreview()

    @ObservationIgnored private var player = VideoPlayerModel.makePlayer()
    /// Системный плеер — когда файл в HDR или Dolby Vision и его можно
    /// сыграть без VLC. Пока он есть, VLC стоит.
    @ObservationIgnored private var native: NativePlayback?

    #if os(macOS)
    @ObservationIgnored private let displayAwake = DisplayAwake()
    #endif

    /// Пока фильм открывается, грузится или идёт — экран не гаснет и
    /// заставка не включается. На паузе и после конца — как обычно.
    private func keepDisplayAwake() {
        #if os(macOS)
        displayAwake.set(status == .opening || status == .buffering || status == .playing)
        #endif
    }
    /// Видео идёт системным плеером — в полном HDR.
    public private(set) var isNative = false

    /// Звук симулятора иногда не поднимается и роняет процесс — для
    /// проверки интерфейса он выключается (`GRAIN_NO_AUDIO=1`, только
    /// отладка в симуляторе).
    private static func makePlayer() -> VLCMediaPlayer {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["GRAIN_NO_AUDIO"] != nil {
            return VLCMediaPlayer(options: ["--aout=dummy"])
        }
        #endif
        return VLCMediaPlayer()
    }
    /// Рисовать через слой PiP. Так окошко может открыться само, а кадр
    /// приходит в 8 битах: свой вывод VLC 10-битный HEVC (HDR) на iOS
    /// красит в зелёный и фиолетовый. Применяется со следующего видео.
    @ObservationIgnored public var rendersToLayer = true
    /// Как настроен текущий плеер: колбэки libvlc не снимаются, поэтому
    /// смена режима — это новый плеер.
    @ObservationIgnored private var layerMode = false
    @ObservationIgnored private var preferredVoice: String?
    @ObservationIgnored private var appliedPreferences = false
    /// Когда фильм впервые пошёл — от этого считается ожидание внешних дорожек.
    @ObservationIgnored private var playingSince: Date?
    /// Подписи внешних дорожек в порядке подключения. VLC называет их
    /// безлико — «Track 3», — и без этого выбрать язык невозможно.
    @ObservationIgnored private var externalAudioLabels: [String] = []
    @ObservationIgnored private var externalSubtitleLabels: [String] = []
    @ObservationIgnored private var lastLoad: (url: URL, audio: [LabeledTrack], subtitles: [LabeledTrack], voice: String?)?
    @ObservationIgnored private var pendingRestore: Restore?
    @ObservationIgnored private var lastStyle = SubtitleStyle()
    /// С каким масштабом субтитров открыто видео: VLC читает его только
    /// при открытии, а дальше размер меняется относительно него.
    @ObservationIgnored private var openedScale = 100
    /// Размер текста меняли на лету — у следующего видео его надо вернуть.
    @ObservationIgnored private var liveFontSize = false
    /// Параметры потока на Chromecast, когда трансляция идёт напрямую.
    @ObservationIgnored private var castOptions: [String: Any]?
    /// Главы читаются один раз, когда длина файла уже известна.
    @ObservationIgnored private var chaptersRead = false
    /// Когда время в последний раз сдвинулось. VLC во время показа почти
    /// никогда не сообщает «буферизацию»: на торренте картинка просто
    /// замирает, а состояние остаётся «играет». Поэтому замирание видно
    /// только по остановившемуся времени.
    @ObservationIgnored private var lastProgressAt = Date()

    private struct Restore {
        let position: TimeInterval
        let audio: Int32?
        let subtitle: Int32?
        let delays: (TimeInterval, TimeInterval)
    }

    public override init() {
        super.init()
        #if os(iOS)
        surface.backgroundColor = .black
        #else
        surface.wantsLayer = true
        surface.layer?.backgroundColor = NSColor.black.cgColor
        #endif
        player.drawable = surface
        player.delegate = self
        pictureInPicture.displayView.frame = surface.bounds
        pictureInPicture.displayView.autoresizingMask = PlatformView.fillsParent
    }

    /// - Parameters:
    ///   - externalAudio: звуковые дорожки отдельными файлами, например
    ///     перевод Гоблина в `.ac3` рядом с видео.
    ///   - voice: перевод, выбранный в листе «Как смотреть». Совпадающая
    ///     дорожка включится сама.
    ///   - style: размер и фон субтитров. VLC читает их при открытии
    ///     видео; размер потом меняет ``apply(style:)``.
    public func load(
        _ url: URL,
        externalAudio: [LabeledTrack] = [],
        subtitles: [LabeledTrack] = [],
        voice: String? = nil,
        style: SubtitleStyle = SubtitleStyle(),
        preferNative: Bool = false
    ) {
        activateAudioSession()
        lastPreferNative = preferNative
        if preferNative, castingTo == nil, NativePlayback.suits(url, externalAudio: !externalAudio.isEmpty) {
            loadNative(url, externalAudio: externalAudio, subtitles: subtitles, voice: voice, style: style, at: nil)
            return
        }
        leaveNative()
        // Другое видео — окошко прошлого закрывается. Во встроенном
        // режиме остаётся: следующая серия идёт прямо в нём.
        pictureInPicture.cancel(closing: false)
        if rendersToLayer != layerMode, castingTo == nil { rebuildPlayer() }
        if layerMode { pictureInPicture.flush() }
        preferredVoice = voice
        appliedPreferences = false
        playingSince = nil
        externalAudioLabels = externalAudio.map(\.label)
        externalSubtitleLabels = subtitles.map(\.label)
        lastLoad = (url, externalAudio, subtitles, voice)
        scrubPreview.reset(url: url)
        lastStyle = style
        openedScale = style.scale
        if liveFontSize {
            // Масштаб снова задаёт само видео: обычный размер VLC.
            setTextRendererFontSize(Self.defaultRelativeFontSize)
            liveFontSize = false
        }
        // Следующая серия грузится в тот же плеер — состояние прошлой
        // не должно в неё протечь.
        status = .opening
        time = 0
        duration = 0
        videoAspect = nil
        chapters = []
        chaptersRead = false
        audioTracks = []
        subtitleTracks = []
        currentAudio = nil
        currentSubtitle = nil
        voiceMismatch = nil
        lastProgressAt = Date()

        let media = VLCMedia(url: url)
        // Торрент отдаёт данные неровно: без запаса в несколько секунд
        // картинка будет замирать на каждом провале скорости.
        media.addOptions(["network-caching": 5000])
        media.addOptions(style.vlcOptions)
        // Аппаратный декодер отдаёт кадр в BGRA и сам переводит цвет.
        // Иначе 10-битный HEVC с HDR (P010) вывод VLC читает неверно:
        // на iPhone вся картинка зелёно-фиолетовая. На Mac кадр в 420v
        // ещё и показывает строки выравнивания зелёной полосой внизу.
        media.addOptions(["videotoolbox-cvpx-chroma": "BGRA"])
        // Идёт трансляция напрямую на Chromecast — и следующая серия туда же.
        if let castOptions { media.addOptions(castOptions) }
        player.media = media

        for audio in externalAudio {
            player.addPlaybackSlave(audio.url, type: .audio, enforce: false)
        }
        for subtitle in subtitles {
            player.addPlaybackSlave(subtitle.url, type: .subtitle, enforce: false)
        }
        player.play()
        if rate != 1 { player.rate = rate }
    }

    @ObservationIgnored private var lastPreferNative = false

    /// HDR или Dolby Vision в MP4 — системным плеером: VLC стоит, его вид
    /// под системным.
    private func loadNative(
        _ url: URL, externalAudio: [LabeledTrack], subtitles: [LabeledTrack],
        voice: String?, style: SubtitleStyle, at position: TimeInterval?
    ) {
        player.stop()
        pictureInPicture.cancel(closing: false)
        let engine = native ?? NativePlayback()
        if native == nil {
            native = engine
            engine.view.frame = surface.bounds
            engine.view.autoresizingMask = PlatformView.fillsParent
            surface.addSubview(engine.view)
            engine.onState = { [weak self] next in
                guard let self, next != self.status else { return }
                self.status = next
            }
            engine.onTime = { [weak self] now, total in
                guard let self else { return }
                if now != self.time { self.time = now; self.lastProgressAt = Date() }
                if total > 0, total != self.duration { self.duration = total }
            }
            engine.onTracks = { [weak self] audio, currentAudio, subtitles, currentSubtitle in
                guard let self else { return }
                self.audioTracks = audio
                self.currentAudio = currentAudio
                self.subtitleTracks = subtitles
                self.currentSubtitle = currentSubtitle
            }
            engine.onAspect = { [weak self] aspect in self?.videoAspect = aspect }
        }
        isNative = true
        scrubPreview.reset(url: url, usesSystem: true)
        lastLoad = (url, externalAudio, subtitles, voice)
        lastStyle = style
        status = .opening
        time = position ?? 0
        duration = 0
        chapters = []
        audioTracks = []
        subtitleTracks = []
        currentAudio = nil
        currentSubtitle = nil
        voiceMismatch = nil
        lastProgressAt = Date()
        // Окошко, открывшееся само при выходе из приложения, возвращается
        // так же, как у VLC.
        engine.onRestore = pictureInPicture.onRestore
        engine.load(url, at: position, voice: voice, autoPiP: pictureInPicture.startsAutomatically)
        if rate != 1 { engine.setRate(rate) }
        if volume != 100 { engine.setVolume(volume) }
    }

    /// Следующее видео — снова VLC.
    private func leaveNative() {
        guard let native else { return }
        native.stop()
        native.view.removeFromSuperview()
        self.native = nil
        isNative = false
    }

    /// Новый стиль субтитров. Размер VLC меняет на лету — видео идёт
    /// дальше. Подложку он читает только при открытии, поэтому она
    /// применяется перезапуском с той же секунды. Системный плеер (HDR)
    /// субтитры рисует сам — ему перезапуск ничего не даст.
    public func apply(style: SubtitleStyle) {
        guard style != lastStyle else { return }
        if native != nil {
            lastStyle = style
            return
        }
        if style.background == lastStyle.background, resizeSubtitles(to: style.scale) {
            lastStyle = style
            return
        }
        restart(style: style)
    }

    /// Обычный размер текста VLC: высота кадра, делённая на это число.
    private static let defaultRelativeFontSize = 16

    /// Размер субтитров без перезапуска. VLC берёт масштаб видео при
    /// открытии, а относительный размер шрифта можно поменять на ходу:
    /// чтобы получить `scale`, делим поправку на масштаб открытия.
    private func resizeSubtitles(to scale: Int) -> Bool {
        guard scale > 0 else { return false }
        let relative = Double(Self.defaultRelativeFontSize) * Double(openedScale) / Double(scale)
        guard setTextRendererFontSize(max(1, Int(relative.rounded()))) else { return false }
        liveFontSize = true
        return true
    }

    /// Метод есть в VLCKit, но не объявлен в заголовке. Нет его — `false`,
    /// и стиль применяется перезапуском.
    @discardableResult
    private func setTextRendererFontSize(_ size: Int) -> Bool {
        let selector = NSSelectorFromString("setTextRendererFontSize:")
        guard player.responds(to: selector) else { return false }
        player.perform(selector, with: NSNumber(value: size))
        return true
    }

    /// Открывает видео заново с того же места — когда поток оборвался:
    /// движок перезапустил раздачу или соединение с ним прервалось, и VLC
    /// решил, что фильм кончился.
    public func reopen() {
        restart()
    }

    /// Стоит ли картинка, хотя плеер «играет». Вызывается раз в секунду:
    /// пока время не идёт, событий от VLC нет.
    public func checkStall(after seconds: TimeInterval = 2) {
        // Системный плеер сам сообщает, что ждёт данных.
        guard native == nil, status == .playing, player.isPlaying, isStalled(after: seconds) else { return }
        status = .buffering
    }

    private func isStalled(after seconds: TimeInterval = 2) -> Bool {
        duration > 0 && Date().timeIntervalSince(lastProgressAt) > seconds
    }

    /// Открывает то же видео заново с той же секунды и дорожками.
    private func restart(style: SubtitleStyle? = nil) {
        guard let last = lastLoad else { return }
        let style = style ?? lastStyle
        if native != nil {
            loadNative(last.url, externalAudio: last.audio, subtitles: last.subtitles, voice: last.voice, style: style, at: time)
            return
        }
        let position = time
        let audio = currentAudio
        let subtitle = currentSubtitle
        let delays = (subtitleDelay, audioDelay)
        load(last.url, externalAudio: last.audio, subtitles: last.subtitles, voice: last.voice, style: style)
        appliedPreferences = true
        pendingRestore = Restore(position: position, audio: audio, subtitle: subtitle, delays: delays)
    }

    /// Субтитры позже (+) или раньше (−), секунды.
    public var subtitleDelay: TimeInterval = 0 {
        didSet { player.currentVideoSubTitleDelay = Int(subtitleDelay * 1_000_000) }
    }

    /// Звук позже (+) или раньше (−), секунды.
    public var audioDelay: TimeInterval = 0 {
        didSet { player.currentAudioPlaybackDelay = Int(audioDelay * 1_000_000) }
    }

    // MARK: - Трансляция

    /// Телевизоры и приставки в сети, на которые можно отдать видео.
    public private(set) var castTargets: [CastTarget] = []
    public private(set) var castingTo: CastTarget?
    /// iOS запретила доступ к локальной сети — искать бесполезно.
    public private(set) var castPermissionDenied = false
    @ObservationIgnored private var discoverers: [VLCRendererDiscoverer] = []
    @ObservationIgnored private var castHelper: CastDelegate?
    @ObservationIgnored private var bonjour: BonjourCastBrowser?
    @ObservationIgnored private var bonjourTargets: [CastTarget] = []

    /// Начинает искать телевизоры двумя путями сразу.
    ///
    /// Поиск самого VLC шлёт многоадресные запросы в сеть, а iOS пускает их
    /// только приложениям с особым правом Apple — у поставленного со
    /// своего Apple ID его нет, и VLC не находит ничего. Системный Bonjour
    /// такого права не требует: достаточно разрешения на локальную сеть.
    /// Найденный им Chromecast получает видео напрямую по адресу.
    public func startCastDiscovery() {
        guard discoverers.isEmpty, bonjour == nil else { return }
        castPermissionDenied = false
        let helper = CastDelegate { [weak self] in self?.refreshCastTargets() }
        castHelper = helper
        for description in VLCRendererDiscoverer.list() ?? [] {
            guard let discoverer = VLCRendererDiscoverer(name: description.name) else { continue }
            discoverer.delegate = helper
            if discoverer.start() { discoverers.append(discoverer) }
        }
        let browser = BonjourCastBrowser(
            onChange: { [weak self] targets in
                Task { @MainActor in
                    self?.bonjourTargets = targets
                    self?.refreshCastTargets()
                }
            },
            onDenied: { [weak self] in
                Task { @MainActor in self?.castPermissionDenied = true }
            }
        )
        bonjour = browser
        browser.start()
    }

    public func stopCastDiscovery() {
        discoverers.forEach { $0.stop() }
        discoverers = []
        bonjour?.stop()
        bonjour = nil
    }

    public func cast(to target: CastTarget?) {
        let previous = castingTo
        // Через приёмник VLC, если он его видит: так надёжнее всего.
        let item = target.flatMap { target in
            discoverers.flatMap(\.renderers).first { $0.name == (target.rendererName ?? target.name) }
        }
        if let target, let item {
            player.setRendererItem(item)
            castingTo = target
            return
        }
        if previous != nil, castOptions == nil { player.setRendererItem(nil) }

        // Иначе — поток прямо на найденный Bonjour адрес Chromecast.
        if let target, let host = target.host {
            castOptions = [
                "sout": "#chromecast{ip=\(host),port=\(target.port ?? 8009)}",
                "demux-filter": "demux_chromecast",
            ]
            castingTo = target
            restart()
        } else {
            let wasDirect = castOptions != nil
            castOptions = nil
            castingTo = nil
            if wasDirect { restart() }
        }
    }

    fileprivate func refreshCastTargets() {
        castTargets = Self.merge(
            vlc: discoverers.flatMap(\.renderers).map { CastTarget(name: $0.name, type: $0.type) },
            bonjour: bonjourTargets
        )
    }

    /// Один телевизор виден обоими путями и под разными именами: Bonjour
    /// даёт «KD-55XF8577», VLC — «KD-55XF8577 (BRAVIA 4K GB ATV3)». Это одна
    /// строка: с адресом из Bonjour и приёмником VLC, если он есть.
    static func merge(vlc: [CastTarget], bonjour: [CastTarget]) -> [CastTarget] {
        var remaining = vlc
        var merged: [CastTarget] = []
        for var target in bonjour {
            if let index = remaining.firstIndex(where: { $0.name.hasPrefix(target.name) || target.name.hasPrefix($0.name) }) {
                target.rendererName = remaining.remove(at: index).name
            }
            merged.append(target)
        }
        return (merged + remaining).sorted { $0.name < $1.name }
    }

    public func togglePlay() {
        // Видео сейчас в окошке PiP — «play» возвращает его сюда.
        lastProgressAt = Date()
        if let native { return native.isPlaying ? native.pause() : native.play() }
        if pictureInPicture.isActive, !layerMode { return pictureInPicture.restore() }
        if player.isPlaying { player.pause() } else { player.play() }
    }

    public func pause() {
        if let native { return native.pause() }
        if player.isPlaying { player.pause() }
    }

    public func resume() {
        lastProgressAt = Date()
        if let native { return native.play() }
        if !player.isPlaying { player.play() }
    }

    /// Перемотка по времени, а не по доле длины: доля у длинных файлов
    /// округляется, и «+10 секунд» могли не сдвинуть картинку вовсе.
    public func seek(to seconds: TimeInterval) {
        guard duration > 0 else { return }
        let clamped = max(0, min(duration, seconds))
        if let native { native.seek(to: clamped) } else { player.time = VLCTime(int: Int32(clamped * 1000)) }
        time = clamped
        lastProgressAt = Date()
    }

    public func skip(by seconds: TimeInterval) {
        seek(to: max(0, min(duration, time + seconds)))
    }

    /// Громкость фильма, проценты: 100 — как в файле, до 200 — тихие
    /// дорожки можно подтянуть.
    public private(set) var volume: Int = 100
    public private(set) var isMuted = false

    public func setVolume(_ value: Int) {
        let clamped = max(0, min(200, value))
        native?.setVolume(clamped)
        player.audio?.volume = Int32(clamped)
        volume = clamped
        if isMuted, clamped > 0 { setMuted(false) }
    }

    public func setMuted(_ muted: Bool) {
        native?.setMuted(muted)
        player.audio?.isMuted = muted
        isMuted = muted
    }

    public func setRate(_ value: Float) {
        if let native { native.setRate(value) } else { player.rate = value }
        rate = value
    }

    /// Зритель выбрал дорожку сам — автоматический выбор её не перебьёт.
    public func selectAudio(_ track: PlayerTrack) {
        appliedPreferences = true
        switchAudio(to: track)
    }

    private func switchAudio(to track: PlayerTrack) {
        if let native { return native.selectAudio(track.id) }
        guard track.id != player.currentAudioTrackIndex else { return }
        player.currentAudioTrackIndex = track.id
        currentAudio = track.id
        // VLC читает файл на несколько секунд вперёд, и новая дорожка
        // зазвучала бы только с того места, докуда он дочитал, — секунды
        // тишины. Перемотка на ту же секунду заставляет перечитать с
        // текущего кадра: эти данные движок уже держит, и звук новой
        // дорожки приходит почти сразу.
        if duration > 0, player.isPlaying || status == .paused {
            let now = player.time.intValue
            player.time = VLCTime(int: max(0, now - 300))
        }
    }

    public func selectSubtitle(_ track: PlayerTrack?) {
        if let native { return native.selectSubtitle(track?.id) }
        let id = track?.id ?? -1
        player.currentVideoSubTitleIndex = id
        currentSubtitle = track?.id
    }

    // MARK: - Картинка в картинке

    /// Новый плеер в нужном режиме вывода: на свою поверхность или в слой.
    private func rebuildPlayer() {
        player.stop()
        player.delegate = nil
        pictureInPicture.detach()
        let fresh = Self.makePlayer()
        fresh.delegate = self
        layerMode = rendersToLayer
        if layerMode {
            // Слой — внутри поверхности: он переезжает вместе с ней в
            // мини-плеер и обратно.
            surface.addSubview(pictureInPicture.displayView)
            pictureInPicture.displayView.frame = surface.bounds
            pictureInPicture.displayView.autoresizingMask = PlatformView.fillsParent
            pictureInPicture.attach(to: fresh) { [weak self] in self?.duration ?? 0 }
        } else {
            if pictureInPicture.displayView.superview === surface {
                pictureInPicture.displayView.removeFromSuperview()
            }
            fresh.drawable = surface
        }
        player = fresh
    }

    /// PiP возможен: не идёт трансляция и файл уже открыт.
    public var canPictureInPicture: Bool {
        if let native { return native.canPictureInPicture }
        return PictureInPicture.isSupported && castingTo == nil && duration > 0 && lastLoad != nil
    }

    /// Окошко PiP с той же секунды, дорожками и субтитрами. Когда его
    /// закроют, основной плеер продолжит оттуда, где остановилось окошко.
    public func startPictureInPicture(onRestore: @escaping () -> Void) {
        if let native {
            native.onRestore = onRestore
            return native.startPictureInPicture()
        }
        guard canPictureInPicture, let last = lastLoad else { return }
        pictureInPicture.onRestore = onRestore
        if layerMode {
            pictureInPicture.startInline()
            return
        }
        let wasPlaying = player.isPlaying
        pictureInPicture.onRestore = onRestore
        pictureInPicture.onFinish = { [weak self] position, playing in
            guard let self else { return }
            self.seek(to: position)
            if playing { self.resume() }
        }
        pictureInPicture.start(PictureInPicture.Source(
            url: last.url,
            audio: last.audio.map(\.url),
            subtitles: last.subtitles.map(\.url),
            options: lastStyle.vlcOptions,
            position: time,
            duration: duration,
            audioTrack: currentAudio,
            subtitleTrack: currentSubtitle,
            delays: (subtitleDelay, audioDelay),
            rate: rate
        ))
        if wasPlaying { player.pause() }
    }

    public func stop() {
        #if os(macOS)
        displayAwake.set(false)
        #endif
        leaveNative()
        scrubPreview.reset(url: nil)
        pictureInPicture.cancel(closing: true)
        if castingTo != nil { cast(to: nil) }
        stopCastDiscovery()
        player.stop()
        #if os(iOS)
        // Другие приложения — музыка, подкасты — получают звук обратно.
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    /// Сессия воспроизведения фильма.
    ///
    /// Без неё iOS применяет категорию по умолчанию, которая подчиняется
    /// переключателю беззвучного режима: фильм на телефоне в беззвучном
    /// режиме шёл бы без звука. И фоновый звук, объявленный в Info.plist,
    /// без активной сессии воспроизведения не работает.
    private func activateAudioSession() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, policy: .longFormVideo)
        try? session.setActive(true)
        #endif
    }

    // MARK: - Состояние

    private func readChapters() {
        let raw = player.chapterDescriptions(ofTitle: player.currentTitleIndex) as? [[String: Any]] ?? []
        let list: [PlayerChapter] = raw.compactMap { entry in
            guard let offset = (entry[VLCChapterDescriptionTimeOffset] as? NSNumber)?.doubleValue,
                  let length = (entry[VLCChapterDescriptionDuration] as? NSNumber)?.doubleValue else { return nil }
            let name = entry[VLCChapterDescriptionName] as? String ?? ""
            return PlayerChapter(name: name, start: offset / 1000, duration: length / 1000)
        }
        // Список может прийти не с первого тика — пробуем первые секунды.
        if !list.isEmpty || time > 10 { chaptersRead = true }
        if !list.isEmpty { chapters = list }
    }

    /// Каждое присваивание наблюдаемому свойству перерисовывает всех, кто
    /// его читает, — даже тем же значением. Состояние обновляется десятки
    /// раз в секунду, поэтому пишется только то, что изменилось.
    fileprivate func refreshState() {
        let next: Status?
        switch player.state {
        case .opening: next = .opening
        // Буферизацию VLC сообщает и во время обычного показа, на каждом
        // чтении кэша, поэтому верить ей можно, только если время стоит.
        case .buffering, .playing: next = player.isPlaying && !isStalled() ? .playing : .buffering
        case .paused: next = .paused
        case .ended, .stopped: next = .ended
        case .error: next = .failed
        default: next = nil
        }
        if let next, next != status { status = next }
        refreshTracks()
    }

    fileprivate func refreshTime() {
        if videoAspect == nil {
            let size = player.videoSize
            if size.width > 0, size.height > 0 { videoAspect = size.width / size.height }
        }
        let now = TimeInterval(player.time.intValue) / 1000
        if now != time {
            time = now
            lastProgressAt = Date()
        }
        if let length = player.media?.length.intValue, length > 0 {
            let total = TimeInterval(length) / 1000
            if total != duration { duration = total }
        }
        if status == .opening || status == .buffering, player.isPlaying { status = .playing }
        refreshTracks()
        if !chaptersRead, duration > 0, player.isPlaying { readChapters() }
        if let restore = pendingRestore, duration > 0, player.isPlaying {
            pendingRestore = nil
            seek(to: restore.position)
            if let audio = restore.audio, let track = audioTracks.first(where: { $0.id == audio }) { switchAudio(to: track) }
            selectSubtitle(subtitleTracks.first { $0.id == restore.subtitle })
            subtitleDelay = restore.delays.0
            audioDelay = restore.delays.1
        }
    }

    private func refreshTracks() {
        let audio = Self.label(
            Self.tracks(names: player.audioTrackNames, indexes: player.audioTrackIndexes),
            external: externalAudioLabels
        )
        if audio != audioTracks { audioTracks = audio }
        let audioIndex = player.currentAudioTrackIndex
        if audioIndex != currentAudio { currentAudio = audioIndex }

        let subtitles = Self.label(
            Self.tracks(names: player.videoSubTitlesNames, indexes: player.videoSubTitlesIndexes)
                .filter { $0.id >= 0 },
            external: externalSubtitleLabels
        )
        if subtitles != subtitleTracks { subtitleTracks = subtitles }
        let subtitle = player.currentVideoSubTitleIndex
        let selected: Int32? = subtitle >= 0 ? subtitle : nil
        if selected != currentSubtitle { currentSubtitle = selected }

        // Дорожки становятся известны только после начала воспроизведения,
        // поэтому выбор применяется здесь и один раз: дальше решает зритель.
        // Внешние дорожки VLC подключает не сразу: встроенная уже играет,
        // а «Кубик в Кубе» отдельным файлом появится через мгновение.
        // Ждём, пока подключатся все, — но не дольше нескольких секунд.
        if player.isPlaying, playingSince == nil { playingSince = Date() }
        let externalReady = audio.filter { TrackMatcher.isGenericName($0.name) || externalAudioLabels.contains($0.name) }.count
            >= externalAudioLabels.count
        let waitedEnough = playingSince.map { Date().timeIntervalSince($0) > 4 } ?? false
        if !appliedPreferences, !audio.isEmpty, player.isPlaying, externalReady || waitedEnough {
            appliedPreferences = true
            if let match = TrackMatcher.bestAudio(in: audio, voice: preferredVoice),
               match.id != player.currentAudioTrackIndex {
                switchAudio(to: match)
            }
            // Раздача подписана студией, а среди подписанных дорожек её нет:
            // говорим честно, какая играет вместо неё.
            if let wanted = preferredVoice, TrackMatcher.containsStudio(wanted, in: audio) == false {
                let playing = audio.first { $0.id == player.currentAudioTrackIndex }?.name ?? String(localized: "другая")
                voiceMismatch = (wanted, playing)
            }
            // VLC сам включает первые подключённые субтитры — часто на
            // чужом языке. При переводе они выключены, при оригинале — русские.
            selectSubtitle(TrackMatcher.bestSubtitle(in: subtitles, voice: preferredVoice))
            // Сдвиги зритель подбирает под перевод — у следующей серии
            // той же раздачи они те же.
            if subtitleDelay != 0 { player.currentVideoSubTitleDelay = Int(subtitleDelay * 1_000_000) }
            if audioDelay != 0 { player.currentAudioPlaybackDelay = Int(audioDelay * 1_000_000) }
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

extension PlatformView {
    /// Растягиваться вместе с родителем.
    #if os(iOS)
    static var fillsParent: UIView.AutoresizingMask { [.flexibleWidth, .flexibleHeight] }
    #else
    static var fillsParent: NSView.AutoresizingMask { [.width, .height] }
    #endif
}

#if os(iOS)
/// Поверхность видео для SwiftUI.
public struct VideoSurface: UIViewRepresentable {
    let model: VideoPlayerModel

    public init(model: VideoPlayerModel) {
        self.model = model
    }

    public func makeUIView(context: Context) -> UIView {
        SurfaceContainer(surface: model.surface)
    }

    public func updateUIView(_ uiView: UIView, context: Context) {}
}
#else
/// Поверхность видео для SwiftUI.
public struct VideoSurface: NSViewRepresentable {
    let model: VideoPlayerModel

    public init(model: VideoPlayerModel) {
        self.model = model
    }

    public func makeNSView(context: Context) -> NSView {
        SurfaceContainer(surface: model.surface)
    }

    public func updateNSView(_ nsView: NSView, context: Context) {}
}
#endif

/// Держатель поверхности. Поверхность у плеера одна, а показывается она
/// то во весь экран, то в мини-плеере: новый держатель забирает её себе,
/// как только появляется в окне. Старый, уходя, её уже не держит.
private final class SurfaceContainer: PlatformView {
    private let surface: PlatformView

    init(surface: PlatformView) {
        self.surface = surface
        super.init(frame: .zero)
        #if os(iOS)
        backgroundColor = .black
        clipsToBounds = true
        #else
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.masksToBounds = true
        #endif
        adopt()
    }

    required init?(coder: NSCoder) { fatalError() }

    #if os(iOS)
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { adopt() }
    }
    #else
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { adopt() }
    }
    #endif

    private func adopt() {
        guard surface.superview !== self else { return }
        surface.removeFromSuperview()
        surface.frame = bounds
        surface.autoresizingMask = PlatformView.fillsParent
        addSubview(surface)
    }
}

/// Телевизор или приставка в сети.
public struct CastTarget: Sendable, Hashable, Identifiable {
    public let name: String
    public let type: String
    /// Адрес и порт — если телевизор найден через Bonjour.
    public var host: String? = nil
    public var port: Int? = nil
    /// Имя того же телевизора у поиска VLC, если он его тоже видит.
    public var rendererName: String? = nil

    public var id: String { name }
    /// Chromecast или что-то другое — для иконки.
    public var isChromecast: Bool { type.lowercased().contains("chromecast") }
}

private final class CastDelegate: NSObject, VLCRendererDiscovererDelegate, @unchecked Sendable {
    let onChange: @MainActor @Sendable () -> Void

    init(onChange: @escaping @MainActor @Sendable () -> Void) {
        self.onChange = onChange
    }

    func rendererDiscovererItemAdded(_ rendererDiscoverer: VLCRendererDiscoverer, item: VLCRendererItem) {
        let onChange = onChange
        Task { @MainActor in onChange() }
    }

    func rendererDiscovererItemDeleted(_ rendererDiscoverer: VLCRendererDiscoverer, item: VLCRendererItem) {
        let onChange = onChange
        Task { @MainActor in onChange() }
    }
}

/// Поиск Chromecast через системный Bonjour и выяснение его адреса.
final class BonjourCastBrowser: @unchecked Sendable {
    private let onChange: @Sendable ([CastTarget]) -> Void
    private let onDenied: @Sendable () -> Void
    private let queue = DispatchQueue(label: "app.grain.cast")
    private var browser: NWBrowser?
    private var resolved: [String: CastTarget] = [:]
    private var pending: [String: NWConnection] = [:]

    init(onChange: @escaping @Sendable ([CastTarget]) -> Void, onDenied: @escaping @Sendable () -> Void) {
        self.onChange = onChange
        self.onDenied = onDenied
    }

    func start() {
        let browser = NWBrowser(
            for: .bonjourWithTXTRecord(type: "_googlecast._tcp", domain: nil),
            using: NWParameters()
        )
        browser.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed(let error), .waiting(let error):
                if case .dns(let code) = error, code == -65570 { self?.onDenied() }
            default: break
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            self?.update(results)
        }
        self.browser = browser
        browser.start(queue: queue)
    }

    func stop() {
        browser?.cancel()
        browser = nil
        pending.values.forEach { $0.cancel() }
        pending = [:]
    }

    private func update(_ results: Set<NWBrowser.Result>) {
        for result in results {
            guard case .service(let service, _, _, _) = result.endpoint else { continue }
            guard resolved[service] == nil, pending[service] == nil else { continue }
            // У Chromecast человеческое имя — в поле fn записи TXT.
            var name = service
            if case .bonjour(let record) = result.metadata, let friendly = record["fn"] {
                name = friendly
            }
            resolve(result.endpoint, service: service, name: name)
        }
    }

    /// Адрес выясняется пробным соединением: Bonjour даёт только имя
    /// службы, а VLC нужен IPv4-адрес.
    private func resolve(_ endpoint: NWEndpoint, service: String, name: String) {
        let parameters = NWParameters.tcp
        if let ip = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ip.version = .v4
        }
        let connection = NWConnection(to: endpoint, using: parameters)
        pending[service] = connection
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection else { return }
            switch state {
            case .ready:
                if case .hostPort(let host, let port) = connection.currentPath?.remoteEndpoint {
                    let address = "\(host)".components(separatedBy: "%").first ?? "\(host)"
                    self.resolved[service] = CastTarget(
                        name: name, type: "chromecast", host: address, port: Int(port.rawValue)
                    )
                    self.onChange(Array(self.resolved.values))
                }
                connection.cancel()
                self.pending[service] = nil
            case .failed, .cancelled:
                self.pending[service] = nil
            default: break
            }
        }
        connection.start(queue: queue)
    }
}

/// Внешний вид субтитров.
public struct SubtitleStyle: Codable, Sendable, Hashable {
    /// Масштаб текста, проценты: 100 — как задумал VLC.
    public var scale: Int
    /// Подложка под текстом — читаемость на светлых кадрах.
    public var background: Bool

    public init(scale: Int = 100, background: Bool = false) {
        self.scale = scale
        self.background = background
    }

    var vlcOptions: [String: Any] {
        var options: [String: Any] = ["sub-text-scale": scale]
        if background {
            options["freetype-background-opacity"] = 160
            options["freetype-background-color"] = 0
        }
        return options
    }
}
/// Глава внутри видеофайла.
public struct PlayerChapter: Sendable, Hashable {
    public let name: String
    public let start: TimeInterval
    public let duration: TimeInterval

    public init(name: String, start: TimeInterval, duration: TimeInterval) {
        self.name = name
        self.start = start
        self.duration = duration
    }
}

#endif
