import XCTest
import GrainCore
@testable import GrainRelease

/// Проверки ранжирования и двухуровневого выбора источника.
final class SelectionTests: XCTestCase {

    private let parser = ReleaseParser()
    private let selector = SourceSelector()
    private let ranker = Ranker()

    /// Собирает кандидата из настоящего заголовка: так тесты проверяют
    /// парсер и выбор вместе, а не идеализированные структуры.
    private func make(
        _ title: String,
        tracker: Tracker = .rutor,
        gigabytes: Double = 10,
        seeders: Int = 100,
        leechers: Int = 10,
        hash: String? = nil
    ) -> TorrentCandidate {
        let bytes = Int64(gigabytes * 1_000_000_000)
        let digest = hash ?? String(
            format: "%040X", abs(title.hashValue) % Int(1e15)
        )
        return TorrentCandidate(
            infoHash: InfoHash(digest)!,
            title: title,
            tracker: tracker,
            magnet: "magnet:?xt=urn:btih:\(digest)",
            sizeBytes: bytes,
            seeders: seeders,
            leechers: leechers,
            publishedAt: Date(timeIntervalSinceNow: -86_400 * 30),
            parsed: parser.parse(
                title: title,
                tracker: tracker,
                hints: ParseHints(sizeBytes: bytes, runtimeMinutes: 169, episodeCount: 1)
            )
        )
    }

    /// Выдача по Интерстеллару, приближенная к настоящей.
    private var interstellar: [TorrentCandidate] {
        [
            make("Интерстеллар / Interstellar (2014) UHD BDRemux 2160p HDR | D, P | Оригинал",
                 gigabytes: 41.4, seeders: 358),
            make("Интерстеллар / Interstellar (2014) BDRemux 1080p | D, P",
                 gigabytes: 28.2, seeders: 287),
            make("Интерстеллар / Interstellar (2014) BDRip 1080p | D",
                 gigabytes: 12.0, seeders: 385),
            make("Интерстеллар / Interstellar (2014) BDRip 1080p HEVC | D",
                 gigabytes: 8.4, seeders: 121),
            make("Интерстеллар / Interstellar (2014) WEB-DLRip 1080p | P | HDrezka",
                 gigabytes: 4.1, seeders: 96),
            make("Интерстеллар / Interstellar (2014) BDRip 720p | D, P",
                 gigabytes: 4.3, seeders: 64),
            make("Интерстеллар / Interstellar (2014) UHD BDRemux 2160p HDR | Оригинал",
                 gigabytes: 54.0, seeders: 27),
            make("Интерстеллар / Interstellar (2014) TS 720p | L",
                 gigabytes: 1.9, seeders: 12),
        ]
    }

    // MARK: - Ранжирование

    func testScreenersHiddenByDefault() {
        let ranked = ranker.rank(interstellar)
        XCTAssertFalse(ranked.contains { $0.parsed.isScreener })

        var allowed = RankingPreferences.default
        allowed.allowScreeners = true
        let withScreeners = ranker.rank(interstellar, preferences: allowed)
        XCTAssertTrue(withScreeners.contains { $0.parsed.isScreener })
        // Даже разрешённая экранка обязана быть внизу.
        XCTAssertTrue(withScreeners.last!.parsed.isScreener)
    }

    /// Главное, ради чего нужен бюджет размера: на телефоне в сотовой сети
    /// сорокагигабайтный ремукс не «лучший вариант», а неиграбельный.
    func testSizeBudgetDemotesHugeRemuxOnPhone() {
        var phone = RankingPreferences.default
        phone.maxSizeBytes = RankingPreferences.sizeBudget(compactDevice: true, cellular: true)

        let onPhone = ranker.rank(interstellar, preferences: phone)
        let onDesktop = ranker.rank(interstellar, preferences: .default)

        XCTAssertLessThan(onPhone.first!.sizeBytes, 10_000_000_000)
        XCTAssertGreaterThan(onDesktop.first!.sizeBytes, onPhone.first!.sizeBytes)
    }

