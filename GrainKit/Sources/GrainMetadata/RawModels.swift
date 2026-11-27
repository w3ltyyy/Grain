import Foundation

// Сырые ответы TMDB. Почти все поля необязательные: каталог охотно
// присылает `null`, пустые строки и вовсе опускает поля у малоизвестных
// тайтлов, а строгое декодирование уронило бы из-за одного такого
// тайтла всю ленту.

struct RawPage: Decodable {
    let results: [RawItem]
}

struct RawItem: Decodable {
    let id: Int
    let mediaType: String?
    let title: String?
    let name: String?
    let originalTitle: String?
    let originalName: String?
    let overview: String?
    let posterPath: String?
    let backdropPath: String?
    let releaseDate: String?
    let firstAirDate: String?
    let voteAverage: Double?
    let voteCount: Int?
    let popularity: Double?
    let genreIds: [Int]?
    // Поля людей в мультипоиске.
    let profilePath: String?
    let knownForDepartment: String?
    let knownFor: [RawItem]?

    var person: PersonSummary? {
        guard mediaType == "person", let name, !name.isEmpty else { return nil }
        return PersonSummary(
            id: id, name: name, profilePath: profilePath,
            department: knownForDepartment,
            knownFor: (knownFor ?? []).compactMap { ($0.title ?? $0.name) }.prefix(3).map { $0 },
            popularity: popularity ?? 0
        )
    }

    func summary(defaultKind: MediaKind?) -> MediaSummary? {
        let kind: MediaKind
        switch mediaType ?? defaultKind?.rawValue {
        case "movie": kind = .movie
        case "tv": kind = .tv
        default: return nil     // люди и прочее в каталоге не нужны
        }
        let title = self.title ?? name ?? ""
        guard !title.isEmpty else { return nil }
        return MediaSummary(
            id: id,
            kind: kind,
            title: title,
            originalTitle: originalTitle ?? originalName ?? title,
            overview: overview ?? "",
            posterPath: posterPath,
            backdropPath: backdropPath,
            date: (releaseDate ?? firstAirDate).flatMap { $0.isEmpty ? nil : $0 },
            voteAverage: voteAverage ?? 0,
            genreIDs: genreIds ?? [],
            voteCount: voteCount ?? 0
        )
    }
}

struct RawCredits: Decodable {
    let cast: [CastMember]?
}

struct RawExternalIDs: Decodable {
    let imdbId: String?
}

struct RawMovie: Decodable {
    let id: Int
    let title: String?
    let originalTitle: String?
    let overview: String?
    let tagline: String?
    let posterPath: String?
    let backdropPath: String?
    let releaseDate: String?
    let voteAverage: Double?
    let voteCount: Int?
    let runtime: Int?
    let genres: [Genre]?
    let credits: RawCredits?
    let externalIds: RawExternalIDs?
    let budget: Int?
    let revenue: Int?
    let status: String?
    let images: RawImages?

    var details: MovieDetails {
        var details = MovieDetails(
            summary: MediaSummary(
                id: id,
                kind: .movie,
                title: title ?? originalTitle ?? "",
                originalTitle: originalTitle ?? title ?? "",
                overview: overview ?? "",
                posterPath: posterPath,
                backdropPath: backdropPath,
                date: releaseDate.flatMap { $0.isEmpty ? nil : $0 },
                voteAverage: voteAverage ?? 0,
                genreIDs: (genres ?? []).map(\.id),
                voteCount: voteCount ?? 0
            ),
            tagline: tagline.flatMap { $0.isEmpty ? nil : $0 },
            runtime: runtime.flatMap { $0 > 0 ? $0 : nil },
            genres: genres ?? [],
            imdbID: externalIds?.imdbId.flatMap { $0.isEmpty ? nil : $0 },
            cast: Array((credits?.cast ?? []).prefix(20))
        )
        details.budget = budget.flatMap { $0 > 0 ? $0 : nil }
        details.revenue = revenue.flatMap { $0 > 0 ? $0 : nil }
        details.status = status
        details.stills = images?.stills ?? []
        return details
    }
}

struct RawShow: Decodable {
    let id: Int
    let name: String?
    let originalName: String?
    let overview: String?
    let posterPath: String?
    let backdropPath: String?
    let firstAirDate: String?
    let voteAverage: Double?
    let voteCount: Int?
    let numberOfEpisodes: Int?
    let genres: [Genre]?
    let seasons: [SeasonSummary]?
    let credits: RawCredits?
    let externalIds: RawExternalIDs?
    let lastEpisodeToAir: EpisodeRef?
    let nextEpisodeToAir: EpisodeRef?
    let status: String?
    let images: RawImages?

