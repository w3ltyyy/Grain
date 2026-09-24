import Foundation

/// Настройки встроенного движка.
///
/// Имена ключей и умолчания сверены с живой конфигурацией, которую движок
/// печатает при старте. Умолчания рассчитаны на десктоп и на телефоне
/// ведут себя плохо: кэш держится в памяти (`UseDisk` выключен), отдача
/// включена, а Bonjour и LPD шумят в локальной сети — на iOS это ещё и
/// повод для системного запроса доступа к ней.
public struct EngineSettings: Sendable, Hashable, Codable {

    /// Верхняя граница кэша в памяти, байты.
    public var cacheSize: Int
    /// Держать ли куски на диске. Без этого весь фильм окажется в RAM.
    public var useDisk: Bool
    /// Куда складывать куски.
    public var torrentsSavePath: String
    /// Чистить кэш при выгрузке торрента.
    public var removeCacheOnDrop: Bool
    /// Насколько агрессивно читать вперёд, проценты.
    public var readerReadAHead: Int
    /// Размер преднабора перед стартом воспроизведения, проценты кэша.
    /// Умолчание движка — 50, то есть 64 МБ на телефоне: ждать столько
    /// перед первым кадром незачем, дальше VLC держит свой запас. 12 % —
    /// около 15 МБ, секунд пятнадцать Full HD.
    public var preloadCache: Int
    /// Отдавать данные читателю сразу, не дожидаясь проверки хеша куска.
    /// Первый кадр появляется заметно раньше. У движка это умолчание, но
    /// старые версии приложения его обнулили, и оно сохранилось в базе.
    public var responsiveMode: Bool

    /// Отдача. Выключена: на телефоне это расход батареи и трафика,
    /// и разница между потреблением и распространением.
    public var disableUpload: Bool
    /// Потолок числа соединений. Каждое будит радиомодуль.
    public var connectionsLimit: Int
    /// UPnP на сотовой сети бесполезен и только добавляет задержки.
    public var disableUPNP: Bool
    /// DHT и PEX нужны, чтобы вообще найти пиров.
    public var disableDHT: Bool
    public var disablePEX: Bool
    /// Добавлять ли к раздаче трекеры из списка движка: 1 — добавлять.
    /// Без этого магнит без `tr=` живёт одним DHT и может не найти никого.
    public var retrackersMode: Int
    /// IPv6 выключен в движке по умолчанию, а у сотовых операторов за ним
    /// часто прямые адреса вместо общего NAT — больше пиров достижимо.
    public var enableIPv6: Bool
    /// Через сколько секунд выгружать неиспользуемый торрент.
    public var torrentDisconnectTimeout: Int
    /// Ограничение скорости загрузки, байт/с. 0 — без ограничения.
    public var downloadRateLimit: Int

    /// Объявление себя в локальной сети. На iOS выключено: приложению
    /// это не нужно, а включённое — лишний повод для системного запроса
    /// доступа к локальной сети и лишний трафик в эфире.
    public var enableBonjour: Bool
    /// Local Peer Discovery — многоадресная рассылка в локальной сети.
    public var enableLPD: Bool
    public var enableDLNA: Bool

    public init(
        cacheSize: Int,
        useDisk: Bool,
        torrentsSavePath: String,
        removeCacheOnDrop: Bool = true,
        readerReadAHead: Int = 95,
        preloadCache: Int = 12,
        responsiveMode: Bool = true,
        disableUpload: Bool = true,
        connectionsLimit: Int,
        disableUPNP: Bool = true,
        disableDHT: Bool = false,
        disablePEX: Bool = false,
        retrackersMode: Int = 1,
        enableIPv6: Bool = true,
        torrentDisconnectTimeout: Int = 30,
        downloadRateLimit: Int = 0,
        enableBonjour: Bool = false,
        enableLPD: Bool = false,
        enableDLNA: Bool = false
    ) {
        self.cacheSize = cacheSize
        self.useDisk = useDisk
        self.torrentsSavePath = torrentsSavePath
        self.removeCacheOnDrop = removeCacheOnDrop
        self.readerReadAHead = readerReadAHead
        self.preloadCache = preloadCache
        self.responsiveMode = responsiveMode
        self.disableUpload = disableUpload
        self.connectionsLimit = connectionsLimit
        self.disableUPNP = disableUPNP
        self.disableDHT = disableDHT
        self.disablePEX = disablePEX
        self.retrackersMode = retrackersMode
        self.enableIPv6 = enableIPv6
        self.torrentDisconnectTimeout = torrentDisconnectTimeout
        self.downloadRateLimit = downloadRateLimit
        self.enableBonjour = enableBonjour
        self.enableLPD = enableLPD
        self.enableDLNA = enableDLNA
    }

    /// Класс устройства. Отличается не вкусом, а физикой: предел памяти,
    /// ёмкость батареи и стоимость трафика.
    public enum DeviceClass: Sendable {
        case phone, tablet, desktop
    }

    public static func mobileDefaults(
        for device: DeviceClass,
        cachePath: String,
        cellular: Bool = false
    ) -> EngineSettings {
        let cache: Int
        let connections: Int
        switch device {
        // Кэш лежит на диске, поэтому он крупный: в него целиком
        // помещаются минуты следующей серии, скачанные заранее.
        case .phone: (cache, connections) = (384 << 20, 40)
        case .tablet: (cache, connections) = (512 << 20, 80)
        case .desktop: (cache, connections) = (1024 << 20, 200)
        }
        // Преднабор перед первым кадром задаётся долей кэша — держим его
        // около 16 МБ, сколько бы ни было кэша.
        let preload = max(1, Int((Int64(16) << 20) * 100 / Int64(cache)))

        return EngineSettings(
            cacheSize: cache,
            useDisk: true,
            torrentsSavePath: cachePath,
            preloadCache: preload,
            connectionsLimit: cellular ? min(connections, 25) : connections,
            // В сотовой сети упираемся в потолок сознательно: пользователь
            // платит за трафик, а забег на полной скорости этого не стоит.
            downloadRateLimit: cellular ? 8 << 20 : 0
        )
    }

    /// Тело для `POST /settings`. Ключи — те, что понимает Go-часть,
    /// поэтому написаны как есть, а не выведены из имён свойств.
    public var wireRepresentation: [String: Any] {
        [
            "CacheSize": cacheSize,
            "UseDisk": useDisk,
            "TorrentsSavePath": torrentsSavePath,
            "RemoveCacheOnDrop": removeCacheOnDrop,
            "ReaderReadAHead": readerReadAHead,
            "PreloadCache": preloadCache,
            "ResponsiveMode": responsiveMode,
            "DisableUpload": disableUpload,
            "ConnectionsLimit": connectionsLimit,
            "DisableUPNP": disableUPNP,
            "DisableDHT": disableDHT,
            "DisablePEX": disablePEX,
            "RetrackersMode": retrackersMode,
            "EnableIPv6": enableIPv6,
            "TorrentDisconnectTimeout": torrentDisconnectTimeout,
            "DownloadRateLimit": downloadRateLimit,
            "EnableBonjour": enableBonjour,
            "EnableLPD": enableLPD,
            "EnableDLNA": enableDLNA,
        ]
    }
}
