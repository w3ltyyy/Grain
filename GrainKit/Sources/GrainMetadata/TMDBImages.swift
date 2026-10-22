import Foundation

/// Адреса картинок каталога.
///
/// Хост настраивается: `image.tmdb.org` в России бывает недоступен, и сам
/// TorrServer для этого случая держит зеркало `imagetmdb.com`.
public struct TMDBImages: Sendable, Hashable {
    public static let primary = URL(string: "https://image.tmdb.org/t/p/")!
    public static let russianMirror = URL(string: "https://imagetmdb.com/t/p/")!

    public enum Size: String, Sendable {
        case posterSmall = "w154"
        case poster = "w342"
        /// И логотип-надпись в афише — ширина та же.
        case posterLarge = "w500"
        case backdrop = "w780"
        case backdropLarge = "w1280"
        case profile = "w185"
        case still = "w300"
    }

    public let base: URL

    public init(base: URL = TMDBImages.primary) {
        self.base = base
    }

    public func url(_ path: String?, _ size: Size) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        return base.appendingPathComponent(size.rawValue)
            .appendingPathComponent(path.hasPrefix("/") ? String(path.dropFirst()) : path)
    }
}