    /// Крупная раздача с горсткой сидов не должна побеждать умеренную
    /// и живую. Поймано на живом прогоне: автовыбор предпочёл 18 ГБ
    /// с 19 сидами, которые на телефоне не прокачаются.
    func testScarcePeersOutweighExtraQuality() {
        let scarce = make("Фильм / Movie (2014) BDRemux 1080p | D", gigabytes: 18, seeders: 19)
        let healthy = make("Фильм / Movie (2014) WEB-DL 1080p | D", gigabytes: 8.8, seeders: 36)

        let ranked = ranker.rank([scarce, healthy])
        XCTAssertEqual(ranked.first?.infoHash, healthy.infoHash)

        let parts = ranker.score(scarce).parts
        XCTAssertTrue(parts.contains { $0.name == "мало сидов" })
        XCTAssertFalse(ranker.score(healthy).parts.contains { $0.name == "мало сидов" })
    }

    /// Мера — сиды на гигабайт, а не голое число: тридцать сидов на файл
    /// в два гигабайта это нормально, на восемнадцать — уже нет.
    func testScarcityIsRelativeToSize() {
        let smallFile = make("Фильм / Movie (2014) WEB-DLRip 720p | D", gigabytes: 2, seeders: 20)
        XCTAssertFalse(ranker.score(smallFile).parts.contains { $0.name == "мало сидов" })

        let bigFile = make("Фильм / Movie (2014) BDRemux 2160p | D", gigabytes: 40, seeders: 20)
        XCTAssertTrue(ranker.score(bigFile).parts.contains { $0.name == "мало сидов" })
    }

    /// Нулевые сиды у индексатора означают «нет данных», а не «мертва»,
    /// и штрафовать за это нельзя: таких раздач 29% в живой выдаче.
    func testUnknownHealthIsNotPenalisedAsScarce() {
        // Оба счётчика нулевые — именно так индексатор сообщает
        // «статистики нет», и отличить это от мёртвой раздачи нельзя.
        let unknown = make(
            "Фильм / Movie (2014) BDRemux 1080p | D",
            gigabytes: 20, seeders: 0, leechers: 0
        )
        XCTAssertEqual(unknown.health, .unknown)
        XCTAssertFalse(ranker.score(unknown).parts.contains { $0.name == "мало сидов" })
    }

    /// Из сезонного пака качается одна серия: 24 ГБ на 13 серий — это
    /// 1,8 ГБ, а не «не помещается в бюджет». Раньше такой пак проигрывал
    /// мёртвой раздаче худшего качества.
    func testSeasonPackIsJudgedByEpisodeSize() {
        var budget = RankingPreferences.default
        budget.maxSizeBytes = 20_000_000_000
        let pack = make(
            "Во все тяжкие (3 сезон: 1-13 серии из 13) / Breaking Bad / 2010 / ПМ (LostFilm) / WEB-DL (1080p)",
            tracker: .kinozal, gigabytes: 24, seeders: 41
        )
        let deadSD = make(
            "Во все тяжкие (3 сезон: 13 серий из 13) / Breaking Bad / 2010 / ПМ (LostFilm) / HDRip",
            tracker: .kinozal, gigabytes: 9.5, seeders: 0, leechers: 0
        )
        XCTAssertFalse(ranker.score(pack, preferences: budget).parts.contains { $0.name == "превышен бюджет" })
        XCTAssertEqual(ranker.rank([deadSD, pack], preferences: budget).first?.infoHash, pack.infoHash)
    }

    /// Случай «Полицейского с Рублёвки»: сезонный пак Full HD с восемью
    /// сидами и одиннадцатью качающими шёл без пауз, а лист рекомендовал HD
    /// с 42 сидами. Когда пиров на серию хватает, выигрывает качество.
    func testEnoughPeersLetQualityWin() {
        let fullHD = make(
            "Полицейский с Рублёвки (4 сезон: 1-8 серии из 8) / 2019 / WEB-DL (1080p)",
            tracker: .rutracker, gigabytes: 14, seeders: 8, leechers: 11
        )
        let hd = make(
            "Полицейский с Рублёвки (4 сезон: 1-8 серии из 8) / 2019 / WEB-DL (720p)",
            tracker: .rutracker, gigabytes: 7, seeders: 42, leechers: 3
        )
        XCTAssertNotEqual(fullHD.health, .weak, "качающие тоже раздают — рой живой")
        XCTAssertEqual(ranker.rank([hd, fullHD]).first?.infoHash, fullHD.infoHash)
    }

