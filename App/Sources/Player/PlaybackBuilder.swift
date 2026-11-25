import Foundation
import GrainCore
import GrainRelease
import GrainTorrent
import GrainPlayer
import GrainLibrary
import GrainIndexers
import GrainMetadata

/// Собирает запрос к плееру из раздачи в движке.
///
/// Нужен в двух местах: на экране подготовки и при поиске следующей
/// серии, которая готовится, пока идёт текущая.
@MainActor
enum PlaybackBuilder {

    struct Source {
        let session: WatchSession
        let client: TorrServerClient
        let torrent: EngineTorrent
        let layout: MediaLayout?
    }

    /// Запрос для файла раздачи: видео, внешние дорожки, субтитры,
    /// позиция продолжения и следующая серия.
    ///
    /// Внешние дорожки берутся из раскладки серии — например, перевод
    /// Гоблина отдельным `.ac3` рядом с видео. У фильма субтитры обычно
    /// лежат в раздаче россыпью, и подключаются все.
    static func request(
        _ source: Source, file: TorrentFile, target: EpisodeTarget?, model: AppModel
    ) -> PlaybackRequest {
        let client = source.client
        let torrent = source.torrent
        let stream = { (item: TorrentFile) in
            client.streamURL(hash: torrent.hash, fileID: item.id, name: item.name)
        }
        let entry = source.layout?.episodes.first { $0.video.id == file.id }

        // Звук подписывается папкой, в которой лежит: это и есть название
        // перевода — «Goblin», «LostFilm».
        let audio = (entry?.audioTracks ?? []).map { track in
            LabeledTrack(url: stream(track.file), label: track.label ?? track.file.name)
        }
        let subtitleFiles: [(file: TorrentFile, folder: String?)] = entry.map {
            $0.subtitles.map { ($0.file, $0.label) }
        } ?? torrent.subtitleFiles.map { ($0, nil) }
        let subtitles = subtitleFiles.map { item in
            LabeledTrack(
                url: stream(item.file),
                label: TrackMatcher.subtitleLabel(fileName: item.file.name, folder: item.folder)
            )
        }

        // Серия берётся из раскладки файлов: у магнита, открытого из
        // браузера, цели нет, но номер серии в паке всё равно известен.
        let session = source.session
        let season = target?.season ?? entry?.season
        let episode = target?.episode ?? entry?.episode
        let saved = model.history.progress(titleKey: session.titleKey, season: season, episode: episode)
        // На той же раздаче — с той же секунды. На другой (старая умерла,
        // взяли запасную) — чуть раньше: у другого рипа монтаж может
        // отличаться на секунды, и лучше повторить фразу, чем пропустить.
        let resume: TimeInterval? = saved?.resumePosition.map { position in
            saved?.candidate.infoHash == session.candidate.infoHash ? position : max(0, position - 10)
        }

        let title = session.item?.title ?? session.candidate.title
        // Серия уже скачана (например, заранее по Wi‑Fi) — играет файл с
        // диска: без буфера и без интернета.
        let downloaded = model.downloads.record(infoHash: session.candidate.infoHash, fileID: file.id)
        let local = downloaded.flatMap { $0.status == .finished ? model.downloads.localURL($0) : nil }
        var request = PlaybackRequest(
            url: local ?? stream(file),
            title: title,
            item: session.item,
            titleKey: session.titleKey,
            season: season,
            episode: episode,
            torrentHash: torrent.hash,
            externalAudio: audio,
            subtitles: subtitles,
            voice: session.voice,
            resumeAt: resume,
            next: nextUp(source, after: entry, season: season, episode: episode, model: model),
            // Запасных нет, но тайтл из каталога — спасение найдёт свежие.
            rescue: session.spares.isEmpty && session.item == nil ? nil : Rescue { [weak model] position in
                await model?.rescuePlayback(
                    from: session,
                    target: season.flatMap { s in episode.map { EpisodeTarget(season: s, episode: $0) } },
                    position: position
                )
            },
            onProgress: { [weak model] position, duration in
                model?.record(WatchProgress(
                    titleKey: session.titleKey,
                    item: session.item,
                    title: title,
                    season: season,
                    episode: episode,
                    position: position,
                    duration: duration,
                    candidate: session.candidate,
                    voice: session.voice
                ))
            }
        )
        request.prefersNative = [.hdr10, .hdr10plus, .hlg, .dolbyVision].contains(session.candidate.parsed.dynamicRange)
        return request
    }

