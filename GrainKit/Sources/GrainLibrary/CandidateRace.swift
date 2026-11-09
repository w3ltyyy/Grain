import Foundation
import GrainCore

/// Какие раздачи открывать разом.
///
/// Счётчик сидов у индексатора — снимок недельной давности, а то и
/// «нет данных»: у трети раздач там ноль. Поэтому одну раздачу, даже
/// лучшую по рейтингу, не открывают: открывают несколько и смотрят, какая
/// реально пошла. Состав подбирается так, чтобы среди них почти наверняка
/// была живая, но не больше четырёх: каждая открытая раздача — это
/// соединения, а их у телефона мало.
public enum RaceLineup {

    public struct Entry: Sendable, Hashable {
        public let candidate: TorrentCandidate
        /// Другое качество того же перевода. Берётся, только если раздачи
        /// выбранного качества не ожили, и об этом говорится вслух.
        public let isFallback: Bool

        public init(candidate: TorrentCandidate, isFallback: Bool) {
            self.candidate = candidate
            self.isFallback = isFallback
        }
    }

    /// - Parameters:
    ///   - primary: раздача, которую выбрал зритель или ранжирование.
    ///   - alternates: остальные раздачи того же перевода и качества.
    ///   - reserves: лучшие раздачи того же перевода в других качествах.
    public static func fits(_ candidate: TorrentCandidate, like primary: TorrentCandidate) -> Bool {
        if candidate.parsed.dynamicRange == .dolbyVision, primary.parsed.dynamicRange != .dolbyVision { return false }
        let base = Double(primary.watchedBytes)
        return base <= 0 || Double(candidate.watchedBytes) <= max(base * 1.5, base + 2_000_000_000)
    }

    public static func make(
        primary: TorrentCandidate,
        alternates: [TorrentCandidate],
        reserves: [TorrentCandidate],
        limit: Int = 4
    ) -> [Entry] {
        var seen: Set<InfoHash> = [primary.infoHash]
        var entries = [Entry(candidate: primary, isFallback: false)]

        // Из запасных того же качества — самые живые по индексатору, а не
        // первые по рейтингу: рейтинг внутри одного качества и так почти
        // весь про сиды, но у ровни решает именно живость.
        // Запасная не тяжелее основной в полтора раза и не Dolby Vision
        // без HDR-основы: основную выбирали с учётом бюджета и экрана, а
        // «самая живая» из ровни иначе оказывалась ремуксом на 90 ГБ —
        // на телефоне, где выбран был файл на десять.
        let fresh = alternates.filter { seen.insert($0.infoHash).inserted && fits($0, like: primary) }
        let sameTier = fresh
            .prefix(6)
            .sorted { liveliness($0) > liveliness($1) }
        let weakStart = !isHealthy(primary)
        entries += sameTier.prefix(weakStart ? 3 : 2).map { Entry(candidate: $0, isFallback: false) }

        // Ни одна раздача выбранного качества не выглядит живой — берём
        // самую живую другого качества как страховку.
        if !entries.contains(where: { isHealthy($0.candidate) }),
           let reserve = reserves
            .filter({ seen.insert($0.infoHash).inserted && isHealthy($0) && fits($0, like: primary) })
            .max(by: { liveliness($0) < liveliness($1) }) {
            entries.append(Entry(candidate: reserve, isFallback: true))
        }
        return Array(entries.prefix(limit))
    }

    static func isHealthy(_ candidate: TorrentCandidate) -> Bool {
        candidate.health == .ok || candidate.health == .strong
    }

    /// Сиды важнее личеров: личер отдаёт только то, что успел скачать сам.
    static func liveliness(_ candidate: TorrentCandidate) -> Double {
        Double(candidate.seeders) + Double(candidate.leechers) * 0.3
    }
}

/// Какую раздачу из открытых брать.
///
/// Решает не рейтинг раздачи на трекере, а то, что видно прямо сейчас:
/// пришёл ли список файлов, есть ли в нём нужная серия, сколько пиров
/// подключено и как быстро они отдают.
public enum CandidateRace {

    public struct Probe: Sendable, Hashable {
        public let index: Int
        /// Список файлов пришёл, и нужный файл в нём есть.
        public let hasFiles: Bool
        public let activePeers: Int
        public let seeders: Int
        public let speed: Double
        /// Другое качество — страховка, а не равный участник.
        public let isFallback: Bool

        public init(
            index: Int, hasFiles: Bool, activePeers: Int, seeders: Int, speed: Double,
            isFallback: Bool = false
        ) {
            self.index = index
            self.hasFiles = hasFiles
            self.activePeers = activePeers
            self.seeders = seeders
            self.speed = speed
            self.isFallback = isFallback
        }

        /// Есть с кем разговаривать: хотя бы один сид или пара пиров.
        public var isAlive: Bool { seeders >= 1 || activePeers >= 2 }
    }

