import Foundation

/// Что приложение выучило о сериале: где кончается заставка и сколько
/// длятся титры.
///
/// Меток заставок и титров нет ни в каталоге, ни в раздачах, поэтому они
/// выучиваются по зрителю: где он жмёт «Пропустить заставку» и досматривает
/// до нужного места, где уходит с серии в конце. У сериала заставка и титры
/// из серии в серию почти одинаковые — второй серии уже хватает.
public struct ShowTimings: Codable, Hashable, Sendable {
    /// Секунда, на которой кончается заставка.
    public var introEnd: TimeInterval?
    /// Сколько секунд от конца серии занимают титры.
    public var creditsLength: TimeInterval?

    public init(introEnd: TimeInterval? = nil, creditsLength: TimeInterval? = nil) {
        self.introEnd = introEnd
        self.creditsLength = creditsLength
    }

    /// Заставка по умолчанию — полторы минуты: стандартная длина опенинга.
    public static let defaultIntro: TimeInterval = 85

    /// За сколько секунд до конца показывать «Следующую серию».
    ///
    /// Без выученного значения — по длине серии: у получасовых ситкомов
    /// титры короткие, у часовых драм — длиннее. Границы — чтобы карточка
    /// не появлялась ни посреди финальной сцены, ни в последний миг.
    public func nextCardLead(duration: TimeInterval) -> TimeInterval {
        if let creditsLength { return max(12, creditsLength) }
        return min(90, max(30, duration * 0.018 + 15))
    }

    /// Запоминает длину титров по тому, где зритель ушёл с серии.
    /// Скользящее среднее: одна случайная перемотка не ломает выученное.
    public mutating func learnCredits(remaining: TimeInterval, duration: TimeInterval) {
        // Ушёл за полчаса до конца — это не титры, это бросил смотреть.
        guard remaining > 5, remaining < min(300, duration * 0.12) else { return }
        creditsLength = creditsLength.map { $0 * 0.6 + remaining * 0.4 } ?? remaining
    }

    /// Показывать ли «Пропустить заставку» в эту секунду.
    public func showsSkipIntro(at time: TimeInterval, duration: TimeInterval) -> Bool {
        guard duration > 15 * 60 else { return false }
        let end = introEnd ?? Self.defaultIntro
        return time >= 3 && time < end - 4 && time < 6 * 60
    }

    /// Куда прыгать по «Пропустить заставку».
    public func skipTarget(from time: TimeInterval) -> TimeInterval {
        max(time + 5, introEnd ?? (time + Self.defaultIntro))
    }

    /// После пропуска зритель перемотал ещё — значит, заставка кончается
    /// там, куда он пришёл.
    public mutating func learnIntro(end: TimeInterval) {
        guard end > 10, end < 6 * 60 else { return }
        introEnd = end
    }
}

/// Какую раздачу из проверенных брать.
///
/// Приложение открывает сразу две-три лучшие раздачи и через несколько
/// секунд оставляет живую. Решает не рейтинг раздачи на трекере, а то, что
/// видно прямо сейчас: пришёл ли список файлов и сколько пиров подключено.
public enum CandidateRace {

    public struct Probe: Sendable, Hashable {
        public let index: Int
        public let hasFiles: Bool
        public let activePeers: Int
        public let seeders: Int
        public let speed: Double

        public init(index: Int, hasFiles: Bool, activePeers: Int, seeders: Int, speed: Double) {
            self.index = index
            self.hasFiles = hasFiles
            self.activePeers = activePeers
            self.seeders = seeders
            self.speed = speed
        }
    }

    /// Победитель гонки или `nil`, если ждать ещё рано.
    ///
    /// Раздача с файлами всегда лучше раздачи без них. Среди готовых —
    /// больше подключённых сидов и скорость; первая по рейтингу получает
    /// фору, потому что её качество и перевод и выбирал зритель.
    public static func winner(_ probes: [Probe], waited: TimeInterval, patience: TimeInterval = 6) -> Int? {
        let ready = probes.filter(\.hasFiles)
        guard !ready.isEmpty else { return nil }
        // Первая готова и жива — не ждём остальных.
        if let first = ready.first(where: { $0.index == 0 }), first.activePeers >= 3 {
            return first.index
        }
        guard waited >= patience || ready.count == probes.count else { return nil }
        return ready.max { score($0) < score($1) }?.index
    }

    static func score(_ probe: Probe) -> Double {
        let bonus = probe.index == 0 ? 3.0 : 0
        return Double(probe.activePeers) + Double(probe.seeders) * 1.5 + probe.speed / 262_144 + bonus
    }
}