    /// Но если пиров на размер серии явно не хватает, качество не спасает.
    func testTooFewPeersStillLoseToLiveLowerQuality() {
        let starving = make("Фильм / Movie (2014) BDRip 1080p | D", gigabytes: 14, seeders: 2, leechers: 1)
        let live = make("Фильм / Movie (2014) BDRip 720p | D", gigabytes: 4, seeders: 60)
        XCTAssertEqual(ranker.rank([starving, live]).first?.infoHash, live.infoHash)
    }

    func testVoicePreferenceOutweighsResolution() {
        var wantsOriginal = RankingPreferences.default
        wantsOriginal.voiceOrder = [.original, .subtitles, .dubbing]

        let top = ranker.rank(interstellar, preferences: wantsOriginal).first!
        XCTAssertTrue(top.parsed.contains(group: .original))
    }

    /// Выведенное разрешение не должно весить как явное: у него выше
    /// разброс, и уверенная раздача при прочих равных обязана выиграть.
    func testInferredResolutionWeighsLessThanExplicit() {
        let explicit = make("Фильм / Movie (2014) BDRip 1080p | D", gigabytes: 12)
        var inferred = explicit
        inferred.parsed.resolutionConfidence = .inferred

        XCTAssertGreaterThan(
            ranker.score(explicit).total,
            ranker.score(inferred).total
        )
    }

    func testScoreIsExplainable() {
        let score = ranker.score(interstellar[0])
        XCTAssertFalse(score.parts.isEmpty)
        XCTAssertEqual(
            score.total,
            score.parts.reduce(0) { $0 + $1.weighted },
            accuracy: 0.0001
        )
        XCTAssertTrue(score.parts.contains { $0.name == "озвучка" })
    }

    // MARK: - Двухуровневый выбор

    /// Раздача с несколькими дорожками попадает во все свои группы.
    /// Это не побочный эффект, а то, на чём держится вся гарантия ниже.
    func testGroupingIsFilterNotPartition() {
        let selection = selector.select(from: interstellar)
        let dubbing = selection.voiceOptions.first { $0.group == .dubbing }
        let multi = selection.voiceOptions.first { $0.group == .multi }

        XCTAssertNotNil(dubbing)
        XCTAssertNotNil(multi)
        // Сумма по группам больше числа раздач: они пересекаются.
        let sum = selection.voiceOptions.reduce(0) { $0 + $1.count }
        XCTAssertGreaterThan(sum, interstellar.count)
    }

    /// Обещание, данное в дизайне: перебирая качество внутри выбранной
    /// озвучки, потерять эту озвучку невозможно.
    func testChangingQualityNeverLosesTheVoice() {
        for option in selector.select(from: interstellar).voiceOptions {
            let selection = selector.select(from: interstellar, voice: option.key)
            XCTAssertEqual(selection.selectedVoice, option.key)
            XCTAssertFalse(selection.qualityOptions.isEmpty, option.label)

            for candidate in selection.qualityOptions {
                XCTAssertTrue(
                    candidate.parsed.contains(option.key),
                    "«\(candidate.title)» попала в список озвучки «\(option.label)»"
                )
            }
        }
    }

    /// Если в выбранной озвучке потолок ниже, приложение обязано сказать
    /// об этом, а не молча подсунуть другой перевод.
    func testTellsWhenBetterResolutionIsInAnotherVoice() {
        let onlySD = [
            make("Фильм / Movie (2014) BDRip 720p | D", gigabytes: 4),
            make("Фильм / Movie (2014) UHD BDRemux 2160p | Оригинал", gigabytes: 50),
        ]
        let selection = selector.select(
            from: onlySD, voice: VoiceKey(group: .dubbing, language: .ru)
        )

        guard case .betterResolutionElsewhere(let here, let voice, let there) = selection.notice
        else { return XCTFail("ожидалось сообщение о лучшем качестве в другой озвучке") }
        XCTAssertEqual(here, .hd720)
        XCTAssertEqual(voice.group, .original)
        XCTAssertEqual(there, .uhd2160)
    }