    /// Победитель гонки или `nil`, если ждать ещё рано.
    ///
    /// Раздача с нужным файлом всегда лучше раздачи без него. Первая по
    /// рейтингу получает фору — её качество и перевод выбирал зритель, —
    /// а страховка другого качества, наоборот, штраф: она побеждает, только
    /// если остальные молчат. Мёртвую раздачу (с файлами, но без пиров) не
    /// берём, пока есть время дождаться живой.
    public static func winner(
        _ probes: [Probe], waited: TimeInterval, patience: TimeInterval = 6,
        giveUpOnLife: TimeInterval = 25
    ) -> Int? {
        let ready = probes.filter(\.hasFiles)
        guard !ready.isEmpty else { return nil }
        // Первая готова и жива — не ждём остальных.
        if let first = ready.first(where: { $0.index == 0 }),
           first.activePeers >= 3 || first.seeders >= 2 {
            return first.index
        }
        guard waited >= patience || ready.count == probes.count else { return nil }
        let alive = ready.filter(\.isAlive)
        if let best = alive.max(by: { score($0) < score($1) }) {
            // Живая только страховка, а выбранное качество ещё может
            // ожить — даём ему чуть больше времени.
            if best.isFallback, waited < patience * 2,
               probes.contains(where: { !$0.isFallback && !$0.hasFiles }) {
                return nil
            }
            return best.index
        }
        // Все молчат. Ждём, пока есть смысл; потом берём лучшую из
        // готовых — пиры иногда приходят через минуту.
        guard waited >= giveUpOnLife else { return nil }
        return ready.max { score($0) < score($1) }?.index
    }

    public static func score(_ probe: Probe) -> Double {
        let bonus = probe.index == 0 ? 3.0 : 0
        let penalty = probe.isFallback ? 8.0 : 0
        return Double(probe.activePeers) + Double(probe.seeders) * 1.5
            + probe.speed / 262_144 + bonus - penalty
    }

    /// Стоит ли бросить текущую раздачу ради другой, пока набирается
    /// буфер. Текущая уже тянет данные, у остальных скорость нулевая —
    /// сравнивать можно только пиров, и перевес нужен заметный.
    public static func shouldSwitch(from current: Probe, to other: Probe) -> Bool {
        guard other.hasFiles, other.isAlive else { return false }
        // Страховка другого качества — только когда текущая почти мертва.
        if other.isFallback, current.activePeers >= 3 { return false }
        let moreSeeders = other.seeders >= current.seeders * 2 + 2
        let morePeers = other.activePeers >= current.activePeers * 2 + 4
        return moreSeeders || morePeers
    }
}

/// Когда начинать показ и когда раздача слишком медленная.
///
/// Фиксированный буфер не годится ни для кого: для быстрой раздачи
/// шестнадцать мегабайт — лишнее ожидание, а для 4K на медленной — пять
/// секунд фильма и пауза сразу после старта. Поэтому считаем в секундах
/// фильма: битрейт выводим из размера файла и хронометража.
public enum BufferPolicy {

    /// Средний битрейт файла, байт/с. Без хронометража — по типичной длине:
    /// серия около 45 минут, фильм около двух часов.
    public static func bitrate(fileBytes: Int64, runtimeMinutes: Int?, isEpisode: Bool) -> Double? {
        guard fileBytes > 0 else { return nil }
        let minutes = runtimeMinutes.flatMap { $0 > 0 ? $0 : nil } ?? (isEpisode ? 45 : 115)
        return Double(fileBytes) / Double(minutes * 60)
    }

    /// Хватит ли набранного, чтобы начать без паузы через минуту.
    ///
    /// - Parameters:
    ///   - preloaded: сколько набрано в буфере предзагрузки.
    ///   - preloadSize: размер буфера предзагрузки у движка.
    ///   - speed: текущая скорость, байт/с.
    ///   - bitrate: битрейт файла, байт/с, если известен.
    ///   - waited: сколько уже набираем.
    public static func enoughToStart(
        preloaded: Int64, preloadSize: Int64, speed: Double, bitrate: Double?, waited: TimeInterval
    ) -> Bool {
        guard preloadSize > 0 else { return false }
        if preloaded >= target(preloadSize: preloadSize, speed: speed, bitrate: bitrate) { return true }
        let mb: Int64 = 1 << 20
        guard bitrate != nil else { return waited > 12 && preloaded >= 4 * mb }
        // Медленная раздача не должна держать на экране подготовки вечно:
        // дальше VLC держит свой запас, а движок докачивает впереди.
        return waited > 40 && preloaded >= 4 * mb
    }

    /// Сколько байт набрать до старта — для решения и для процентов на
    /// экране: проценты показывают путь до старта, а не до заполнения
    /// буфера движка, иначе фильм стартовал бы на «35 %».
    public static func target(preloadSize: Int64, speed: Double, bitrate: Double?) -> Int64 {
        let mb: Int64 = 1 << 20
        // Буфер движка — потолок: больше он не наберёт, сколько ни жди.
        let ceiling = Double(max(preloadSize, 4 * mb)) * 0.85
        guard let bitrate, bitrate > 0 else { return Int64(ceiling) }
        // Сколько секунд фильма нужно иметь в запасе: чем медленнее
        // раздача относительно фильма, тем больше.
        let seconds: Double
        if speed >= bitrate * 1.5 {
            seconds = 6
        } else if speed >= bitrate {
            seconds = 12
        } else if speed >= bitrate * 0.6 {
            seconds = 25
        } else {
            seconds = 40
        }
        return Int64(max(Double(2 * mb), min(ceiling, bitrate * seconds)))
    }

    /// Раздача отдаёт заметно медленнее, чем идёт фильм, — смотреть будет
    /// мучительно. Первые секунды не в счёт: пиры только подключаются.
    public static func isTooSlow(speed: Double, bitrate: Double?, waited: TimeInterval) -> Bool {
        guard waited >= 10 else { return false }
        let floor = bitrate.map { $0 * 0.5 } ?? 300_000
        return speed < floor
    }
}
