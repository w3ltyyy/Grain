import Foundation

/// Открытые трекеры, которые дописываются к магниту.
///
/// Индексатор отдаёт магниты как есть, и у двух раздач из пяти в них нет
/// ни одного трекера: только хеш. Тогда пиров ищет один DHT, а он через
/// сотовый NAT или VPN без UDP может не найти никого. Список движка
/// (`RetrackersMode`) спасает не всегда: он качается из сети при старте.
/// Поэтому свой короткий список — с HTTP-трекерами, которым хватает TCP.
public enum PublicTrackers {

    public static let all: [String] = [
        // Трекер Rutracker отдаёт пиров по хешу без регистрации.
        "http://tracker.example/ann?magnet",
        "http://tracker.example/ann?magnet",
        "http://tracker.example/ann?magnet",
        "http://tracker.example/ann?magnet",
        "http://retracker.local/announce",
        "udp://tracker.opentrackr.org:1337/announce",
        "http://tracker.opentrackr.org:1337/announce",
        "udp://open.stealth.si:80/announce",
        "udp://tracker.torrent.eu.org:451/announce",
        "udp://exodus.desync.com:6969/announce",
        "udp://open.demonii.com:1337/announce",
        "udp://explodie.org:6969/announce",
        "http://tracker.bt4g.com:2095/announce",
    ]

    /// Дописывает недостающие трекеры к магниту. Ссылки на `.torrent`
    /// и уже упомянутые трекеры не трогает.
    public static func enrich(_ link: String) -> String {
        guard link.lowercased().hasPrefix("magnet:?") else { return link }
        let present = Set(
            link.components(separatedBy: "&")
                .compactMap { part -> String? in
                    let pieces = part.split(separator: "=", maxSplits: 1)
                    guard pieces.count == 2, pieces[0] == "tr" || pieces[0].hasSuffix("?tr") else { return nil }
                    return String(pieces[1]).removingPercentEncoding?.lowercased()
                }
        )
        let allowed = CharacterSet(charactersIn:
            "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        let additions = all
            .filter { !present.contains($0.lowercased()) }
            .compactMap { $0.addingPercentEncoding(withAllowedCharacters: allowed) }
            .map { "&tr=" + $0 }
        return link + additions.joined()
    }
}
