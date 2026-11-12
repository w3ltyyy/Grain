import Foundation

/// Адреса картинок каталога.
///
/// Хост — тот же путь, по которому сейчас отвечает каталог (``CatalogRoute``):
/// если TMDB открылся только через прокси, картинки идут через него же.
public struct TMDBImages: Sendable, Hashable {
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

    public init(base: URL = CatalogMirror.direct.images) {
        self.base = base
    }

    public func url(_ path: String?, _ size: Size) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        return base.appendingPathComponent(size.rawValue)
            .appendingPathComponent(path.hasPrefix("/") ? String(path.dropFirst()) : path)
    }
}
