import Foundation
import GrainCore

/// Состояние раздачи в движке.
///
/// Числовые значения сняты с живого движка: 0 сразу после добавления,
/// 1 пока тянутся метаданные, 3 когда раздача готова к чтению.
public enum TorrentStatus: Int, Sendable, Codable {
    case added = 0
    case gettingInfo = 1
    case preload = 2
    case working = 3
    case closed = 4

    /// Можно ли уже строить список файлов и запускать чтение.
    public var isReady: Bool { self == .working || self == .preload }

    public var label: String {
        switch self {
        case .added: String(localized: "Добавлено")
        case .gettingInfo: String(localized: "Получаем сведения о раздаче")
        case .preload: String(localized: "Набираем буфер")
        case .working: String(localized: "Готово")
        case .closed: String(localized: "Закрыто")
        }
    }
}

/// Имя оставлено ради читаемости кода движка: сам тип живёт в ядре,
/// потому что раскладка файлов по сериям — доменная задача, а не забота
/// транспорта, и модулю разбора нужен тот же тип.
public typealias EngineFile = TorrentFile

/// Раздача глазами движка.
///
/// Ключи в `snake_case` — так их отдаёт движок; у состояния кэша, наоборот,
/// `PascalCase`, поэтому у них разные стратегии декодирования.
public struct EngineTorrent: Sendable, Hashable, Codable, Identifiable {
    public let hash: String
    public let name: String
    public let title: String
    public let poster: String
    public let timestamp: Int
    public let statusCode: Int
    public let statusText: String
    public let totalSize: Int64?
    public let files: [EngineFile]

    /// Статистика загрузки. Все поля у движка `omitempty`: пока значение
    /// нулевое, его в ответе нет, поэтому отсутствие означает ноль.
    public let downloadSpeed: Double
    public let activePeers: Int
    public let totalPeers: Int
    public let connectedSeeders: Int
    /// Сколько набрано из буфера предзагрузки — основа экрана подготовки.
    /// Поле `Filled` в состоянии кэша для этого не годится: на живом
    /// прогоне оно осталось нулевым даже после отданных данных.
    public let preloadedBytes: Int64
    public let preloadSize: Int64
    public let loadedSize: Int64

    /// Доля набранного буфера предзагрузки, 0...1.
    public var preloadProgress: Double {
        guard preloadSize > 0 else { return 0 }
        return min(1, Double(preloadedBytes) / Double(preloadSize))
    }

    public var id: String { hash }
    public var status: TorrentStatus { TorrentStatus(rawValue: statusCode) ?? .added }

    /// Файлы, которые имеет смысл предлагать к просмотру.
    public var playableFiles: [EngineFile] {
        files.filter { $0.isPlayableVideo && !$0.looksLikeSample }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    public var subtitleFiles: [EngineFile] {
        files.filter(\.isSubtitle)
    }

    private enum CodingKeys: String, CodingKey {
        case hash, name, title, poster, timestamp
        case statusCode = "stat"
        case statusText = "stat_string"
        case totalSize = "torrent_size"
        case files = "file_stats"
        case downloadSpeed = "download_speed"
        case activePeers = "active_peers"
        case totalPeers = "total_peers"
        case connectedSeeders = "connected_seeders"
        case preloadedBytes = "preloaded_bytes"
        case preloadSize = "preload_size"
        case loadedSize = "loaded_size"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hash = try c.decode(String.self, forKey: .hash).uppercased()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        poster = try c.decodeIfPresent(String.self, forKey: .poster) ?? ""
        timestamp = try c.decodeIfPresent(Int.self, forKey: .timestamp) ?? 0
        statusCode = try c.decodeIfPresent(Int.self, forKey: .statusCode) ?? 0
        statusText = try c.decodeIfPresent(String.self, forKey: .statusText) ?? ""
        totalSize = try c.decodeIfPresent(Int64.self, forKey: .totalSize)
        // Пока метаданные не получены, списка файлов в ответе нет вовсе.
        files = try c.decodeIfPresent([EngineFile].self, forKey: .files) ?? []
        downloadSpeed = try c.decodeIfPresent(Double.self, forKey: .downloadSpeed) ?? 0
        activePeers = try c.decodeIfPresent(Int.self, forKey: .activePeers) ?? 0
        totalPeers = try c.decodeIfPresent(Int.self, forKey: .totalPeers) ?? 0
        connectedSeeders = try c.decodeIfPresent(Int.self, forKey: .connectedSeeders) ?? 0
        preloadedBytes = try c.decodeIfPresent(Int64.self, forKey: .preloadedBytes) ?? 0
        preloadSize = try c.decodeIfPresent(Int64.self, forKey: .preloadSize) ?? 0
        loadedSize = try c.decodeIfPresent(Int64.self, forKey: .loadedSize) ?? 0
    }
}

/// Состояние кэша — основа экрана подготовки.
public struct CacheState: Sendable, Hashable, Codable {
    public let hash: String
    /// Вместимость кэша в байтах.
    public let capacity: Int64
    /// Сколько уже набрано.
    public let filled: Int64
    public let pieceLength: Int64
    public let pieceCount: Int
    public let torrent: EngineTorrent?

    private enum CodingKeys: String, CodingKey {
        case hash = "Hash"
        case capacity = "Capacity"
        case filled = "Filled"
        case pieceLength = "PiecesLength"
        case pieceCount = "PiecesCount"
        case torrent = "Torrent"
    }

    /// Доля набранного буфера, 0...1.
    public var fillRatio: Double {
        guard capacity > 0 else { return 0 }
        return min(1, Double(filled) / Double(capacity))
    }
}
