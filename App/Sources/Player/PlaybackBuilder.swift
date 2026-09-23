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
        // Продолжаем только на той же раздаче: у другого рипа может быть
        // другой монтаж, и позиция промахнётся.
        let resume = saved?.candidate.infoHash == session.candidate.infoHash ? saved?.resumePosition : nil

        let title = session.item?.title ?? session.candidate.title
        return PlaybackRequest(
            url: stream(file),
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

    static func label(season: Int?, episode: Int) -> String {
        season.map { "Сезон \($0) · Серия \(episode)" } ?? "Серия \(episode)"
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

            let candidates = try await indexer.search(CatalogQuery.show(show, season: next.season, details: details))
            let titleKey = "\(item.kind.rawValue):\(item.id)"
            let remembered = memory.choice(for: titleKey)
            let options = WatchOptionsBuilder().build(
                from: candidates, preferences: preferences,
                remembered: remembered?.voiceKey, learned: memory.learned,
                season: next.season, episode: next.episode,
                preferring: memory.pinnedSource(for: titleKey)
            )
            // Следующая серия — только тем же голосом. Нет его — лучше
            // остановиться и сказать, чем внезапно заговорить другим.
            let wanted = remembered.flatMap { options.voice($0.voiceKey) }
                ?? options.voices.first { $0.identity.label == voice }
            guard let chosenVoice = wanted else {
                nextFailure = "Следующую серию с «\(voice ?? "тем же переводом")» не нашли. Откройте сериал и выберите перевод."
                return nil
            }
            guard
                  let tier = remembered.flatMap({ chosenVoice.tier($0.tier) })
                    ?? chosenVoice.tier(chosenVoice.recommendedTier)
                    ?? chosenVoice.tiers.first
            else { return nil }

            let target = EpisodeTarget(season: next.season, episode: next.episode)
            let session = WatchSession(item: item, candidate: tier.best, target: target, voice: chosenVoice.identity.label)
            let client = try await engineClient()
            let added = try await client.add(link: session.candidate.magnet, title: session.candidate.title)
            var torrent = added
            let deadline = Date().addingTimeInterval(60)
            while torrent.files.isEmpty, Date() < deadline {
                try await Task.sleep(for: .seconds(1))
                torrent = try await client.torrent(hash: added.hash)
            }
            guard !torrent.files.isEmpty else { return nil }

            let layout = EpisodeMatcher().match(files: torrent.files)
            guard let file = EpisodeMatcher().file(
                season: target.season, episode: target.episode, in: layout, files: torrent.files
            ) ?? (layout.episodes.isEmpty && torrent.playableFiles.count == 1 ? torrent.playableFiles.first : nil)
            else { return nil }

            let source = PlaybackBuilder.Source(session: session, client: client, torrent: torrent, layout: layout)
            await PlaybackBuilder.preload(client, hash: torrent.hash, file: file)
            memory.pin(session.candidate, for: titleKey)
            return PlaybackBuilder.request(source, file: file, target: target, model: self)
        } catch {
            nextFailure = "Следующую серию подготовить не удалось: \((error as? IndexerError)?.message ?? error.localizedDescription)"
            return nil
        }
    }
}
