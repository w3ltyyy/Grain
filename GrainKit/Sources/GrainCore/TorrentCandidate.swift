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
        let digits = gb >= 1 && gb < 10 ? 1 : 0
        let value = (gb >= 1 ? gb : Double(sizeBytes) / 1_000_000)
            .formatted(.number.precision(.fractionLength(digits)).grouping(.never))
        return gb >= 1 ? String(localized: "\(value) ГБ") : String(localized: "\(value) МБ")
    }

    /// Живость раздачи.
    ///
    /// Нулевые сиды у индексатора означают «нет данных», а не «мёртвая»:
    /// в живой выдаче их 29%, и среди них есть вполне рабочие раздачи.
    /// Отличить одно от другого по выдаче нельзя, поэтому такие случаи
    /// попадают в `.unknown` и проверяются уже движком на экране
    /// подготовки, где виден настоящий счётчик пиров.
    public var health: Health {
        guard seeders > 0 || leechers > 0 else { return .unknown }
        guard seeders > 0 else { return .weak }
        switch effectivePeers {
        case ..<10: return .weak
        case 10..<50: return .ok
        default: return .strong
        }
    }

    /// Сколько пиров реально отдают данные. Качающие тоже раздают уже
    /// скачанные куски, но не всё: считаем их за треть сида. Раздача с
    /// восемью сидами и одиннадцатью качающими — живой рой, а не «мало
    /// сидов»: так её и показываем.
    public var effectivePeers: Double {
        guard seeders > 0 else { return 0 }
        return Double(seeders) + Double(leechers) / 3
    }

    public enum Health: Sendable, Hashable {
        case unknown, weak, ok, strong
    }
}

extension TorrentCandidate {
    /// Сколько придётся качать, чтобы посмотреть одну серию или фильм.
    ///
    /// Из сезонного пака качается только нужная серия, поэтому его размер
    /// делится на число серий. Раньше пак третьего сезона на 24 ГБ
    /// (по 1,8 ГБ на серию) получал штраф «не помещается», и наверх
    /// выходили мёртвые раздачи худшего качества.
    public var watchedBytes: Int64 {
        let r = parsed
        guard r.isSeries else { return sizeBytes }
        let episodes: Int
        if let range = r.episodes, range.count > 1 {
            episodes = range.count
        } else if r.episodes == nil {
            // Серии не подписаны — считаем по сезонам, в среднем по десять.
            episodes = max(1, r.seasons.count) * 10
        } else {
            episodes = 1
        }
        return sizeBytes / Int64(episodes)
    }
}
