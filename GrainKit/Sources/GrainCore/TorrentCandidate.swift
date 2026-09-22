import Foundation

/// Раздача, пригодная к показу и запуску.
///
/// Объединяет то, что сказал индексатор, с тем, что удалось вытащить из
/// заголовка. Разделение важно: поля индексатора местами недостоверны
/// (`quality` равно 480 у 42% раздач и означает «не распознано»), поэтому
/// интерфейс и ранжирование смотрят в `parsed`, а не в исходные значения.
/// Кодируется, чтобы «Продолжить просмотр» открывал ту же самую раздачу,
/// а не искал заново: другой рип того же фильма может отличаться монтажом,
/// и сохранённая позиция на нём промахнётся.
public struct TorrentCandidate: Sendable, Hashable, Identifiable, Codable {
    public let infoHash: InfoHash
    public var id: String { infoHash.value }

    public var title: String
    public var tracker: Tracker
    public var magnet: String
    public var sizeBytes: Int64
    public var seeders: Int
    public var leechers: Int
    public var publishedAt: Date?
    public var pageURL: URL?

    public var parsed: ParsedRelease

    /// Те же байты, найденные на других трекерах. Заполняется при слиянии
    /// дублей: показывать пять одинаковых строк в выдаче незачем, но знать,
    /// что раздача есть в нескольких местах, полезно.
    public var mirrors: [Tracker]

    public init(
        infoHash: InfoHash,
        title: String,
        tracker: Tracker,
        magnet: String,
        sizeBytes: Int64,
        seeders: Int,
        leechers: Int,
        publishedAt: Date? = nil,
        pageURL: URL? = nil,
        parsed: ParsedRelease,
        mirrors: [Tracker] = []
    ) {
        self.infoHash = infoHash
        self.title = title
        self.tracker = tracker
        self.magnet = magnet
        self.sizeBytes = sizeBytes
        self.seeders = seeders
        self.leechers = leechers
        self.publishedAt = publishedAt
        self.pageURL = pageURL
        self.parsed = parsed
        self.mirrors = mirrors
    }

    public var sizeLabel: String {
        let gb = Double(sizeBytes) / 1_000_000_000
        if gb >= 10 { return String(format: "%.0f ГБ", gb) }
        if gb >= 1 { return String(format: "%.1f ГБ", gb) }
        return String(format: "%.0f МБ", Double(sizeBytes) / 1_000_000)
    }

    /// Живость раздачи.
    ///
    /// Нулевые сиды у индексатора означают «нет данных», а не «мёртвая»:
    /// в живой выдаче их 29%, и среди них есть вполне рабочие раздачи.
    /// Отличить одно от другого по выдаче нельзя, поэтому такие случаи
    /// попадают в `.unknown` и проверяются уже движком на экране
    /// подготовки, где виден настоящий счётчик пиров.
    public var health: Health {
        switch (seeders, leechers) {
        case (0, 0): .unknown
        case (0, _): .weak
        case (1..<10, _): .weak
        case (10..<50, _): .ok
        default: .strong
        }
    }

    public enum Health: Sendable, Hashable {
        case unknown, weak, ok, strong
    }
}
