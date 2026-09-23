import SwiftUI
import AVKit

/// Передача на Apple TV и телевизоры с AirPlay (Samsung, LG, Sony…).
///
/// AirPlay принимает только то, что умеет системный плеер: MP4, MOV, M4V
/// с H.264 или HEVC. Для них видео переключается с VLC на системный плеер,
/// а телевизор забирает поток прямо с телефона — по адресу телефона в
/// Wi‑Fi, а не по `127.0.0.1`, который для телевизора ничего не значит:
/// встроенный движок слушает всю локальную сеть.
///
/// MKV и AVI через AirPlay не пройдут: перепаковывать их на лету нечем.
enum AirPlay {
    static let supportedExtensions: Set<String> = ["mp4", "m4v", "mov"]

    static func isSupported(_ url: URL) -> Bool {
        supportedExtensions.contains(url.pathExtension.lowercased())
    }

    /// Адрес, по которому телевизор достанет поток. Локальный файл —
    /// как есть: его системный плеер отдаёт сам.
    static func reachableURL(for url: URL) -> URL? {
        guard !url.isFileURL else { return url }
        guard url.host == "127.0.0.1" || url.host == "localhost" else { return url }
        guard let address = wifiAddress(),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        components.host = address
        return components.url
    }

    /// IPv4-адрес телефона в Wi‑Fi.
    static func wifiAddress() -> String? {
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return nil }
        defer { freeifaddrs(pointer) }
        for interface in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = interface.pointee
            guard entry.ifa_addr.pointee.sa_family == UInt8(AF_INET),
                  String(cString: entry.ifa_name) == "en0" else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(entry.ifa_addr, socklen_t(entry.ifa_addr.pointee.sa_len),
                           &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                return String(cString: host)
            }
        }
        return nil
    }
}

/// Системный плеер на время AirPlay: у него свой значок AirPlay, и
/// телевизор показывает «Воспроизводится на…».
struct AirPlayPlayerView: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.allowsPictureInPicturePlayback = true
        controller.updatesNowPlayingInfoCenter = true
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        controller.player = player
    }
}

/// Кнопка выбора устройства AirPlay.
struct AirPlayRoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = true
        picker.tintColor = .white
        picker.activeTintColor = UIColor(Palette.accent)
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