    /// Следующая серия. Сначала — в этой же раздаче: пак сезона качается
    /// одним торрентом, и нужно только набрать буфер. Иначе у сериала из
    /// каталога она ищется заново — с тем же переводом и качеством.
    static func nextUp(
        _ source: Source, after entry: EpisodeEntry?, season: Int?, episode: Int?, model: AppModel
    ) -> NextUp? {
        if let layout = source.layout, let entry,
           let index = layout.episodes.firstIndex(where: { $0.video.id == entry.video.id }),
           index + 1 < layout.episodes.count {
            let next = layout.episodes[index + 1]
            let nextSeason = next.season ?? season
            let target = nextSeason.map { EpisodeTarget(season: $0, episode: next.episode) }
            return NextUp(label: label(season: nextSeason, episode: next.episode)) { [weak model] in
                guard let model else { return nil }
                await preload(source.client, hash: source.torrent.hash, file: next.video)
                return request(source, file: next.video, target: target, model: model)
            }
        }
        if let item = source.session.item, item.kind == .tv, let season, let episode {
            return NextUp(label: nil) { [weak model] in
                await model?.findNextEpisode(
                    item: item, season: season, episode: episode, voice: source.session.voice
                )
            }
        }
        return nil
    }

    /// Запрос для скачанного файла: играет с диска, без движка и без
    /// интернета. Позиция общая с онлайн-просмотром: начали в сети —
    /// досмотрите в самолёте.
    static func local(_ record: DownloadRecord, model: AppModel, fromStart: Bool = false) -> PlaybackRequest {
        let saved = model.history.progress(titleKey: record.titleKey, season: record.season, episode: record.episode)
        let resume: TimeInterval? = fromStart ? nil : saved?.resumePosition.map { position in
            saved?.candidate.infoHash == record.candidate.infoHash ? position : max(0, position - 10)
        }
        return PlaybackRequest(
            url: model.downloads.localURL(record),
            title: record.title,
            item: record.item,
            titleKey: record.titleKey,
            season: record.season,
            episode: record.episode,
            voice: record.voice,
            resumeAt: resume,
            next: nextDownloaded(after: record, model: model).map { next in
                NextUp(label: next.episode.map { label(season: next.season, episode: $0) }) { [weak model] in
                    model.map { local(next, model: $0) }
                }
            },
            onProgress: { [weak model] position, duration in
                model?.record(WatchProgress(
                    titleKey: record.titleKey,
                    item: record.item,
                    title: record.title,
                    season: record.season,
                    episode: record.episode,
                    position: position,
                    duration: duration,
                    candidate: record.candidate,
                    voice: record.voice
                ))
            }
        )
    }

    /// Следующая серия, если она тоже скачана, — в том числе первая
    /// следующего сезона.
    private static func nextDownloaded(after record: DownloadRecord, model: AppModel) -> DownloadRecord? {
        guard let season = record.season, let episode = record.episode else { return nil }
        let downloads = model.downloads
        return downloads.finished(titleKey: record.titleKey, season: season, episode: episode + 1)
            ?? downloads.finished(titleKey: record.titleKey, season: season + 1, episode: 1)
    }

    static func label(season: Int?, episode: Int) -> String {
        season.map { String(localized: "Сезон \($0) · Серия \(episode)") } ?? String(localized: "Серия \(episode)")
    }

    /// Набирает начало файла, но не дольше полуминуты: медленная раздача
    /// не должна держать следующую серию бесконечно — VLC доберёт сам.
    static func preload(_ client: TorrServerClient, hash: String, file: TorrentFile) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { _ = try? await client.preload(hash: hash, fileID: file.id, name: file.name) }
            group.addTask { try? await Task.sleep(for: .seconds(30)) }
            await group.next()
            group.cancelAll()
        }
    }
}