    /// Русской озвучки нет — показываем, что есть, а не прячем фильм.
    func testShowsWhatIsAvailableWhenPreferredVoiceIsMissing() {
        let foreignOnly = [
            make("Фильм / Movie (2014) BDRip 1080p | Оригинал", gigabytes: 10),
            make("Фільм / Movie (2014) BDRip 1080p Ukr/Eng | Sub Ukr", tracker: .toloka, gigabytes: 9),
        ]
        var wantsRussian = RankingPreferences.default
        wantsRussian.voiceOrder = [.dubbing, .multi]

        let selection = selector.select(from: foreignOnly, preferences: wantsRussian)
        guard case .noPreferredVoice(let available) = selection.notice
        else { return XCTFail("ожидался список доступных озвучек") }

        XCTAssertFalse(available.isEmpty)
        XCTAssertTrue(available.contains { $0.language == .uk || $0.group == .original },
                      "в списке должно быть то, что реально есть")
        XCTAssertFalse(selection.qualityOptions.isEmpty, "фильм должен остаться доступным")
        XCTAssertNotNil(selection.selected)
    }

    /// Для сериала выбор озвучки залипает на сезон: третья серия,
    /// внезапно заговорившая другим голосом, — худший из возможных багов.
    func testStickyVoiceSurvivesReselection() {
        let multi = VoiceKey(group: .multi, language: .ru)
        let first = selector.select(from: interstellar, voice: multi)
        let stickyHash = first.selected?.infoHash

        let again = selector.select(from: interstellar, voice: multi, keeping: stickyHash)
        XCTAssertEqual(again.selected?.infoHash, stickyHash)
        XCTAssertEqual(again.selectedVoice, multi)
    }

    /// Раздача без распознанного перевода обязана остаться доступной.
    ///
    /// В живой выдаче у 15% заголовков про озвучку не сказано ничего —
    /// там стоит имя рип-группы вроде «от HQ-ViDEO». Пока такие раздачи
    /// не попадали ни в одну группу, они исчезали с экрана выбора
    /// целиком, хотя вполне могли быть лучшими по качеству.
    func testReleasesWithoutRecognisedVoiceStayReachable() {
        let noVoiceInfo = [
            make("Криминальное чтиво / Pulp Fiction (1994) BDRip 1080p от HQ-ViDEO", gigabytes: 9),
            make("Криминальное чтиво / Pulp Fiction (1994) BDRemux 1080p | D", gigabytes: 20),
        ]
        XCTAssertTrue(noVoiceInfo[0].parsed.voices.isEmpty, "у первой озвучка не распознаётся")

        let selection = selector.select(from: noVoiceInfo)
        let unknown = selection.voiceOptions.first { $0.group == .unknown }
        XCTAssertNotNil(unknown, "нужна строка «Озвучка не указана»")
        XCTAssertEqual(unknown?.count, 1)

        let inUnknown = selector.select(from: noVoiceInfo, voice: try! XCTUnwrap(unknown).key)
        XCTAssertEqual(inUnknown.qualityOptions.count, 1)
        XCTAssertEqual(inUnknown.qualityOptions.first?.infoHash, noVoiceInfo[0].infoHash)
    }

    /// Неизвестная озвучка уступает распознанной, но не отбрасывается.
    func testUnknownVoiceRanksBelowKnownButNotZero() {
        let known = make("Фильм / Movie (2014) BDRip 1080p | D", gigabytes: 10)
        let unknown = make("Фильм / Movie (2014) BDRip 1080p от HQ-ViDEO", gigabytes: 10)

        XCTAssertGreaterThan(ranker.score(known).total, ranker.score(unknown).total)
        XCTAssertGreaterThan(ranker.score(unknown).total, 0)
    }

