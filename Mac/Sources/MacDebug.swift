#if DEBUG
import AppKit
import SwiftUI
import MediaPlayer
import GrainCore

/// Только отладка: проверка окна без рук. Приложение слушает
/// распределённое уведомление `app.grain.debug` и выполняет команды:
/// `snapshot:/путь.png` — снимок своего окна (без разрешения на запись
/// экрана), `tab:search` — раздел, `url:grain://…` — ссылка, `key:space` —
/// клавиша плееру.
@MainActor
enum MacDebug {
    private static var observer: NSObjectProtocol?

    static func install(model: AppModel) {
        guard observer == nil else { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("app.grain.debug"), object: nil, queue: .main
        ) { note in
            guard let command = note.object as? String else { return }
            MainActor.assumeIsolated { run(command, model: model) }
        }
    }

    private static func run(_ command: String, model: AppModel) {
        let parts = command.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        switch parts[0] {
        case "snapshot": snapshot(to: parts[1])
        case "render": renderCatalog(parts[1], model: model)
        case "fullscreen": mainWindow?.toggleFullScreen(nil)
        case "click": click(parts[1])
        case "hover": NotificationCenter.default.post(name: .debugHover, object: Double(parts[1]) ?? 0)
        case "esc":
            guard let main = mainWindow else { return }
            let target = main.attachedSheet ?? main
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                if let event = NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: target.windowNumber, context: nil, characters: "\u{1b}",
                    charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
                ) { target.sendEvent(event) }
            }
        case "frame":
            if let window = mainWindow {
                let info = "\(window.frame) full=\(window.styleMask.contains(.fullScreen)) content=\(window.contentLayoutRect)"
                try? info.write(toFile: "/tmp/grain-frame.txt", atomically: true, encoding: .utf8)
            }
        case "person": if let id = Int(parts[1]) { model.open(.person(id)) }
        case "search": NotificationCenter.default.post(name: .debugSearch, object: parts[1])
        case "y": NotificationCenter.default.post(name: .debugScroll, object: Double(parts[1]) ?? 0)
        case "scroll": NotificationCenter.default.post(name: CatalogScreen.scrollNote, object: parts[1])
        case "theme": UserDefaults.standard.set(parts[1], forKey: "appearance")
        case "tab": model.selectedTab = parts[1]
        case "openSettings":
            model.selectedTab = "profile"
            model.profilePath = [.settings]
        case "settings": NotificationCenter.default.post(name: .debugSettingsTile, object: parts[1] == "none" ? nil : parts[1])
        case "url": if let url = URL(string: parts[1]) { _ = model.handle(url) }
        case "file": model.open(external: URL(fileURLWithPath: parts[1]))
        case "magnet": if let url = URL(string: parts[1]) { model.openedMagnet = TorrentCandidate.fromMagnet(url) }
        case "player":
            switch parts[1] {
            case "mini": model.player.minimize()
            case "full": model.player.expand()
            case "close": model.player.close()
            case "toggle": model.player.video.togglePlay()
            default: break
            }
        // `scrub:/путь.png|120` — кадр перемотки на этой секунде и за сколько он снят.
        case "scrub":
            let bits = parts[1].split(separator: "|").map(String.init)
            guard bits.count == 2, let time = Double(bits[1]) else { return }
            let video = model.player.video
            Task {
                let started = Date()
                video.scrubPreview.hide()
                video.scrubPreview.show(at: time, duration: video.duration)
                let before = video.scrubPreview.image
                while video.scrubPreview.image == nil || video.scrubPreview.image === before, Date().timeIntervalSince(started) < 15 {
                    try? await Task.sleep(for: .milliseconds(10))
                }
                let spent = Date().timeIntervalSince(started)
                if let image = video.scrubPreview.image {
                    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: bits[0]))
                }
                try? "\(spent) \(String(describing: video.scrubPreview.image))".write(toFile: bits[0] + ".txt", atomically: true, encoding: .utf8)
            }
        // `child:6` — детский зритель с PIN 1234; `child:off` — убрать.
        case "child":
            if let limit = Int(parts[1]) {
                model.guardian.set("1234")
                let old = model.profiles.first { $0.name == "Проверка" }
                let profile = old ?? model.addProfile(named: "Проверка", look: .generated(from: "kid"), ageLimit: limit)
                model.updateProfile(profile.id, name: "Проверка", look: profile.look, ageLimit: limit)
                model.switchProfile(to: profile.id)
            } else {
                model.switchProfile(to: ViewerProfile.main)
                if let old = model.profiles.first(where: { $0.name == "Проверка" }) { model.deleteProfile(old.id) }
            }
        case "picker": model.sync.asksWhoIsWatching = parts[1] == "1"
        // `nowplaying:/путь` — что Grain сообщил системе о фильме.
        case "nowplaying":
            let center = MPNowPlayingInfoCenter.default()
            let text = "state=\(center.playbackState.rawValue) \(center.nowPlayingInfo ?? [:])"
            try? text.write(toFile: parts[1], atomically: true, encoding: .utf8)
        case "quit": NSApp.terminate(nil)
        // `subscale:150` — размер субтитров, как ползунок в листе субтитров.
        case "subscale":
            guard let scale = Int(parts[1]) else { return }
            var style = model.subtitleStyle
            style.scale = scale
            model.subtitleStyle = style
            model.player.video.apply(style: style)
        // `tracks:/путь.txt` — дорожки субтитров, выбранная и время.
        case "tracks":
            let video = model.player.video
            let text = "time=\(video.time) current=\(String(describing: video.currentSubtitle)) tracks=\(video.subtitleTracks)"
            try? text.write(toFile: parts[1], atomically: true, encoding: .utf8)
        // `subtitle:0` — включить дорожку субтитров по номеру в списке.
        case "subtitle":
            let tracks = model.player.video.subtitleTracks
            guard let index = Int(parts[1]), tracks.indices.contains(index) else { return }
            model.player.video.selectSubtitle(tracks[index])
        // `playurl:http://…|hdr` — сыграть адрес; с `|hdr` — как HDR-раздачу.
        case "playurl":
            let bits = parts[1].split(separator: "|").map(String.init)
            guard let url = URL(string: bits[0]) else { return }
            var request = PlaybackRequest(url: url, title: "Проверка плеера")
            request.prefersNative = bits.contains("hdr")
            model.player.play(request)
        case "resize":
            let size = parts[1].split(separator: "x").compactMap { Double($0) }
            if size.count == 2, let window = mainWindow {
                var frame = window.frame
                frame.size = NSSize(width: size[0], height: size[1])
                window.setFrame(frame, display: true, animate: false)
            }
        default: break
        }
    }

    /// `render:dark:/путь.png` — каталог GrainUI целиком одной картинкой,
    /// с живыми постерами. Окно столько не вмещает.
    private static func renderCatalog(_ argument: String, model: AppModel) {
        let parts = argument.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        let scheme: ColorScheme = parts[0] == "light" ? .light : .dark
        let width = 1240.0
        Task { @MainActor in
            let items = (try? await model.catalog.trending()) ?? []
            let samples = CatalogScreen.samples(items, images: model.images)
            await RemoteImage.prefetch(samples.flatMap { [$0.poster, $0.backdrop] }.compactMap { $0 })
            let view = GrainUICatalog(samples: samples, scrolls: false)
                .frame(width: width)
                .environment(\.colorScheme, scheme)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            guard let image = renderer.cgImage else { return }
            let rep = NSBitmapImageRep(cgImage: image)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: parts[1]))
        }
    }

    /// `click:x,y` — щелчок в точке окна (от левого верхнего угла).
    /// Событие отдаётся окну напрямую — так проверяется та же раздача
    /// щелчков по видам, что и у настоящей мыши.
    private static func click(_ argument: String) {
        let numbers = argument.split(separator: ",").compactMap { Double($0) }
        // Открыт лист — щелчок в него, координаты от его верхнего левого угла.
        guard numbers.count == 2, let main = mainWindow else { return }
        let window = main.attachedSheet ?? main
        let point = NSPoint(x: numbers[0], y: window.frame.height - numbers[1])
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ) else { continue }
            window.sendEvent(event)
        }
        let hit = window.contentView?.superview?.hitTest(point)
        try? "hit: \(hit.map { String(describing: type(of: $0)) } ?? "nil")".write(toFile: "/tmp/grain-hit.txt", atomically: true, encoding: .utf8)
    }

    private static var mainWindow: NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.contentView != nil && !($0 is NSPanel) }
    }

    /// Снимок окна у WindowServer — как его видит человек, со всеми
    /// слоями. Своё окно снимать можно без разрешения на запись экрана.
    /// Функция в новых SDK скрыта, поэтому берётся по имени.
    private static func snapshot(to path: String) {
        guard let main = mainWindow else { return }
        // Открытый лист — отдельное окно поверх главного: снимаем его.
        let window = main.attachedSheet ?? main
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let handle = dlopen(nil, RTLD_NOW),
              let symbol = dlsym(handle, "CGWindowListCreateImage") else { return }
        let capture = unsafeBitCast(symbol, to: Capture.self)
        // .null, .optionIncludingWindow, .boundsIgnoreFraming | .bestResolution
        guard let image = capture(.null, 1 << 3, UInt32(window.windowNumber), (1 << 0) | (1 << 3))?
            .takeRetainedValue() else { return }
        let rep = NSBitmapImageRep(cgImage: image)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
#endif