/// Запрос к индексатору по карточке сериала.
enum CatalogQuery {
    static func show(_ show: ShowDetails, season number: Int?, details: SeasonDetails?) -> IndexerQuery {
        IndexerQuery(
            imdbID: show.imdbID, tmdbID: show.summary.id,
            title: show.summary.title, originalTitle: show.summary.originalTitle,
            year: show.summary.year, season: number, mediaType: .series,
            runtimeMinutes: details?.typicalRuntime,
            episodesInSeason: details?.episodes.count
        )
    }
}

extension AppModel {

    /// Раздача застряла посреди просмотра: запасные того же перевода
    /// открываются разом, берётся та, где нужный файл есть и пиры живые.
    /// Запасных нет — ищем свежие. Позиция — та же секунда.
    func rescuePlayback(from session: WatchSession, target: EpisodeTarget?, position: TimeInterval) async -> PlaybackRequest? {
        guard let client = try? await engineClient() else { return nil }
        var lineup = session.spares.prefix(3).map { spare in
            RaceLineup.Entry(
                candidate: spare,
                isFallback: QualityTier(spare.parsed.resolution) != QualityTier(session.candidate.parsed.resolution)
            )
        }
        if lineup.isEmpty { lineup = await freshSpares(for: session) }
        guard !lineup.isEmpty, !Task.isCancelled else { return nil }

        let race = SourceRace(client: client, target: target) { [weak self] hash in
            self?.downloads.isBusy(hash: hash) == true || self?.player.isPlaying(hash: hash) == true
        }
        await race.open(lineup)
        let outcome = try? await race.run(timeout: 45, poll: .seconds(1), patience: 10)
        // Мёртвая раздача застрявшую не спасёт: нужны живые пиры.
        guard case .won(let winner) = outcome, let file = winner.file, let torrent = winner.state,
              winner.state?.activePeers ?? 0 >= 2 || winner.state?.connectedSeeders ?? 0 >= 1,
              !Task.isCancelled else {
            race.drop()
            return nil
        }
        race.detach(winner.hash)
        race.drop()

        // Застрявшая раздача уходит в конец запасных: вдруг оживёт.
        let rest = session.spares.filter { $0.infoHash != winner.candidate.infoHash }
        let rescued = WatchSession(
            item: session.item, candidate: winner.candidate, target: target, voice: session.voice,
            alternates: rest + [session.candidate], reserves: [], runtime: session.runtime
        )
        await PlaybackBuilder.preload(client, hash: winner.hash, file: file)
        // Страховка другого качества спасает эту серию, но за сериалом не
        // закрепляется — иначе весь сезон тихо пошёл бы в худшем качестве.
        if session.item?.kind == .tv, !winner.isFallback { memory.pin(winner.candidate, for: session.titleKey) }
        var request = PlaybackBuilder.request(
            .init(session: rescued, client: client, torrent: torrent, layout: winner.layout),
            file: file, target: target, model: self
        )
        request.resumeAt = position
        return request
    }