    var details: ShowDetails {
        var details = ShowDetails(
            summary: MediaSummary(
                id: id,
                kind: .tv,
                title: name ?? originalName ?? "",
                originalTitle: originalName ?? name ?? "",
                overview: overview ?? "",
                posterPath: posterPath,
                backdropPath: backdropPath,
                date: firstAirDate.flatMap { $0.isEmpty ? nil : $0 },
                voteAverage: voteAverage ?? 0,
                genreIDs: (genres ?? []).map(\.id),
                voteCount: voteCount ?? 0
            ),
            genres: genres ?? [],
            imdbID: externalIds?.imdbId.flatMap { $0.isEmpty ? nil : $0 },
            seasons: seasons ?? [],
            numberOfEpisodes: numberOfEpisodes,
            cast: Array((credits?.cast ?? []).prefix(20)),
            lastEpisode: lastEpisodeToAir,
            nextEpisode: nextEpisodeToAir
        )
        details.status = status
        details.stills = images?.stills ?? []
        return details
    }
}

struct RawWatchProviders: Decodable {
    struct Country: Decodable {
        let link: String?
        let flatrate: [Provider]?
        let free: [Provider]?
        let ads: [Provider]?
        let rent: [Provider]?
        let buy: [Provider]?

        var providers: WatchProviders? {
            // Подписка важнее разовой оплаты; один сервис — один раз.
            var seen = Set<Int>()
            let groups: [(WatchProviders.Access, [Provider]?)] = [
                (.subscription, flatrate), (.free, free), (.free, ads), (.rent, rent), (.buy, buy),
            ]
            let services = groups.flatMap { access, list in
                (list ?? []).filter { seen.insert($0.providerId).inserted }.map {
                    WatchProviders.Service(id: $0.providerId, name: $0.providerName, logoPath: $0.logoPath, access: access)
                }
            }
            return services.isEmpty ? nil : WatchProviders(link: link.flatMap(URL.init(string:)), services: services)
        }
    }

    struct Provider: Decodable {
        let providerId: Int
        let providerName: String
        let logoPath: String?
    }

    let results: [String: Country]
}

struct RawSeason: Decodable {
    let seasonNumber: Int
    let episodes: [Episode]?
}

extension MediaSummary {
    func withOverview(_ text: String) -> MediaSummary {
        MediaSummary(
            id: id, kind: kind, title: title, originalTitle: originalTitle,
            overview: text, posterPath: posterPath, backdropPath: backdropPath,
            date: date, voteAverage: voteAverage, genreIDs: genreIDs, voteCount: voteCount
        )
    }
}

extension MovieDetails {
    func withOverview(_ text: String) -> MovieDetails {
        var copy = MovieDetails(
            summary: summary.withOverview(text), tagline: tagline, runtime: runtime,
            genres: genres, imdbID: imdbID, cast: cast
        )
        copy.budget = budget
        copy.revenue = revenue
        copy.status = status
        copy.stills = stills
        return copy
    }
}

extension ShowDetails {
    /// Копия со всеми полями: раньше подмена описания теряла последнюю и
    /// следующую серию — и уведомления о новых сериях молчали у сериалов
    /// без русского описания.
    func withOverview(_ text: String) -> ShowDetails {
        var copy = ShowDetails(
            summary: summary.withOverview(text), genres: genres, imdbID: imdbID,
            seasons: seasons, numberOfEpisodes: numberOfEpisodes, cast: cast,
            lastEpisode: lastEpisode, nextEpisode: nextEpisode
        )
        copy.status = status
        copy.stills = stills
        return copy
    }
}

struct RawVideos: Decodable {
    let results: [RawVideo]
}

struct RawVideo: Decodable {
    let key: String
    let name: String?
    let site: String?
    let type: String?
    let official: Bool?
    /// `iso_639_1` после перевода из snake_case — `iso6391`.
    let iso6391: String?
}

struct RawPerson: Decodable {
    let id: Int
    let name: String
    let biography: String?
    let profilePath: String?
    let birthday: String?
    let deathday: String?
    let placeOfBirth: String?
    let knownForDepartment: String?
    let combinedCredits: RawPersonCredits?
}

struct RawPersonCredits: Decodable {
    let cast: [RawItem]?
    let crew: [RawItem]?
}

/// Картинки тайтла: нужны логотипы-надписи для афиши.
struct RawImages: Decodable {
    let logos: [RawImage]?
    let backdrops: [RawImage]?

    /// До двенадцати кадров для галереи: сначала без надписей (язык
    /// `null`), по оценке зрителей TMDB.
    var stills: [String] {
        let all = backdrops ?? []
        let clean = all.filter { $0.iso6391 == nil }
        return Array((clean.isEmpty ? all : clean)
            .sorted { ($0.voteAverage ?? 0) > ($1.voteAverage ?? 0) }
            .map(\.filePath)
            .prefix(12))
    }
}

struct RawImage: Decodable {
    let filePath: String
    let iso6391: String?
    let voteAverage: Double?
    let aspectRatio: Double?
}