    func testEmptyAndScreenerOnlyCases() {
        XCTAssertEqual(selector.select(from: []).notice, .empty)

        let screenersOnly = [make("Фильм / Movie (2024) CAMRip 480p | L", gigabytes: 1)]
        guard case .onlyScreenersHidden(let count) = selector.select(from: screenersOnly).notice
        else { return XCTFail("ожидалось сообщение про скрытые экранки") }
        XCTAssertEqual(count, 1)
    }

    // MARK: - Порядок переводов в листе

    /// Принятые по умолчанию «неуказанные» не становятся вкусом и не
    /// обходят живой дубляж.
    func testUnknownVoiceNeverLearnedAboveDubbing() {
        let pool = [
            make("Обитель зла / Resident Evil (2026) WEB-DL 2160p | HDR", gigabytes: 14, seeders: 129),
            make("Обитель зла / Resident Evil (2026) WEB-DL 1080p | D", gigabytes: 6.6, seeders: 4595),
            make("Обитель зла / Resident Evil (2026) WEB-DLRip 1080p | P", gigabytes: 3, seeders: 340),
        ]
        let options = WatchOptionsBuilder().build(from: pool, remembered: "type:unknown", learned: ["type:unknown": 3])
        XCTAssertEqual(options.voices.first?.identity.label, "Официальный дубляж")
        XCTAssertEqual(options.voices.last?.identity, .unknown)
    }

    /// Дубляж без живых раздач уступает живому многоголосому.
    func testDeadDubbingYieldsToLiveVoiceOver() {
        let pool = [
            make("Фильм / Film (2025) BDRip 1080p | D", gigabytes: 12, seeders: 1, leechers: 0),
            make("Фильм / Film (2025) BDRip 1080p | P", gigabytes: 8, seeders: 400),
        ]
        let options = WatchOptionsBuilder().build(from: pool)
        XCTAssertEqual(options.voices.first?.identity.group, .multi)
    }

    /// Студия, которую зритель сам выбирал для двух тайтлов, встаёт первой.
    func testLearnedStudioRisesAfterTwoTitles() {
        let pool = [
            make("Сериал / Show (2025) WEB-DL 1080p | D", gigabytes: 2, seeders: 300),
            make("Сериал / Show (2025) WEB-DL 1080p | LostFilm", gigabytes: 2, seeders: 200),
        ]
        let once = WatchOptionsBuilder().build(from: pool, learned: ["studio:lostfilm": 1])
        XCTAssertEqual(once.voices.first?.identity.group, .dubbing)
        let twice = WatchOptionsBuilder().build(from: pool, learned: ["studio:lostfilm": 2])
        XCTAssertEqual(twice.voices.first?.identity.label, "LostFilm")
    }

    /// На телефоне по умолчанию — Full HD без HDR, а не 4K HDR.
    func testPhonePrefersFullHDOverHDR4K() {
        let pool = [
            make("Дюна / Dune (2021) WEB-DL-HEVC 2160p | HDR | D", gigabytes: 22, seeders: 300),
            make("Дюна / Dune (2021) BDRip 1080p | D", gigabytes: 10, seeders: 250),
        ]
        var phone = RankingPreferences.default
        phone.compactScreen = true
        phone.avoidsHDR = true
        phone.maxSizeBytes = RankingPreferences.sizeBudget(compactDevice: true, cellular: false)
        let voice = WatchOptionsBuilder().build(from: pool, preferences: phone).voices.first
        XCTAssertEqual(voice?.recommendedTier, .fullHD)
    }

    /// Dolby Vision без HDR-основы уходит вниз и на Mac.
    func testDolbyVisionOnlyIsDemoted() {
        let dv = make("Дюна / Dune (2021) WEB-DL 2160p | DV | D", gigabytes: 18, seeders: 300)
        let hdr = make("Дюна / Dune (2021) WEB-DL 2160p | HDR | D", gigabytes: 18, seeders: 250)
        XCTAssertEqual(dv.parsed.dynamicRange, .dolbyVision)
        XCTAssertEqual(ranker.rank([dv, hdr]).first?.infoHash, hdr.infoHash)
    }
}
