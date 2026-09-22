import Foundation
import GrainCore
import GrainRelease

extension TorrentCandidate {
    /// Раздача из магнит-ссылки, открытой извне — из браузера или
    /// мессенджера. Нужна, когда индексатор раздачу не нашёл, а
    /// пользователь нашёл её сам.
    ///
    /// Размера и сидов в магните нет, поэтому они нулевые; настоящие
    /// цифры появятся на экране подготовки, когда движок подключится.
    static func fromMagnet(_ url: URL) -> TorrentCandidate? {
        guard url.scheme?.lowercased() == "magnet",
              let hash = InfoHash.fromMagnet(url.absoluteString) else { return nil }

        let name = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first { $0.name == "dn" }?
            .value ?? hash.value

        return TorrentCandidate(
            infoHash: hash,
            title: name,
            tracker: Tracker("magnet"),
            magnet: url.absoluteString,
            sizeBytes: 0,
            seeders: 0,
            leechers: 0,
            parsed: ReleaseParser().parse(title: name, tracker: "magnet")
        )
    }
}