    /// Находит и готовит следующую серию сериала целиком: ищет раздачи,
    /// берёт запомненный перевод и качество, добавляет в движок, выбирает
    /// файл серии и набирает буфер. Всё это — пока идёт текущая серия.
    func findNextEpisode(item: MediaSummary, season: Int, episode: Int, voice: String?) async -> PlaybackRequest? {
        nextFailure = nil
        do {
            let show = try await catalog.show(id: item.id)
            let current = try? await catalog.season(showID: item.id, number: season)
            guard let next = nextEpisode(
                season: season, episode: episode + 1,
                episodesInSeason: current?.episodes.count,
                lastSeason: show.regularSeasons.last?.seasonNumber
            ) else { return nil }
            let details = next.season == season ? current : try? await catalog.season(showID: item.id, number: next.season)

            let candidates = try await searchIndexer.search(CatalogQuery.show(show, season: next.season, details: details))
            let titleKey = "\(item.kind.rawValue):\(item.id)"
            let remembered = memory.choice(for: titleKey)
            let options = WatchOptionsBuilder().build(
                from: candidates, preferences: preferences,
                remembered: remembered?.voiceKey, learned: memory.learned,
                season: next.season, episode: next.episode,
                preferring: memory.pinnedSource(for: titleKey),
                nativeRussian: VoiceIdentity.isRussianTitle(item.originalTitle)
            )
            // Следующая серия — только тем же голосом. Нет его — лучше
            // остановиться и сказать, чем внезапно заговорить другим.
            let wanted = remembered.flatMap { options.voice($0.voiceKey) }
                ?? options.voices.first { $0.identity.label == voice }
            guard let chosenVoice = wanted else {
                nextFailure = String(localized: "Следующую серию с «\(voice ?? String(localized: "тем же переводом"))» не нашли. Откройте сериал и выберите перевод.")
                return nil
            }
            guard
                  let tier = remembered.flatMap({ chosenVoice.tier($0.tier) })
                    ?? chosenVoice.tier(chosenVoice.recommendedTier)
                    ?? chosenVoice.tiers.first
            else { return nil }

            let target = EpisodeTarget(season: next.season, episode: next.episode)
            var session = WatchSession(
                item: item, candidate: tier.best, target: target, voice: chosenVoice.identity.label,
                alternates: tier.alternatives, reserves: TitleScreen.reserves(chosenVoice, around: tier),
                runtime: details?.typicalRuntime
            )
            // Та же гонка, что на экране подготовки: раньше открывалась одна
            // раздача, и если она молчала, следующая серия не включалась.
            let client = try await engineClient()
            let race = SourceRace(client: client, target: target) { [weak self] hash in
                self?.downloads.isBusy(hash: hash) == true || self?.player.isPlaying(hash: hash) == true
            }
            await race.open(SourceRace.lineup(for: session))
            let outcome: SourceRace.Outcome
            do {
                outcome = try await race.run(timeout: 75, poll: .seconds(1))
            } catch {
                race.drop()
                throw error
            }
            guard case .won(let winner) = outcome, let file = winner.file, let torrent = winner.state else {
                race.drop()
                if case .missingEpisode = outcome {
                    nextFailure = String(localized: "В раздачах с «\(chosenVoice.identity.displayLabel)» нет \(next.episode)-й серии \(next.season)-го сезона.")
                }
                return nil
            }
            race.detach(winner.hash)
            race.drop()
            if winner.candidate.infoHash != session.candidate.infoHash {
                session.alternates = (session.spares + [session.candidate])
                    .filter { $0.infoHash != winner.candidate.infoHash }
                session.reserves = []
                session.candidate = winner.candidate
            }

            let source = PlaybackBuilder.Source(session: session, client: client, torrent: torrent, layout: winner.layout)
            // Автозагрузка: следующая серия ложится на диск целиком, пока
            // идёт текущая, — только по Wi‑Fi.
            if autoDownloadsNext, !isOnCellular {
                _ = try? downloads.enqueue(
                    session: session, file: file,
                    details: PlaybackBuilder.label(season: next.season, episode: next.episode),
                    season: next.season, episode: next.episode
                )
            }
            await PlaybackBuilder.preload(client, hash: winner.hash, file: file)
            if !winner.isFallback { memory.pin(session.candidate, for: titleKey) }
            return PlaybackBuilder.request(source, file: file, target: target, model: self)
        } catch is CancellationError {
            // Отменили — включили другое. Это не ошибка, и её текст не
            // должен всплыть позже у другой серии.
            return nil
        } catch {
            // Отмена приходит и как ошибка сети («cancelled»).
            if Task.isCancelled { return nil }
            nextFailure = String(localized: "Следующую серию подготовить не удалось: \((error as? IndexerError)?.message ?? error.localizedDescription)")
            return nil
        }
    }
}
