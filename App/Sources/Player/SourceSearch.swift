import Foundation
import GrainCore
import GrainRelease
import GrainIndexers
import GrainMetadata
import GrainLibrary

extension AppModel {

    /// Свежие запасные раздачи того же перевода — для сессии, у которой их
    /// нет: «Продолжить просмотр», виджет, ссылка. Там известна только
    /// раздача прошлого раза, и если она с тех пор умерла, смотреть было
    /// не с чего.
    ///
    /// Сначала — то же качество; если его нет, одна-две раздачи другого
    /// качества как страховка.
    func freshSpares(for session: WatchSession) async -> [RaceLineup.Entry] {
        guard let item = session.item else { return [] }
        do {
            let query: IndexerQuery
            switch item.kind {
            case .movie:
                let movie = try await catalog.movie(id: item.id)
                query = IndexerQuery(
                    imdbID: movie.imdbID, tmdbID: item.id,
                    title: item.title, originalTitle: item.originalTitle,
                    year: item.year, mediaType: .movie, runtimeMinutes: movie.runtime
                )
            case .tv:
                let show = try await catalog.show(id: item.id)
                var details: SeasonDetails?
                if let number = session.target?.season {
                    details = try? await catalog.season(showID: item.id, number: number)
                }
                query = CatalogQuery.show(show, season: session.target?.season, details: details)
            }
            let candidates = try await searchIndexer.search(query)
            let options = WatchOptionsBuilder().build(
                from: candidates, preferences: preferences,
                season: session.target?.season, episode: session.target?.episode,
                nativeRussian: VoiceIdentity.isRussianTitle(item.originalTitle)
            )
            // Только тот же перевод: другой голос посреди сериала хуже паузы.
            guard let voice = options.voices.first(where: { $0.identity.label == session.voice })
                    ?? (session.voice == nil ? options.voices.first : nil)
            else { return [] }
            return Self.spares(in: voice, around: session.candidate)
        } catch {
            return []
        }
    }

    /// Запасные из перевода: то же качество — равными участниками, другое —
    /// страховкой.
    static func spares(in voice: WatchOptions.Voice, around primary: TorrentCandidate) -> [RaceLineup.Entry] {
        let wanted = QualityTier(primary.parsed.resolution)
        // По шагам и с явными типами: длинную цепочку Xcode 26 на машинах
        // GitHub не успевал разобрать и обрывал сборку.
        func others(_ list: [TorrentCandidate]) -> [TorrentCandidate] {
            list.filter { $0.infoHash != primary.infoHash }
        }
        let sameTier: [TorrentCandidate] = Array(others(voice.tier(wanted)?.all ?? []).prefix(6))
        let sameSorted: [TorrentCandidate] = sameTier.sorted { $0.seeders > $1.seeders }
        let same: [RaceLineup.Entry] = sameSorted.prefix(3).map { RaceLineup.Entry(candidate: $0, isFallback: false) }

        var pool: [TorrentCandidate] = []
        for tier in voice.tiers where tier.tier != wanted {
            pool.append(contentsOf: others(tier.all).prefix(2))
        }
        let alive: [TorrentCandidate] = pool.filter { $0.health == .ok || $0.health == .strong }
        let sorted: [TorrentCandidate] = alive.sorted { $0.seeders > $1.seeders }
        let fallbacks: [RaceLineup.Entry] = sorted.prefix(same.isEmpty ? 2 : 1).map {
            RaceLineup.Entry(candidate: $0, isFallback: true)
        }
        return same + fallbacks
    }
}
