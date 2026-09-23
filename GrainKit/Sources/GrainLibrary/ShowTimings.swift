import Foundation

/// Что приложение выучило о сериале: где заставка и сколько длятся титры.
///
/// Меток нет ни в каталоге, ни в раздачах без глав, поэтому они выучиваются
/// по зрителю. Заставка — по ручной перемотке в первые минуты: промотал
/// вперёд на 20 секунд – 2,5 минуты, значит, это и была заставка. Титры —
/// по нажатию «Следующая серия»: зритель жмёт его, когда титры пошли.
public struct ShowTimings: Codable, Hashable, Sendable {
    /// Где заставка начиналась и кончалась в последний раз.
    public var introStart: TimeInterval?
    public var introEnd: TimeInterval?
    /// Сколько секунд от конца серии занимают титры.
    public var creditsLength: TimeInterval?
    /// Сколько раз длину титров подтвердило нажатие «Следующая серия».
    public var creditsConfirmations: Int?

    public init(
        introStart: TimeInterval? = nil, introEnd: TimeInterval? = nil,
        creditsLength: TimeInterval? = nil, creditsConfirmations: Int? = nil
    ) {
        self.introStart = introStart
        self.introEnd = introEnd
        self.creditsLength = creditsLength
        self.creditsConfirmations = creditsConfirmations
    }

    /// Зритель сам промотал вперёд в первые минуты — это заставка.
    /// Скользящее среднее: у разных серий она сдвинута на секунды.
    @discardableResult
    public mutating func learnIntro(from start: TimeInterval, to end: TimeInterval) -> Bool {
        let length = end - start
        guard start < 8 * 60, (20...150).contains(length) else { return false }
        introStart = introStart.map { $0 * 0.5 + start * 0.5 } ?? start
        introEnd = introEnd.map { $0 * 0.5 + end * 0.5 } ?? end
        return true
    }

    /// «Следующая серия» нажата — с этого места у сериала титры.
    public mutating func learnCreditsFromNext(remaining: TimeInterval, duration: TimeInterval) {
        guard remaining > 3, remaining < min(360, duration * 0.15) else { return }
        creditsLength = creditsLength.map { $0 * 0.5 + remaining * 0.5 } ?? remaining
        creditsConfirmations = (creditsConfirmations ?? 0) + 1
    }

    /// Ушёл с серии в самом конце — слабый сигнал: учитывается, только
    /// пока нажатий «Следующая серия» ещё не было.
    public mutating func learnCreditsFromExit(remaining: TimeInterval, duration: TimeInterval) {
        guard (creditsConfirmations ?? 0) == 0,
              remaining > 5, remaining < min(300, duration * 0.12) else { return }
        creditsLength = creditsLength.map { $0 * 0.6 + remaining * 0.4 } ?? remaining
    }
}

/// Глава внутри файла — у рипов с BluRay и WEB-DL они часто подписаны.
public struct Chapter: Sendable, Hashable {
    public let name: String
    public let start: TimeInterval
    public let duration: TimeInterval

    public init(name: String, start: TimeInterval, duration: TimeInterval) {
        self.name = name
        self.start = start
        self.duration = duration
    }

    public var end: TimeInterval { start + duration }
}

/// Где в серии заставка, краткое содержание и титры.
public struct Segments: Sendable, Hashable {
    public enum Source: Sendable, Hashable { case chapter, learned }

    public var intro: ClosedRange<TimeInterval>?
    public var introSource: Source?
    public var recap: ClosedRange<TimeInterval>?
    public var creditsStart: TimeInterval?
    public var creditsSource: Source?

    public init() {}
}

/// Решает, когда показывать «Пропустить…» и «Следующая серия».
///
/// Точнее всего — главы файла: «Opening», «Recap», «Credits» дают ровные
/// границы. Без глав — выученное у этого сериала. Без того и другого
/// заставку не пропускаем вовсе: прыжок наугад хуже, чем ничего.
public enum SegmentGuide {

    enum Kind { case intro, recap, credits }

    /// Что за глава по названию. Номера вроде «Chapter 03» ничего не значат.
    static func kind(of name: String) -> Kind? {
        let text = name.lowercased()
        let words = Set(text.split { !$0.isLetter }.map(String.init))
        let has = { (needles: [String]) in needles.contains { text.contains($0) } }
        if has(["recap", "previously", "ранее в", "в предыдущ", "краткое содержание"]) { return .recap }
        if has(["opening", "intro", "заставка", "вступлени", "начальные титры", "title sequence", "main title"])
            || words.contains("op") { return .intro }
        if has(["credits", "ending", "closing", "титры", "end title"]) || words.contains("ed") { return .credits }
        return nil
    }

    public static func segments(
        chapters: [Chapter], duration: TimeInterval, timings: ShowTimings
    ) -> Segments {
        var segments = Segments()
        for chapter in chapters where chapter.duration > 5 {
            switch kind(of: chapter.name) {
            case .intro? where segments.intro == nil && chapter.start < duration * 0.3:
                segments.intro = chapter.start...chapter.end
                segments.introSource = .chapter
            case .recap? where segments.recap == nil && chapter.start < duration * 0.3:
                segments.recap = chapter.start...chapter.end
            case .credits? where chapter.start > duration * 0.7:
                // Первая глава титров — дальше может быть анонс.
                if segments.creditsStart == nil {
                    segments.creditsStart = chapter.start
                    segments.creditsSource = .chapter
                }
            default:
                break
            }
        }
        if segments.intro == nil, let start = timings.introStart, let end = timings.introEnd, end > start {
            segments.intro = start...end
            segments.introSource = .learned
        }
        if segments.creditsStart == nil, let length = timings.creditsLength, duration > 300 {
            segments.creditsStart = duration - length
            segments.creditsSource = .learned
        }
        return segments
    }

    /// Кнопка «Пропустить…» в эту секунду: подпись и куда прыгать.
    public static func skip(at time: TimeInterval, in segments: Segments) -> (label: String, target: TimeInterval)? {
        if let recap = segments.recap, time >= recap.lowerBound - 1, time < recap.upperBound - 3 {
            return ("Пропустить краткое содержание", recap.upperBound)
        }
        guard let intro = segments.intro else { return nil }
        // Выученная заставка от серии к серии чуть гуляет — окно шире.
        let lead: TimeInterval = segments.introSource == .chapter ? 1 : 20
        if time >= intro.lowerBound - lead, time < intro.upperBound - 3 {
            return ("Пропустить заставку", intro.upperBound)
        }
        return nil
    }

    public enum NextPhase: Sendable, Equatable {
        case hidden
        /// Кнопка без отсчёта: конец близко, но титры ещё не начались.
        case hint
        /// Титры идут — отсчёт до следующей серии.
        case countdown
    }

    public static func nextPhase(at time: TimeInterval, duration: TimeInterval, segments: Segments) -> NextPhase {
        guard duration > 300 else { return .hidden }
        let remaining = duration - time
        if remaining <= 12 { return .countdown }
        if let credits = segments.creditsStart {
            // Титры известны: кнопка чуть раньше, отсчёт — с первых титров.
            if time >= credits { return .countdown }
            return time >= credits - 45 ? .hint : .hidden
        }
        let hintLead = min(120, max(45, duration * 0.03))
        return remaining <= hintLead ? .hint : .hidden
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
